import SwiftUI
import AppKit

enum LibraryLocation {
    static let key = "modelFolder"
    static var custom: String? {
        guard let path = UserDefaults.standard.string(forKey: key), !path.isEmpty else { return nil }
        return path
    }
    static var folder: URL {
        if let custom { return URL(fileURLWithPath: custom) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ollama/models")
    }
    static func valid(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        let fm = FileManager.default
        return fm.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue &&
            fm.isWritableFile(atPath: url.path) && fm.isReadableFile(atPath: url.path)
    }
}

struct StorageSettings: View {
    @ObservedObject var model: Service
    @AppStorage(LibraryLocation.key) private var path = ""
    @State private var warning = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Model storage", systemImage: "externaldrive").font(.title2.bold())
            Text("Choose a dedicated models folder on this Mac or a connected SSD. Full uses it the next time it starts Ollama. Existing files stay where they are. Switch back to see the previous library.")
            Text(LibraryLocation.folder.path).font(.body.monospaced()).textSelection(.enabled)
            HStack {
                Button("Choose folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    guard LibraryLocation.valid(url) else { warning = "Choose a readable, writable folder."; return }
                    path = url.path
                    warning = ""
                }
                Button("Use default") {
                    UserDefaults.standard.removeObject(forKey: LibraryLocation.key)
                    warning = ""
                }.disabled(path.isEmpty)
            }.disabled(model.child != nil || model.live != nil)
            if model.child != nil || model.live != nil {
                Text("Stop Ollama before changing folders. External servers manage their own storage.").foregroundStyle(.secondary)
            }
            if !warning.isEmpty { Text(warning).foregroundStyle(.orange) }
            Divider()
            ReleaseCheck()
        }.padding().frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ReleaseCheck: View {
    @AppStorage("automaticChecks") var enabled = false
    @AppStorage("releaseStatus") var status = ""
    @AppStorage("releaseTime") var last = 0.0
    @State private var checking = false
    var automatic = false
    var body: some View {
        Group {
            if automatic {
                if status.hasPrefix("Available") {
                    Link(status, destination: URL(string: "https://github.com/ResonantEcho/OllaPilot/releases/latest")!)
                }
                Color.clear.frame(height: 0).task {
                    if enabled && Date().timeIntervalSince1970 - last > 86400 { await check() }
                }
            } else {
                Toggle("Check GitHub for OllaPilot releases on launch (at most daily)", isOn: $enabled)
                HStack {
                    Button("Check now") { Task { await check() } }.disabled(checking)
                    Link("Releases", destination: URL(string: "https://github.com/ResonantEcho/OllaPilot/releases")!)
                    Text(checking ? "Checking…" : status).foregroundStyle(.secondary)
                }
            }
        }
    }
    func check() async {
        checking = true
        defer { checking = false }
        last = Date().timeIntervalSince1970
        do {
            let url = URL(string: "https://api.github.com/repos/ResonantEcho/OllaPilot/releases/latest")!
            let (data, response) = try await URLSession.shared.data(from: url)
            if (response as? HTTPURLResponse)?.statusCode == 404 { status = "No stable release published yet."; return }
            guard let tag = field(String(decoding: data, as: UTF8.self), "tag_name"),
                  let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  tag.range(of: #"^v?[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil
            else { throw URLError(.badServerResponse) }
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            status = installed.compare(version, options: .numeric) == .orderedAscending ? "Available · OllaPilot " + version : "Up to date"
        } catch { status = "Release check unavailable." }
    }
}

enum ToolPanel: String, Identifiable {
    case models = "Model manager", health = "Diagnose & repair", settings = "Storage & updates"
    var id: String { rawValue }
}

struct InstallStage: Equatable {
    let index: Int
    let total: Int
    let title: String

    init?(_ line: String) {
        let parts = line.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "|")
        guard parts.count == 3, let index = Int(parts[0]), let total = Int(parts[1]),
              (1...32).contains(total), (1...total).contains(index),
              (1...100).contains(parts[2].count), !parts[2].contains(where: { $0.isNewline })
        else { return nil }
        self.index = index
        self.total = total
        title = parts[2]
    }

    // Only one installation runs at a time. The dashboard holds an exclusive app lock.
    static let file = root.appendingPathComponent("install.stage")
    static func clear() { _ = Darwin.unlink(file.path) }
    static func prepare(_ process: Process) {
        clear()
        let fd = Darwin.open(file.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return }
        Darwin.close(fd)
        var env = ProcessInfo.processInfo.environment
        env["OLLAPILOT_PROGRESS"] = file.path
        process.environment = env
    }
}

struct InstallMeter: View {
    let fallback: String
    @State private var stage: InstallStage?
    @State private var start = Date()
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(stage?.title ?? fallback).font(.headline)
                Spacer()
                if let stage { Text("Step \(stage.index) of \(stage.total)") }
                Text(start, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize().accessibilityLabel("Elapsed time")
            }
            // Each segment represents one real step. The active step has no known duration.
            HStack(spacing: 4) {
                ForEach(1..<(1 + (stage?.total ?? 1)), id: \.self) { step in
                    if step == (stage?.index ?? 1) {
                        ProgressView().progressViewStyle(.linear).tint(.indigo).frame(maxWidth: .infinity)
                    } else {
                        Capsule().fill(step < (stage?.index ?? 1) ? Color.teal : Color.secondary.opacity(0.2))
                            .frame(height: 5)
                    }
                }
            }.accessibilityHidden(true)
        }
        .task {
            while !Task.isCancelled {
                if let line = try? String(contentsOf: InstallStage.file, encoding: .utf8),
                   let value = InstallStage(line), value != stage { stage = value }
                do { try await Task.sleep(nanoseconds: 350_000_000) } catch { break }
            }
        }
    }
}

struct DashboardSection<Content: View>: View {
    let title: String
    let symbol: String
    let summary: String
    let color: Color
    @Binding var expanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(color)
                        .frame(width: 34, height: 34)
                        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    Text(title).font(.headline)
                    Spacer()
                    Text(summary).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary).frame(width: 16)
                }.padding(14).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded { content().padding(.horizontal, 14).padding(.bottom, 14) }
        }.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(0.07)))
    }
}

struct FullTools: View {
    @ObservedObject var engines: Engines
    @ObservedObject var model: Service
    @ObservedObject var web: Service
    @ObservedObject var clients: Clients
    let primary: () -> Void
    let actionLabel: String
    let busy: Bool
    @Binding var panel: ToolPanel?
    @AppStorage("toolsOpen") private var toolsOpen = false
    @AppStorage("learnOpen") private var learnOpen = false
    var body: some View {
        VStack(spacing: 12) {
            DashboardSection(title: "Models & tools", symbol: "cube", summary: engines.alternate ? engines.selected.title + " · Model source" : "Library, diagnostics and storage",
                             color: .purple, expanded: $toolsOpen) {
                if engines.alternate {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(engines.selected.tip)
                        Text("Ollama library tools and diagnostics are available when Ollama is selected.").foregroundStyle(.secondary)
                        if engines.selected.usesHelper {
                            Button("Choose local model…") { engines.choose() }.disabled(busy || engines.owned)
                        }
                        ReleaseCheck()
                    }
                } else {
                    HStack(spacing: 12) {
                        Button { panel = .models } label: { Label("Models", systemImage: "cube") }.buttonStyle(.borderedProminent)
                        Button { panel = .health } label: { Label("Diagnose & repair", systemImage: "waveform.path.ecg") }
                        Button { panel = .settings } label: { Label("Storage & updates", systemImage: "externaldrive") }
                        Spacer()
                    }.disabled(busy)
                }
            }
            DashboardSection(title: "Learn & setup", symbol: "book", summary: "Getting started and AI guides",
                             color: .blue, expanded: $learnOpen) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Guided setup").font(.headline)
                    Picker("1. Choose a chat interface", selection: $clients.choice) {
                        ForEach(Chat.allCases.filter { !engines.alternate || $0 != .libre }) { chat in Text(chat.title).tag(chat) }
                    }.disabled(busy)
                    HStack {
                        Text("2. Install or start services and approve any dependencies.")
                        Spacer()
                        if clients.choice == .custom && Chat.localURL(clients.custom) == nil {
                            Text("Save an address under Chat.").foregroundStyle(.secondary)
                        } else {
                            Button(actionLabel, action: primary).disabled(busy || model.stopping || web.stopping)
                        }
                    }
                    if engines.alternate {
                        Text("3. " + engines.selected.tip + " For desktop chat, select an OpenAI-compatible provider and use the engine’s API address.")
                    } else {
                        HStack {
                            Text("3. Install a model, test it, then select it in your chat app.")
                            Spacer()
                            Button("Choose model") { panel = .models }.disabled(busy)
                        }
                    }
                    Divider()
                    GuideButtons()
                }
            }
            ReleaseCheck(automatic: true)
        }
        .sheet(item: $panel) { tool in
            VStack(spacing: 12) {
                HStack {
                    Text(tool.rawValue).font(.title2.bold())
                    Spacer()
                    Button("Done") { panel = nil }.keyboardShortcut(.cancelAction)
                }
                Divider()
                switch tool {
                case .models: ManagerView(model: model, folder: LibraryLocation.folder)
                case .health: ScrollView { HealthView(model: model, web: web, clients: clients, folder: LibraryLocation.folder, busy: busy) }
                case .settings: StorageSettings(model: model)
                }
                Spacer(minLength: 0)
            }.padding(20).frame(width: 720, height: 570)
        }
    }
}

extension Notification.Name {
    static let pilotAction = Notification.Name("OllaPilotMenuAction")
}

struct PilotMenu: View {
    @ObservedObject var engines: Engines
    @ObservedObject var model: Service
    @ObservedObject var web: Service
    @ObservedObject var clients: Clients
    @ObservedObject var setup: Setup
    private func send(_ action: String) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "OllaPilot" }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        }
        NotificationCenter.default.post(name: .pilotAction, object: action)
    }
    var body: some View {
        Text(engines.selected.title + " · " + (engines.alternate ? engines.status : model.status))
        Button("Open dashboard") { send("dashboard") }
        if !engines.alternate {
            Button("Open or start " + clients.choice.title) { send("primary") }
            Button("Manage or unload models…") { send("models") }
        }
        if engines.owned || model.canStop || web.canStop || clients.hasManaged {
            Button("Stop services") { send("stop") }
                .disabled(model.restarting || web.restarting || engines.busy || setup.busy || clients.busy || model.installer != nil || web.installer != nil)
        }
        Divider()
        Button("Quit OllaPilot Full") { NSApp.terminate(nil) }
    }
}
