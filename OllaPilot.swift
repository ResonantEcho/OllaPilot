import SwiftUI
import AppKit

#if FULL
let editionTitle = "OllaPilot Full"
let dashboardHeight: CGFloat = 565
#else
let editionTitle = "OllaPilot Lite"
let dashboardHeight: CGFloat = 740
#endif

let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/OllaPilot")



func command(_ id: String, _ action: String) -> Process {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/bash")
    let desktop = Chat(rawValue: id)?.desktop == true
    let script = Engine(rawValue: id)?.usesHelper == true ? "engines" : desktop ? "desktop" : (id == "libre" ? "libre" : "service")
    let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/" + script + ".sh")
    p.arguments = [helper.path] + (id == "libre" ? [action] : [id, action])
    p.standardInput = FileHandle.nullDevice
#if FULL
    if action == "install" || action == "setup" { InstallStage.prepare(p) }
#endif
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

// Wait for the owning termination handler to release the original process.
// Never schedule a delayed launch after a declined or timed-out shutdown.
@MainActor
func waitForExit(attempts: Int = 150, _ exited: () -> Bool) async -> Bool {
    for _ in 0..<attempts {
        if exited() { return true }
        do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return false }
    }
    return exited()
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
    @Published private(set) var restarting = false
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
        if restarting { return "Restarting" }
        if installer != nil { return "Installing" }
        if stopping { return "Stopping" }
        if live != nil { return child == nil ? "External" : "Online" }
        if child != nil { return "Starting" }
        if needsRepair { return "Repair needed" }
        return installed ? "Stopped" : "Not installed"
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
        if refreshing {
            while refreshing && !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
            return
        }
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
    func run(_ action: String, engine: Engine = .ollama) {
        guard child == nil, installer == nil, live == nil else { return }
        let install = action == "install"
        let p = command(id, action)
        if id == "web" && action == "start" { p.arguments = (p.arguments ?? []) + [engine.rawValue] }
#if FULL
        if id == "ollama" && action == "start" {
            if LibraryLocation.custom != nil && !LibraryLocation.valid(LibraryLocation.folder) {
                message = "Reconnect the model drive or change the folder in Storage & updates."
                return
            }
            var environment = ProcessInfo.processInfo.environment
            environment["OLLAMA_MODELS"] = LibraryLocation.folder.path
            p.environment = environment
        }
#endif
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
            if install {
                installer = p
                message = ""
                Task {
                    defer { try? file.close() }
                    do {
                        let success = try await InstallControl.shared.run(p)
                        message = success ? "Installation complete." : "Installation failed. See log for details."
                    } catch is CancellationError { message = InstallControl.canceled }
                    catch { message = error.localizedDescription }
                    installer = nil
                    local = ""
                    await refresh()
                }
                return
            }
            p.terminationHandler = { [weak self] finished in
                Task { @MainActor in
                    guard let self else { return }
                    guard self.child === finished else { return }
                    let expected = self.stopping
                    self.child = nil
                    self.stopping = false
                    if !expected && finished.terminationStatus != 0 {
                        self.local = ""
                        self.message = "Command failed (\(finished.terminationStatus)). See log for details."
                    }
                    await self.refresh()
                }
            }
            message = ""
            try p.run()
            child = p
        } catch { message = error.localizedDescription }
    }
    var endpointReady: Bool { live != nil && !stopping && !restarting }
    var canRestart: Bool { canStop && endpointReady && installer == nil }
    func restart(engine: Engine) {
        guard canRestart else { return }
        restarting = true
        message = ""
        stop()
        Task {
            defer { restarting = false }
            guard await waitForExit({ self.child == nil }) else {
                message = "Shutdown timed out. No second instance was launched."
                return
            }
            await refresh()
            guard live == nil, child == nil else {
                message = "Another service is active. Restart skipped."
                return
            }
            run("start", engine: engine)
        }
    }
    var canStop: Bool { child?.isRunning == true && !stopping }

    static func stopAll(model: Service, web: Service) {
        web.stop()
        model.stop()
    }

    func stop() {
        guard canStop, let child else { return }
        stopping = true
        child.terminate()
    }
}


@MainActor
final class Setup: ObservableObject {
    @Published var busy = false
    @Published var detail = ""
    @Published var installing = false
    let log = root.appendingPathComponent("setup.log")

    func begin(_ model: Service, _ web: Service, install: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            if install {
                installing = true
                defer { installing = false }
                detail = "Installing missing components…"
                do {
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                           attributes: [.posixPermissions: 0o700])
                    if !FileManager.default.fileExists(atPath: log.path) {
                        guard FileManager.default.createFile(atPath: log.path, contents: nil,
                            attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
                    }
                    let file = try FileHandle(forWritingTo: log)
                    defer { try? file.close() }
                    try file.seekToEnd()
                    try file.write(contentsOf: Data("\n[\(Date())] Setup\n".utf8))
                    let p = command("both", "setup")
                    p.standardOutput = file
                    p.standardError = file
                    let success = try await InstallControl.shared.run(p, combined: true)
                    guard success else { detail = "Setup paused. Check the setup log and retry."; return }
                } catch is CancellationError {
                    detail = "Setup canceled. Completed packages were kept. Retry setup to continue."
                    await model.refresh()
                    await web.refresh()
                    return
                } catch { detail = error.localizedDescription; return }
            }
            for service in [model, web] {
                detail = "Starting \(service.title)…"
                await service.refresh()
                if service.live != nil { continue }
                if service.child == nil { service.run("start") }
                let limit = Date().addingTimeInterval(service.id == "web" ? 300 : 60)
                while service.live == nil && service.child != nil && Date() < limit {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await service.refresh()
                }
                guard service.live != nil else {
                    detail = "\(service.title) did not respond. Check its log."
                    return
                }
            }
            detail = ""
        }
    }
}

struct Plan: Identifiable {
    let id: String
    let title: String
    let budget: Int
}

struct InstallSheet: View {
    @ObservedObject var setup: Setup
    let plan: Plan
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var report = ""
    @State private var inspecting = true
    @State private var pass = 0
    @State private var brewError = false
    @State private var brewCanceled = false
    private func installBrew() {
        guard !setup.busy else { return }
        setup.busy = true
#if FULL
        InstallStage.clear()
#endif
        setup.detail = "Installing Homebrew…"
        brewError = false
        brewCanceled = false
        Task {
            let process = command("homebrew", "install")
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { brewError = !(try await InstallControl.shared.run(process)) }
            catch is CancellationError { brewCanceled = true }
            catch { brewError = true }
            setup.detail = ""
            setup.busy = false
            inspecting = true
            pass += 1
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(plan.title, systemImage: "square.and.arrow.down").font(.title2.bold())
            Text("Allow about \(plan.budget) GB for apps and dependencies. Models and personal data are extra.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if plan.id == "both" {
                Text("After installation, OllaPilot starts the local services in order. External services stay under their current management.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            if setup.busy {
#if FULL
                VStack(alignment: .leading, spacing: 12) {
                    InstallMeter(fallback: "Preparing Homebrew…")
                    Text("Approve the macOS prompt if asked.").foregroundStyle(.secondary)
                }.frame(height: 170)
#else
                ProgressView("Installing Homebrew… Approve the macOS prompt if asked.").frame(height: 170)
#endif
            } else if inspecting {
#if FULL
                ProgressView("Checking dependencies and storage…").progressViewStyle(.linear).frame(height: 170)
#else
                ProgressView("Checking dependencies and storage…").frame(height: 170)
#endif
            } else {
                ScrollView {
                    Text(report).lineSpacing(4).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 220)
                if report.contains("https://brew.sh") {
                    if report.contains("Homebrew is missing") {
                        HStack {
                            Button("Install Homebrew") { installBrew() }.buttonStyle(.borderedProminent)
                            Text("macOS may ask for administrator approval.").font(.caption)
                        }
                    }
                    if brewError || report.contains("needs repair") {
                        Text("Setup could not verify Homebrew. Check your connection and administrator approval, then retry.")
                            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        Link("Homebrew support", destination: URL(string: "https://brew.sh")!)
                    }
                }
            }
            if brewCanceled { Text("Homebrew installation canceled. You can retry above.") }
            CancelInstallation()
            if !setup.busy {
                HStack {
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Check again") { inspecting = true; pass += 1 }.disabled(inspecting)
                    Button(plan.id == "both" ? "Install and start" : "Install") {
                        dismiss()
                        confirm()
                    }.buttonStyle(.borderedProminent)
                        .disabled(inspecting || report.isEmpty || report.contains("Required:"))
                }
            }
        }.padding(24).frame(width: 510)
        .interactiveDismissDisabled(setup.busy)
        .task(id: pass) {
            var result = await capture(plan.id, "preflight") ?? ""
            if result.isEmpty { result = "Required: Unable to check dependencies. Verify the bundled helper." }
            let home = FileManager.default.homeDirectoryForCurrentUser
            if let bytes = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
                result += "\n\nAvailable on this Mac: " + ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
                if bytes < plan.budget * 1_000_000_000 { result += "\nLow storage. Free up space before continuing." }
            } else { result += "\nStorage estimate unavailable." }
            report = result
            inspecting = false
        }
    }
}

struct Card: View {
    @ObservedObject var service: Service
    let busy: Bool
    @Binding var plan: Plan?
    var backend: Engine = .ollama
    var canLaunch = true
    private var engine: Bool { service.id == "ollama" }
    private var tint: Color { engine ? .indigo : .teal }
    private var endpoint: String { service.address + (engine ? "/api" : "") }
    private var statusColor: Color {
        if service.needsRepair || service.stopping { return .orange }
        if service.live != nil { return .green }
        return service.child != nil || service.installer != nil ? .blue : .secondary
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: engine ? "cpu" : "bubble.left.and.bubble.right.fill")
                    .font(.title2).foregroundStyle(tint).frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(service.title).font(.title3.bold())
                        Text(service.live ?? service.local).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Text(engine ? "Model server" : "Chat workspace").foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(service.status).font(.callout.weight(.medium))
                }.padding(.vertical, 5).padding(.horizontal, 10).background(statusColor.opacity(0.12), in: Capsule())
            }
            if (engine && service.endpointReady) || !service.comparison.isEmpty {
                HStack {
                    if engine && service.endpointReady {
                        Text(endpoint).font(.callout.monospaced()).textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(endpoint, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.borderless)
                            .help("Copy local address").accessibilityLabel("Copy local address")
                    }
                    Spacer()
                    if !service.comparison.isEmpty {
                        Text(service.comparison).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Divider()
            HStack(spacing: 12) {
                Group {
                    if service.child != nil {
                        if service.canRestart {
                            Button("Restart") { service.restart(engine: backend) }
                                .help("Restart " + service.title + ". Active requests may be interrupted.")
                        }
                        Button("Stop", role: .destructive) { service.stop() }.disabled(service.stopping)
                    } else if service.live == nil {
                        if service.installed {
                            Button("Start") { service.run("start", engine: backend) }.buttonStyle(.borderedProminent).disabled(!canLaunch)
                        } else {
                            Button(service.needsRepair ? "Repair instructions" : "Install") {
                                plan = Plan(id: service.id, title: "Install " + service.title, budget: engine ? 2 : 10)
                            }.buttonStyle(.borderedProminent)
                            Text(engine ? "Allow ~2 GB" : "Allow ~10 GB").foregroundStyle(.secondary)
                        }
                    }
                }.disabled(busy)
                if service.endpointReady {
                    if engine { Link("Model API", destination: URL(string: service.address + "/api/tags")!) }
                    else { PortalButton(url: URL(string: service.address)!) }
                }
                Spacer()
                Button("Show log") { NSWorkspace.shared.open(service.log) }
                    .disabled(!FileManager.default.fileExists(atPath: service.log.path))
                Button("Check for updates") { Task { await service.check() } }.disabled(service.checking || busy)
            }
            if !service.message.isEmpty { Text(service.message).font(.callout).textSelection(.enabled) }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
#if !FULL
        .task {
            while !Task.isCancelled {
                await service.refresh()
                do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { break }
            }
        }
#endif
    }
}
@MainActor
final class Lifecycle: NSObject, NSApplicationDelegate {
    let model = Service(true)
    let web = Service(false)
    let setup = Setup()
    let clients = Clients()
    let engines = Engines()
    // The two editions share service environments, data and ports.
    private var lockFile: Int32 = -1
    func applicationWillFinishLaunching(_ notification: Notification) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        lockFile = Darwin.open(root.appendingPathComponent("dashboard.lock").path,
                               O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        if lockFile < 0 || flock(lockFile, LOCK_EX | LOCK_NB) != 0 {
            let alert = NSAlert()
            alert.messageText = "Cannot open " + editionTitle
            alert.informativeText = "Quit the other edition first. If neither is running, check write access to OllaPilot in Application Support."
            alert.runModal()
            exit(1)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.restarting || web.restarting || engines.restarting || engines.installing || engines.studio.busy || clients.busy || setup.busy || model.installer != nil || web.installer != nil {
            let alert = NSAlert()
            alert.messageText = "An operation is still running"
            alert.informativeText = "Wait for it to finish before quitting."
            alert.runModal()
            sender.windows.first { $0.title == "OllaPilot" }?.makeKeyAndOrderFront(nil)
            return .terminateCancel
        }
        for chat in Array(clients.owned.keys) { clients.quit(chat) }
        if clients.managesLibre || engines.owned {
            Task {
                await clients.stopAll()
                await engines.stop()
                Service.stopAll(model: model, web: web)
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        Service.stopAll(model: model, web: web)
        return .terminateNow
    }
}

#if !STOP_TESTS
@main
@MainActor
struct OllaPilot: App {
    @NSApplicationDelegateAdaptor(Lifecycle.self) private var lifecycle
    var body: some Scene {
        Window("OllaPilot", id: "dashboard") {
            Dashboard(engines: lifecycle.engines, model: lifecycle.model, web: lifecycle.web, setup: lifecycle.setup, clients: lifecycle.clients)
        }.defaultSize(width: 780, height: dashboardHeight).windowResizability(.contentMinSize)
#if FULL
        MenuBarExtra("OllaPilot Full", systemImage: "paperplane.fill") {
            PilotMenu(engines: lifecycle.engines, model: lifecycle.model, web: lifecycle.web, clients: lifecycle.clients, setup: lifecycle.setup)
        }
#endif
    }
}

#endif

private struct BuildFooter: View {
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    var body: some View {
        if let build {
            Text((version.map { "v" + $0 + " · " } ?? "") + "Build " + build)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 20).padding(.vertical, 7)
                .background(.regularMaterial)
        }
    }
}

struct Dashboard: View {
    @ObservedObject var engines: Engines
    @ObservedObject var model: Service
    @ObservedObject var web: Service
    @ObservedObject var setup: Setup
    @ObservedObject var clients: Clients
    @State private var plan: Plan?
#if FULL
    @State private var panel: ToolPanel?
#endif
    @State private var ready = false
    private var busy: Bool { web.restarting || model.restarting || engines.busy || clients.busy || setup.busy || model.installer != nil || web.installer != nil }
    private var chosen: Chat { clients.choice }
    private var missingModel: Bool { !model.installed && model.live == nil }
    private var budget: Int {
        (missingModel ? 2 : 0) + (web.installed || web.live != nil ? 0 : 10)
    }
    private var online: Bool { model.endpointReady && web.endpointReady }
    private var subtitle: String {
        if !ready { return "Checking this Mac…" }
        if model.restarting { return "Restarting Ollama…" }
        if web.restarting { return "Restarting Open WebUI…" }
        if engines.restarting { return "Restarting " + engines.selected.title + "…" }
        if engines.installing { return "Installing " + engines.selected.title + "…" }
        if clients.busy { return clients.operation }
        if setup.busy { return setup.detail }
        if engines.alternate && model.installer == nil && web.installer == nil {
            return engines.selected.title + " · " + engines.status + " · " + chosen.title
        }
        if busy { return "Installing \(model.installer != nil ? model.title : web.title)…" }
        if chosen == .web && !online && budget > 0 { return "Complete setup  ·  Allow ~\(budget) GB" }
        return (model.live != nil ? "Ollama online" : "Ollama offline") + "  ·  " + chosen.title
    }
    private var engineLocked: Bool {
        model.child != nil || web.child != nil || clients.hasManaged || engines.owned
    }
    private func launchEngine() {
        guard ready, !busy, engines.alternate, !engines.conflict else { return }
#if FULL
        serverOpen = true
#endif
        let engine = engines.selected
        if engine.usesHelper && !engines.available {
            plan = Plan(id: engine.id, title: "Install " + engine.title, budget: engine == .mlx ? 4 : 2)
        } else { engines.start() }
    }
    private var enginePanel: some View {
        VStack(spacing: 10) {
            EnginePicker(engines: engines, locked: engineLocked, busy: busy || !ready, launch: launchEngine)
            if !engines.alternate { Card(service: model, busy: busy || !ready, plan: $plan) }
        }
    }
    private var chatPanel: some View {
        VStack(spacing: 12) {
            InterfacePicker(clients: clients, web: web, busy: busy || !ready, alternate: engines.alternate)
            if chosen == .web {
                if engines.alternate {
                    Text("Managed Open WebUI uses a separate account and chat history for each alternate engine. External portals keep their own settings.").foregroundStyle(.secondary)
                }
                Card(service: web, busy: busy || !ready, plan: $plan, backend: engines.selected, canLaunch: !engines.alternate || engines.online)
            } else if engines.alternate && chosen == .libre {
                Text("LibreChat requires Ollama. Choose another interface or switch engines.")
            } else {
                ClientCard(clients: clients, model: model, busy: busy || !ready, plan: $plan, engines: engines)
            }
        }
    }
    private var portal: URL? {
        switch chosen {
        case .web: return web.endpointReady ? URL(string: web.address) : nil
        case .libre: return clients.librePortal
        case .custom: return clients.customPortal
        default: return nil
        }
    }
    private var actionLabel: String {
        if portal != nil && (engines.alternate ? engines.online : model.endpointReady) { return "Launch Web Portal" }
        if chosen == .custom && (engines.alternate ? engines.online : model.endpointReady) { return "Check portal" }
        if engines.alternate {
            if !engines.online { return engines.owned ? engines.status : engines.action }
            if chosen == .web && web.child != nil && !web.endpointReady { return "Starting…" }
            if chosen == .web { return web.endpointReady ? "Launch Web Portal" : web.installed ? "Start WebUI" : "Install WebUI" }
            if chosen == .engine || chosen == .libre { return "Copy API" }
            if clients.active(chosen) { return "Open chat" }
            return clients.installed(chosen) ? "Start chat" : "Install chat"
        }
        if chosen == .web { return online ? "Launch Web Portal" : (budget > 0 ? "Set up both" : "Start services") }
        if missingModel { return "Install Ollama" }
        if chosen == .custom || chosen == .engine {
            if model.live == nil { return "Start Ollama" }
            return "View models"
        }
        if chosen == .libre && clients.libre == "starting" { return "Starting…" }
        if chosen == .libre && clients.libre == "partial" { return "Check log" }
        if clients.active(chosen) { return "Open chat" }
        return clients.installed(chosen) ? "Start services" : "Install chat"
    }
    private func primaryAction() {
        guard ready, !busy, !web.stopping else { return }
        if (engines.alternate ? engines.online : model.endpointReady) {
            if let portal { NSWorkspace.shared.open(portal); return }
            if chosen == .custom {
#if FULL
                chatOpen = true
#endif
                Task { await clients.checkPortal() }
                return
            }
        }
        if engines.alternate {
            if !engines.online { launchEngine(); return }
            if chosen == .web {
                if web.child != nil && !web.endpointReady { return }
                if web.endpointReady { NSWorkspace.shared.open(URL(string: web.address)!) }
                else if web.installed { web.run("start", engine: engines.selected) }
                else { plan = Plan(id: "web", title: "Install Open WebUI", budget: 10) }
            } else if chosen.desktop {
                if clients.active(chosen) { clients.open(chosen) }
                else if clients.installed(chosen) { clients.perform(chosen, "start", model: model, useOllama: false) }
                else { plan = Plan(id: chosen.id, title: "Install " + chosen.title, budget: chosen.budget) }
            } else {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(engines.selected.base, forType: .string)
            }
            return
        }
        guard ready, !busy, !model.stopping, !web.stopping,
              chosen != .libre || !["starting", "partial", "external"].contains(clients.libre) else { return }
        if chosen == .web {
            if online { NSWorkspace.shared.open(URL(string: web.address)!) }
            else if budget > 0 { plan = Plan(id: "both", title: "Set up both services", budget: budget) }
            else { setup.begin(model, web, install: false) }
        } else if missingModel {
            plan = Plan(id: "ollama", title: "Install Ollama", budget: 2)
        } else if chosen == .custom || chosen == .engine {
            if model.live == nil { model.run("start") }
            else {
#if FULL
                panel = .models
#else
                NSWorkspace.shared.open(URL(string: model.address + "/api/tags")!)
#endif
            }
        } else if clients.active(chosen) { clients.open(chosen) }
        else if clients.installed(chosen) { clients.perform(chosen, "start", model: model) }
        else { plan = Plan(id: chosen.id, title: "Install " + chosen.title, budget: chosen.budget) }
    }
    private func stopManaged() {
            guard !busy else { return }
            Task {
                await clients.stopAll()
                await engines.stop()
                Service.stopAll(model: model, web: web)
                setup.detail = ""
            }
    }
    private var stopServices: some View {
        Button(action: stopManaged) {
            Label("Stop services", systemImage: "stop.fill")
                .font(.headline).foregroundStyle(.white)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .background(.white.opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.5)))
        }
        .buttonStyle(.plain)
        .help("Stop all services started by this app. External services keep running.")
        .disabled(busy)
    }
    private var banner: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 62, height: 62)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(editionTitle).font(.system(size: 26, weight: .bold, design: .rounded))
                Text(subtitle).font(.callout).foregroundStyle(.white.opacity(0.9))
            }.foregroundStyle(.white)
            Spacer()
            if engines.owned || web.canStop || model.canStop || clients.hasManaged {
                stopServices
            }
            if busy || !ready {
#if FULL
                if !ready { ProgressView().controlSize(.small).colorScheme(.dark) }
#else
                ProgressView().controlSize(.small).colorScheme(.dark)
#endif
            } else {
                Button(action: primaryAction) {
                    Label(actionLabel, systemImage: actionLabel.hasPrefix("Install") || actionLabel.hasPrefix("Set") ? "arrow.down.circle" : "arrow.up.right")
                        .font(.headline).padding(.horizontal, 14).padding(.vertical, 9)
                        .foregroundStyle(Color(red: 0.10, green: 0.17, blue: 0.36))
                        .background(.white, in: Capsule())
                }.buttonStyle(.plain).disabled(engines.conflict || (engines.owned && !engines.online) || model.stopping || web.stopping || (!engines.alternate && chosen == .libre && ["starting", "partial", "external"].contains(clients.libre)))
            }
        }
        .padding(22)
        .background(LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.38),
            Color(red: 0.22, green: 0.28, blue: 0.61), Color(red: 0.04, green: 0.40, blue: 0.48)],
            startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
    }
#if FULL
    @AppStorage("serverOpen") private var serverOpen = false
    @AppStorage("chatOpen") private var chatOpen = false
    private var chatSummary: String {
        switch chosen {
        case .engine: return chosen.title
        case .custom: return chosen.title + (clients.customPortal != nil ? " · Online" : Chat.localURL(clients.custom) == nil ? " · Set address" : " · Offline")
        case .web: return chosen.title + " · " + web.status
        default: return chosen.title + " · " + clients.status(chosen)
        }
    }
    private var sections: some View {
        VStack(spacing: 12) {
            if !engines.alternate && !setup.busy && !setup.detail.isEmpty && !online {
                Label(setup.detail, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            DashboardSection(title: "AI engine", symbol: "cpu",
                             summary: engines.selected.title + " · " + (engines.alternate ? engines.status : model.status),
                             color: .indigo, expanded: $serverOpen) { enginePanel }
            DashboardSection(title: "Chat", symbol: chosen.symbol, summary: ready ? chatSummary : "Checking…",
                             color: .teal, expanded: $chatOpen) { chatPanel }
            FullTools(engines: engines, model: model, web: web, clients: clients, primary: primaryAction,
                      actionLabel: actionLabel, busy: busy || !ready, panel: $panel)
            HStack {
                Text(busy ? "Keep OllaPilot open until setup finishes." : "Quitting stops services started here.")
                Spacer()
                if FileManager.default.fileExists(atPath: setup.log.path) {
                    Button("Setup log") { NSWorkspace.shared.open(setup.log) }.buttonStyle(.link)
                }
            }.font(.callout).foregroundStyle(.secondary)
        }.padding(.horizontal, 20).padding(.bottom, 16)
    }
    private var fullDashboard: some View {
        VStack(spacing: 12) {
            banner.padding(.horizontal, 20).padding(.top, 20)
            if engines.installing || setup.installing || clients.installing || model.installer != nil || web.installer != nil {
                InstallMeter(fallback: subtitle).padding(.horizontal, 26)
            } else if busy {
                ProgressView().progressViewStyle(.linear).padding(.horizontal, 26)
            }
            if plan == nil { CancelInstallation().padding(.horizontal, 26) }
            ScrollView { sections }
        }
        .onChange(of: engines.message) { _, notice in
            if !notice.isEmpty { serverOpen = true }
        }
        .onChange(of: model.message) { _, message in
            if !engines.alternate && !message.isEmpty { serverOpen = true }
        }
        .onChange(of: web.message) { _, message in
            if !message.isEmpty && chosen == .web { chatOpen = true }
        }
        .onChange(of: clients.notices[chosen]) { _, notice in
            if notice != nil { chatOpen = true }
        }
        .onChange(of: clients.installing) { _, active in
            if !active { chatOpen = true }
        }
        .task(id: ready) {
            guard ready else { return }
            while !Task.isCancelled {
                await model.refresh()
                await web.refresh()
                do { try await Task.sleep(nanoseconds: 4_000_000_000) } catch { break }
            }
        }
    }
#endif
    var body: some View {
        Group {
#if FULL
            fullDashboard
#else
        VStack(spacing: 0) {
        if plan == nil { CancelInstallation().padding(.horizontal, 20).padding(.top, 8) }
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            banner
            GuideButtons()
            if !engines.alternate && !setup.busy && !setup.detail.isEmpty && !online {
                Label(setup.detail, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            enginePanel
            chatPanel
            HStack {
                Label(busy ? "Keep OllaPilot open during setup." : "Quitting stops services started here.",
                      systemImage: "info.circle").foregroundStyle(.secondary)
                Spacer()
                if FileManager.default.fileExists(atPath: setup.log.path) {
                    Button("Setup log") { NSWorkspace.shared.open(setup.log) }.buttonStyle(.link)
                }
            }.font(.callout).padding(.horizontal, 4)
        }
          .padding(20)
        }
        }
#endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { BuildFooter() }
        .frame(minWidth: 740, minHeight: 530)
        .background(LinearGradient(colors: [Color.indigo.opacity(0.09), Color.teal.opacity(0.055)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .interactiveDismissDisabled(busy)
        .task {
            await model.refresh()
            await web.refresh()
            for chat in Chat.allCases where chat.desktop { await clients.scan(chat) }
            ready = true
            while !Task.isCancelled {
#if !FULL
                if chosen != .web { await web.refresh() }
#endif
                await clients.refresh()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
            }
        }
        .task(id: chosen == .custom ? clients.custom : nil) {
            repeat {
                await clients.checkPortal()
                guard chosen == .custom else { return }
                do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: engines.selected) {
            guard engines.alternate else { return }
            while !Task.isCancelled {
                await engines.refresh()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { break }
            }
        }
        .onChange(of: engines.selected, initial: true) { _, value in
            if value != .ollama && chosen == .libre && !clients.managesLibre { clients.choice = .web }
        }
        .task(id: chosen) {
            if chosen == .libre || chosen.desktop { await clients.scan(chosen) }
        }
#if FULL
        .onReceive(NotificationCenter.default.publisher(for: .pilotAction)) { event in
            guard plan == nil, panel == nil, NSApp.modalWindow == nil,
                  NSApp.windows.allSatisfy({ $0.attachedSheet == nil }) else { return }
            switch event.object as? String {
            case "models": if !engines.alternate { panel = .models }
            case "primary": primaryAction()
            case "stop": stopManaged()
            default: break
            }
        }
#endif
        .sheet(item: $plan) { selected in
            InstallSheet(setup: setup, plan: selected) {
                guard !busy else { return }
#if FULL
                InstallStage.clear()
#endif
                if Engine(rawValue: selected.id)?.usesHelper == true {
                    if selected.id == engines.selected.id { engines.install() }
                } else if selected.id == "both" { setup.begin(model, web, install: true) }
                else if let chat = Chat(rawValue: selected.id), chat.desktop || chat == .libre {
                    clients.perform(chat, "install", model: model)
                } else { (selected.id == "ollama" ? model : web).run("install") }
            }
        }
    }
}
