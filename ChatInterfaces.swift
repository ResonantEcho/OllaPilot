import AppKit
import SwiftUI

enum Chat: String, CaseIterable, Identifiable {
    case web, anything, chatbox, cherry, lobe, libre, custom, engine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .web: return "Open WebUI"
        case .anything: return "AnythingLLM"
        case .chatbox: return "Chatbox"
        case .cherry: return "Cherry Studio"
        case .lobe: return "LobeHub"
        case .libre: return "LibreChat"
        case .custom: return "Custom URL"
        case .engine: return "Engine only"
        }
    }
    var symbol: String {
        switch self {
        case .web: return "bubble.left.and.bubble.right.fill"
        case .anything: return "doc.text.magnifyingglass"
        case .chatbox: return "text.bubble.fill"
        case .cherry: return "square.grid.2x2.fill"
        case .lobe: return "circle.hexagongrid.fill"
        case .libre: return "rectangle.3.group.bubble.fill"
        case .custom: return "link"
        case .engine: return "cpu"
        }
    }
    var color: Color {
        switch self {
        case .web: return .teal
        case .anything: return .blue
        case .chatbox: return .indigo
        case .cherry: return .pink
        case .lobe: return .purple
        case .libre: return .green
        case .custom: return .orange
        case .engine: return .secondary
        }
    }
    var summary: String {
        switch self {
        case .web: return "Browser chat"
        case .anything: return "Documents"
        case .chatbox: return "Everyday chat"
        case .cherry: return "Multi-model"
        case .lobe: return "Agents"
        case .libre: return "Docker chat"
        case .custom: return "Local website"
        case .engine: return "API access"
        }
    }
    var desktop: Bool { [.anything, .chatbox, .cherry, .lobe].contains(self) }
    var budget: Int { self == .libre ? 8 : (self == .web ? 10 : 2) }
    static func portalResponded(_ status: Int) -> Bool {
        (200..<400).contains(status) || [401, 403, 405].contains(status)
    }
    static func localURL(_ text: String) -> URL? {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              ["localhost", "127.0.0.1", "[::1]", "::1"].contains(parts.host?.lowercased() ?? ""),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              (1...65535).contains(parts.port ?? 80) else { return nil }
        return parts.url
    }
}

struct PortalButton: View {
    let url: URL
    var body: some View {
        Button { NSWorkspace.shared.open(url) } label: {
            Label("Launch Web Portal", systemImage: "safari")
        }.buttonStyle(.borderedProminent).help("Open in your default browser")
    }
}

@MainActor
final class Clients: ObservableObject {
    @Published var choice = Chat(rawValue: UserDefaults.standard.string(forKey: "chatInterface") ?? "") ?? .web {
        didSet { UserDefaults.standard.set(choice.id, forKey: "chatInterface") }
    }
    @Published var custom = UserDefaults.standard.string(forKey: "customChatURL") ?? ""
    @Published private(set) var customPortal: URL?
    func checkPortal() async {
        guard choice == .custom, let url = Chat.localURL(custom) else { customPortal = nil; return }
        let reachable = await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
            p.arguments = ["-q", "--noproxy", "*", "--globoff", "--head", "--silent", "--max-time", "2",
                           "--output", "/dev/null", "--write-out", "%{http_code}", url.absoluteString]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            do { try p.run() } catch { return false }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0, let status = Int(String(decoding: data, as: UTF8.self)) else { return false }
            return Chat.portalResponded(status)
        }.value
        guard !Task.isCancelled, choice == .custom, Chat.localURL(custom) == url else { return }
        customPortal = reachable ? url : nil
    }
    func savePortal(_ url: URL) {
        customPortal = nil
        custom = url.absoluteString
        UserDefaults.standard.set(custom, forKey: "customChatURL")
    }
    @Published private(set) var paths: [Chat: URL] = [:]
    @Published private(set) var running: [Chat: NSRunningApplication] = [:]
    @Published private(set) var owned: [Chat: NSRunningApplication] = [:]
    @Published private(set) var libre = "absent"
    @Published var libreVersion = ""
    @Published var operation = ""
    @Published var installing = false
    @Published var notices: [Chat: String] = [:]
    @Published var latest: [Chat: String] = [:]
    private var checking = false
    private var stopping = Set<Chat>()
    var busy: Bool { !operation.isEmpty }
    var managesLibre: Bool { ["online", "starting", "partial"].contains(libre) }
    var hasManaged: Bool { managesLibre || owned.values.contains { !$0.isTerminated } }

    func installed(_ chat: Chat) -> Bool {
        if chat == .libre { return managesLibre || libre == "installed" }
        return paths[chat] != nil
    }
    func active(_ chat: Chat) -> Bool {
        if chat == .libre { return managesLibre || libre == "external" }
        return running[chat]?.isTerminated == false
    }
    func canStop(_ chat: Chat) -> Bool {
        if chat == .libre { return managesLibre }
        return owned[chat]?.isTerminated == false && !stopping.contains(chat)
    }
    func status(_ chat: Chat) -> String {
        if stopping.contains(chat) { return "Stopping" }
        if chat == .libre {
            if libre == "partial" { return "Database only · Stop and retry" }
            if libre == "starting" { return "Starting" }
            if libre == "unavailable" { return "Docker unavailable" }
        }
        if active(chat) { return canStop(chat) ? "Running" : "External" }
        return installed(chat) ? "Installed" : "Not installed"
    }
    func version(_ chat: Chat) -> String {
        if chat == .libre { return libreVersion }
        guard let url = paths[chat] else { return "" }
        return Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
    func log(_ chat: Chat) -> URL { root.appendingPathComponent(chat.id + ".log") }

    func scan(_ chat: Chat) async {
        if chat == .libre {
            libre = await capture(chat.id, "status") ?? "unavailable"
        } else if chat.desktop {
            if let path = await capture(chat.id, "path"), path.hasSuffix(".app"), path.hasPrefix("/") {
                paths[chat] = URL(fileURLWithPath: path)
            } else { paths[chat] = nil }
            observe()
        }
    }
    func observe() {
        let apps = NSWorkspace.shared.runningApplications
        for chat in Chat.allCases where chat.desktop {
            if owned[chat]?.isTerminated == true {
                owned[chat] = nil
                stopping.remove(chat)
            }
            if let app = owned[chat] { running[chat] = app; continue }
            guard let path = paths[chat] else { running[chat] = nil; continue }
            running[chat] = apps.first {
                !$0.isTerminated && $0.bundleURL?.resolvingSymlinksInPath().path == path.resolvingSymlinksInPath().path
            }
        }
    }
    func refresh() async {
        guard !checking, !busy else { return }
        checking = true
        defer { checking = false }
        observe()
        if choice == .libre || managesLibre { await scan(.libre) }
        if choice.desktop { await scan(choice) }
    }
    func execute(_ chat: Chat, _ action: String) async throws -> Bool {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = log(chat)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data("\n[\(Date())] \(action)\n".utf8))
        let process = command(chat.id, action)
        process.standardOutput = file
        process.standardError = file
        if action == "install" { return try await InstallControl.shared.run(process) }
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<Bool, Error>) in
            process.terminationHandler = { p in done.resume(returning: p.terminationStatus == 0) }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
    }
    func perform(_ chat: Chat, _ action: String, model: Service, useOllama: Bool = true) {
        guard !busy, chat.desktop || chat == .libre else { return }
        operation = ["restart":"Restarting", "install":"Installing", "stop":"Stopping", "check":"Checking"][action] ?? "Starting"
        operation += " " + chat.title + "…"
        notices[chat] = nil
        installing = action == "install"
        Task {
            defer { operation = ""; installing = false }
            do {
                if action == "check" {
                    let value = await capture(chat.id, "latest") ?? ""
                    if chat == .libre { libreVersion = await capture(chat.id, "version") ?? "" }
                    latest[chat] = value
                    if value.isEmpty { notices[chat] = "Release information unavailable." }
                    return
                }
                await scan(chat)
                let restarting = action == "restart"
                if restarting {
                    guard canStop(chat) else { notices[chat] = "Ownership changed. Restart skipped."; return }
                    if chat.desktop {
                        guard let original = owned[chat], let path = paths[chat],
                              path.resolvingSymlinksInPath() == original.bundleURL?.resolvingSymlinksInPath()
                        else { notices[chat] = "The application path changed. Restart skipped."; return }
                        guard original.terminate() else {
                            notices[chat] = "Quit declined. Check the application for a save prompt."
                            return
                        }
                        guard await waitForExit({ original.isTerminated }) else {
                            notices[chat] = "Quit timed out. Check for a save prompt and retry."
                            return
                        }
                        await scan(chat)
                        guard paths[chat] == path, !active(chat) else {
                            notices[chat] = "The application changed or reopened. Restart skipped."
                            return
                        }
                    } else if libre != "online" { return }
                }
                if action == "start" || (restarting && chat.desktop) {
                    if active(chat) { open(chat); return }
                    guard installed(chat) else { notices[chat] = "Check the installation and try again."; return }
                    if !restarting && useOllama { await model.refresh() }
                    if !restarting && useOllama && model.live == nil {
                        guard model.installed else { notices[chat] = "Install Ollama first using the server card."; return }
                        operation = "Starting Ollama…"
                        if model.child == nil { model.run("start") }
                        let until = Date().addingTimeInterval(60)
                        while model.live == nil && model.child != nil && Date() < until {
                            try await Task.sleep(nanoseconds: 1_000_000_000)
                            await model.refresh()
                        }
                        guard model.live != nil else { notices[chat] = "Ollama did not respond. Check the server log."; return }
                        operation = "Starting " + chat.title + "…"
                    }
                    if chat.desktop {
                        if !restarting { await scan(chat) }
                        if active(chat) { open(chat); return }
                        if UserDefaults.standard.bool(forKey: "blocked." + chat.id) {
                            guard await capture(chat.id, "verify") == "ok" else {
                                notices[chat] = "macOS could not verify this installation. Check its publisher and the log."
                                return
                            }
                            UserDefaults.standard.removeObject(forKey: "blocked." + chat.id)
                        }
                        guard let url = paths[chat] else { throw CocoaError(.fileNoSuchFile) }
                        let config = NSWorkspace.OpenConfiguration()
                        config.activates = true
                        let before = NSWorkspace.shared.runningApplications
                        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                        guard app.bundleURL?.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else {
                            notices[chat] = "macOS opened another copy. Manage that instance externally."
                            return
                        }
                        if !before.contains(where: { $0.processIdentifier == app.processIdentifier }) {
                            owned[chat] = app
                        }
                        observe()
                        return
                    }
                }
                if action == "stop" && !canStop(chat) { return }
                if action == "stop" && chat.desktop { quit(chat); return }
                let success = try await execute(chat, action)
                await scan(chat)
                if action == "install" && chat.desktop {
                    UserDefaults.standard.set(!success && paths[chat] != nil, forKey: "blocked." + chat.id)
                }
                if !success { notices[chat] = "Could not \(action) \(chat.title). See the log for details." }
                else if action == "install" && !installed(chat) { notices[chat] = "Installation not detected. Check the log." }
            } catch is CancellationError {
                await scan(chat)
                notices[chat] = InstallControl.canceled
            } catch { notices[chat] = error.localizedDescription }
        }
    }
    var librePortal: URL? { Self.portal(forLibreStatus: libre) }
    static func portal(forLibreStatus status: String) -> URL? {
        status == "online" ? URL(string: "http://127.0.0.1:3080") : nil
    }
    func open(_ chat: Chat) {
        if chat == .libre, let librePortal { NSWorkspace.shared.open(librePortal) }
        else if let app = running[chat] { _ = app.activate(options: []) }
    }
    func quit(_ chat: Chat) {
        guard canStop(chat), let app = owned[chat] else { return }
        guard app.terminate() else { notices[chat] = "Quit was declined. Check the app for a prompt."; return }
        stopping.insert(chat)
        objectWillChange.send()
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            stopping.remove(chat)
            observe()
            if owned[chat] === app && !app.isTerminated { notices[chat] = "Still running. Check for a save prompt." }
        }
    }
    func stopAll() async {
        for chat in Array(owned.keys) { quit(chat) }
        if managesLibre {
            operation = "Stopping LibreChat…"
            let stopped = try? await execute(.libre, "stop")
            await scan(.libre)
            if stopped != true { notices[.libre] = "Stop failed. Check the LibreChat log." }
            operation = ""
        }
    }
}

struct InterfacePicker: View {
    @ObservedObject var clients: Clients
    @ObservedObject var web: Service
    let busy: Bool
    let alternate: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Chat interface").font(.headline)
                Spacer()
                Text("Selection saved on this Mac").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 4), spacing: 9) {
                ForEach(Chat.allCases) { chat in
                    tile(chat).disabled(alternate && chat == .libre).help(alternate && chat == .libre ? "Requires Ollama" : chat.title)
                }
            }
        }
    }
    private func tile(_ chat: Chat) -> some View {
        let selected = clients.choice == chat
        let running = chat == .web ? web.live != nil : clients.active(chat)
        return Button {
            clients.choice = chat
        } label: {
            HStack(spacing: 8) {
                Image(systemName: chat.symbol).font(.system(size: 17, weight: .medium))
                    .foregroundStyle(chat.color).frame(width: 25)
                VStack(alignment: .leading, spacing: 3) {
                    Text(chat.title).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    Text(running ? "● Running" : chat.summary).foregroundStyle(running ? Color.green : Color.secondary)
                        .font(.caption)
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(chat.color) }
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 58)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .background(chat.color.opacity(selected ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? chat.color : Color.primary.opacity(0.09),
                                                               lineWidth: selected ? 1.6 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ClientCard: View {
    @ObservedObject var clients: Clients
    @ObservedObject var model: Service
    let busy: Bool
    @Binding var plan: Plan?
    @ObservedObject var engines: Engines
    @State private var draft = ""
    @State private var editing = false
    private var chat: Chat { clients.choice }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: chat.symbol).foregroundStyle(chat.color).font(.title3)
                Text(chat.title).font(.title3.bold())
                Text(clients.version(chat)).foregroundStyle(.secondary)
                Spacer()
                if chat.desktop || chat == .libre {
                    Text(clients.status(chat)).font(.callout.weight(.medium))
                        .foregroundStyle(clients.active(chat) ? Color.green : Color.secondary)
                }
            }
            if chat == .engine {
                Text("Use the server API with your own tools. Changing the selection leaves other chats running.")
                    .foregroundStyle(.secondary)
            } else if chat == .custom {
                if editing || Chat.localURL(clients.custom) == nil {
                    HStack {
                        TextField("Local chat address", text: $draft).textFieldStyle(.roundedBorder)
                        Button("Save") {
                            guard let url = Chat.localURL(draft) else { return }
                            clients.savePortal(url)
                            editing = false
                        }.disabled(Chat.localURL(draft) == nil)
                        if editing { Button("Cancel") { editing = false } }
                    }
                    Text("Enter a local HTTP or HTTPS address without credentials, query or fragment.").foregroundStyle(.secondary)
                } else {
                    HStack {
                        if let url = clients.customPortal { PortalButton(url: url) }
                        else { Text("Waiting for local portal…").foregroundStyle(.secondary) }
                        Spacer()
                        Button("Edit address") { draft = clients.custom; editing = true }
                    }
                }
            } else {
                if chat.desktop {
                    HStack {
                        Text(engines.alternate ? "Choose an OpenAI-compatible provider and paste this API when online." : "Choose Ollama in the app’s provider settings.").foregroundStyle(.secondary)
                        if (engines.alternate ? engines.online : model.endpointReady) {
                            let address = engines.alternate ? engines.selected.base : model.address
                            Text(address).font(.callout.monospaced()).textSelection(.enabled)
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(address, forType: .string)
                            }.buttonStyle(.link)
                        }
                    }
                } else {
                    Text("Local Docker Compose · Requires a running Docker engine").foregroundStyle(.secondary)
                }
                Divider()
                controls
                if let notice = clients.notices[chat] { Text(notice).foregroundStyle(.orange).textSelection(.enabled) }
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.08)))
    }
    private var controls: some View {
        HStack(spacing: 12) {
            if clients.active(chat) {
                if clients.canStop(chat) {
                    if chat.desktop || clients.libre == "online" {
                        Button("Restart") { clients.perform(chat, "restart", model: model) }
                    }
                    Button("Stop", role: .destructive) { clients.perform(chat, "stop", model: model) }
                }
                if chat == .libre, let url = clients.librePortal { PortalButton(url: url) }
                else if chat.desktop {
                    Button("Open") { clients.open(chat) }.buttonStyle(.borderedProminent)
                }
                if clients.status(chat) == "External" { Text("Managed elsewhere").foregroundStyle(.secondary) }
            } else if clients.installed(chat) {
                Button("Start") { clients.perform(chat, "start", model: model, useOllama: !engines.alternate) }.buttonStyle(.borderedProminent)
            } else {
                Button("Install") {
                    plan = Plan(id: chat.id, title: "Install " + chat.title, budget: chat.budget)
                }.buttonStyle(.borderedProminent)
                Text("Allow ~\(chat.budget) GB").foregroundStyle(.secondary)
            }
            Spacer()
            if let latest = clients.latest[chat], !latest.isEmpty {
                Text("Latest " + latest).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Button("Show log") { NSWorkspace.shared.open(clients.log(chat)) }
                .disabled(!FileManager.default.fileExists(atPath: clients.log(chat).path))
            Button { clients.perform(chat, "check", model: model) } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
            }.help("Check for updates").accessibilityLabel("Check for updates")
        }.disabled(busy)
    }
}
