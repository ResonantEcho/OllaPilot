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

struct FullTools: View {
    @ObservedObject var model: Service
    @ObservedObject var web: Service
    @ObservedObject var clients: Clients
    let busy: Bool
    let primary: () -> Void
    let actionLabel: String
    @Binding var panel: ToolPanel?
    @AppStorage("guideExpanded") var showGuide = true
    private var ready: Bool {
        switch clients.choice {
        case .web: return web.live != nil
        case .custom: return Chat.localURL(clients.custom) != nil
        case .engine: return true
        case .libre: return clients.libre == "online"
        default: return clients.active(clients.choice)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { panel = .models } label: { Label("Models", systemImage: "cube") }.buttonStyle(.borderedProminent)
                Button { panel = .health } label: { Label("Diagnose & repair", systemImage: "waveform.path.ecg") }
                Button { panel = .settings } label: { Label("Storage & updates", systemImage: "externaldrive") }
                Spacer()
                Button(showGuide ? "Hide setup" : "Guided setup") { showGuide.toggle() }.buttonStyle(.link)
            }
            if showGuide {
                Divider()
                HStack {
                    Label("\(ProcessInfo.processInfo.physicalMemory / 1073741824) GB memory", systemImage: "memorychip")
                    Spacer()
                    Picker("1. Choose chat", selection: $clients.choice) {
                        ForEach(Chat.allCases) { chat in Text(chat.title).tag(chat) }
                    }.fixedSize().disabled(busy)
                }
                HStack {
                    if model.live == nil || !ready {
                        Text("2. Set up Ollama and your chat choice.")
                        Spacer()
                        if clients.choice == .custom && !ready {
                            Text("Save the address below.").foregroundStyle(.secondary)
                        } else { Button(actionLabel, action: primary).disabled(busy || model.stopping || web.stopping) }
                    } else {
                        Text("3. Install and test a model, then select it in chat.")
                        Spacer()
                        Button("Choose model") { panel = .models }
                        if clients.choice != .engine { Button("Open chat", action: primary).disabled(busy) }
                    }
                }
            }
            ReleaseCheck(automatic: true)
        }
        .padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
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
        Text("Ollama · " + model.status)
        Button("Open dashboard") { send("dashboard") }
        Button("Open or start " + clients.choice.title) { send("primary") }
        Button("Manage or unload models…") { send("models") }
        if model.canStop || web.canStop || clients.hasManaged {
            Button("Stop services") { send("stop") }
                .disabled(setup.busy || clients.busy || model.installer != nil || web.installer != nil)
        }
        Divider()
        Button("Quit OllaPilot Full") { NSApp.terminate(nil) }
    }
}
