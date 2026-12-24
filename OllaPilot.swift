import SwiftUI
import AppKit

let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OllaPilot")
let helper = Bundle.main.url(forResource: "service", withExtension: "sh")!


func command(_ id: String, _ action: String) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = [helper.path, id, action]
    p.standardInput = FileHandle.nullDevice
    return p
}

func capture(_ id: String, _ action: String) async -> String? {
    await Task.detached { () -> String? in
        let p = command(id, action)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }.value
}

func field(_ json: String?, _ path: String...) -> String? {
    guard let json, var value = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return nil }
    for key in path {
        guard let next = (value as? [String: Any])?[key] else { return nil }
        value = next
    }
    return value as? String
}

@MainActor
final class Service: ObservableObject {
    let id: String
    let title: String
    let address: String
    let binary: String
    var log: URL { root.appendingPathComponent(id + ".log") }
    @Published var installed = false
    @Published var needsRepair = false
    @Published var local = ""
    @Published var live: String?
    @Published var latest = ""
    @Published var message = ""
    @Published var checking = false
    @Published var stopping = false
    @Published var child: Process?
    @Published var installer: Process?
    private var refreshing = false
    init(_ isModel: Bool) {
        id = isModel ? "ollama" : "web"
        title = isModel ? "Ollama" : "Open WebUI"
        address = isModel ? "http://127.0.0.1:11434" : "http://127.0.0.1:8080"
        binary = isModel ? "/opt/homebrew/opt/ollama/bin/ollama" : root.appendingPathComponent("env/bin/open-webui").path
    }
    var status: String {
        if installer != nil { return "Installing" }
        if stopping { return "Stopping" }
        if live != nil { return child == nil ? "Online externally" : "Online" }
        if child != nil { return "Waiting for API" }
        if needsRepair { return "Repair needed" }
        return installed ? "Stopped" : "No managed install"
    }
    var comparison: String {
        if checking { return "Checking…" }
        if latest.isEmpty { return "" }
        let v = live ?? local
        if v.isEmpty { return "Latest " + latest }
        let base = String(v.prefix { $0 != "_" })
        if base == latest { return "Up to date" }
        if base.compare(latest, options: .numeric) == .orderedAscending { return "Update available · " + latest }
        return "Latest listed · " + latest
    }
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        live = field(await capture(id, "probe"), "version")
        guard installer == nil else { return }
        let executable = FileManager.default.isExecutableFile(atPath: binary)
        if !executable { local = "" }
        if executable && local.isEmpty {
            local = await capture(id, "version") ?? ""
        }
        needsRepair = id == "web" && executable && (local.isEmpty ||
            !FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("env/bin/python").path))
        installed = executable && !needsRepair
    }
    func check() async {
        checking = true
        defer { checking = false }
        local = ""
        await refresh()
        let result = await capture(id, "latest")
        let version = id == "ollama" ? field(result, "versions", "stable") : field(result, "info", "version")
        latest = version ?? ""
        message = version == nil ? "Release check failed. Check your connection." : ""
    }
    func run(_ action: String) {
        guard child == nil, installer == nil, live == nil else { return }
        let install = action == "install"
        let p = command(id, action)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !FileManager.default.fileExists(atPath: log.path) {
                guard FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            }
            let file = try FileHandle(forWritingTo: log)
            try file.seekToEnd()
            try file.write(contentsOf: Data("\n[\(Date())] \(action)\n".utf8))
            p.standardOutput = file
            p.standardError = file
            p.terminationHandler = { [weak self] finished in
                Task { @MainActor in
                    guard let self else { return }
                    let expected = self.stopping
                    if install { self.installer = nil; self.local = "" }
                    else { self.child = nil; self.stopping = false }
                    if !expected && finished.terminationStatus != 0 {
                        self.local = ""
                        self.message = "Command failed (\(finished.terminationStatus)). See log for details."
                    } else if install { self.message = "Installation complete." }
                    await self.refresh()
                }
            }
            message = ""
            try p.run()
            if install { installer = p } else { child = p }
        } catch { message = error.localizedDescription }
    }
    func stop() {
        guard let child, child.isRunning else { return }
        stopping = true
        child.terminate()
    }
}

struct Card: View {
    @ObservedObject var service: Service
    let busy: Bool
    @State private var confirming = false
    @State private var report = ""
    @State private var inspecting = false
    private var budget: Int { service.id == "ollama" ? 2 : 10 }
    private var blocked: Bool { report.isEmpty || report.contains("Required:") }
    private func inspect() {
        inspecting = true
        report = ""
        Task {
            let result = await capture(service.id, "preflight")
            var details = result ?? ""
            if details.isEmpty { details = "Required: Unable to check dependencies. Verify the bundled service helper." }
            let home = FileManager.default.homeDirectoryForCurrentUser
            if let bytes = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
                let free = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
                details += "\n\nAvailable on home volume: " + free
                if bytes < budget * 1_000_000_000 {
                    details += "\nLow space: Free up space before installing to reduce the risk of failure."
                }
            } else { details += "\n\nAvailable storage could not be determined." }
            report = details
            inspecting = false
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: service.id == "web" ? "bubble.left.and.bubble.right" : "cpu")
                    .foregroundStyle(Color.accentColor)
                Text(service.title).font(.title2.bold())
                if let version = service.live ?? (service.local.isEmpty ? nil : service.local) {
                    Text(version).foregroundStyle(.secondary)
                }
                Spacer()
                Circle().fill(service.live == nil ? Color.gray : Color.green).frame(width: 9, height: 9)
                Text(service.status)
            }
            HStack {
                let endpoint = service.address + (service.id == "ollama" ? "/api" : "")
                Text(endpoint).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(endpoint, forType: .string)
                }.buttonStyle(.link)
                Spacer()
                Text(service.comparison).foregroundStyle(.secondary)
            }
            HStack {
                if service.child != nil {
                    Button("Stop", role: .destructive) { service.stop() }.disabled(service.stopping)
                } else if service.live == nil {
                    if service.installed {
                        Button("Start") { service.run("start") }.buttonStyle(.borderedProminent)
                    } else {
                        Button(service.needsRepair ? "Repair instructions" : "Install") {
                            confirming = true
                            inspect()
                        }.buttonStyle(.borderedProminent).disabled(busy || inspecting)
                        Text("Allow ~\(budget) GB").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Link(service.id == "web" ? "Open WebUI" : "View models", destination: URL(string: service.address + (service.id == "web" ? "/" : "/api/tags"))!)
                    .disabled(service.live == nil)
                Spacer()
                Button("Show log") { NSWorkspace.shared.open(service.log) }
                    .disabled(!FileManager.default.fileExists(atPath: service.log.path))
                Button("Check for updates") { Task { await service.check() } }
                    .disabled(service.checking || busy)
            }
            if !service.message.isEmpty { Text(service.message).font(.callout).textSelection(.enabled) }
        }
        .padding(18)
        .background(.background, in: RoundedRectangle(cornerRadius: 15))
        .sheet(isPresented: $confirming) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Install " + service.title).font(.title2.bold())
                Text("Allow about \(budget) GB for installation and dependencies. This estimate excludes model downloads and future user data.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if inspecting {
                    ProgressView("Checking dependencies and storage…")
                } else {
                    ScrollView {
                        Text(report).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(height: 190)
                    if report.contains("https://brew.sh") {
                        Link("Get Homebrew", destination: URL(string: "https://brew.sh")!)
                    }
                }
                HStack {
                    Button("Cancel") { confirming = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Check again") { inspect() }.disabled(inspecting)
                    Button("Install " + service.title) {
                        confirming = false
                        service.run("install")
                    }.buttonStyle(.borderedProminent)
                    .disabled(inspecting || blocked || busy || service.installed || service.live != nil)
                }
            }.padding(24).frame(width: 490)
        }
        .task {
            while !Task.isCancelled {
                await service.refresh()
                do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { break }
            }
        }
    }
}

@MainActor
final class Lifecycle: NSObject, NSApplicationDelegate {
    let model = Service(true)
    let web = Service(false)
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.installer != nil || web.installer != nil {
            let alert = NSAlert()
            alert.messageText = "Installation is still running"
            alert.informativeText = "Wait for the installer to finish before quitting."
            alert.runModal()
            sender.windows.first { $0.title == "OllaPilot" }?.makeKeyAndOrderFront(nil)
            return .terminateCancel
        }
        web.stop()
        model.stop()
        return .terminateNow
    }
}

@main
@MainActor
struct OllaPilot: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var lifecycle
    var body: some Scene {
        Window("OllaPilot", id: "dashboard") {
            Dashboard(model: lifecycle.model, web: lifecycle.web)
        }.windowResizability(.contentSize)
    }
}

struct Dashboard: View {
    @ObservedObject var model: Service
    @ObservedObject var web: Service
    var body: some View {
            let busy = model.installer != nil || web.installer != nil
            VStack(alignment: .leading, spacing: 14) {
                Text("OllaPilot").font(.largeTitle.bold())
                Text("Local AI services  /  This Mac").foregroundStyle(.secondary)
                Card(service: model, busy: busy)
                Card(service: web, busy: busy)
                Text(busy ? "Keep OllaPilot open until installation finishes." : "Quit stops managed services. External services are monitored only.")
                    .foregroundStyle(.secondary)
            }
            .padding(22).frame(minWidth: 650)
            .interactiveDismissDisabled(busy)
    }
}
