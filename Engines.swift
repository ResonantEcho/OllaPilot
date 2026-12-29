import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

enum Engine: String, CaseIterable, Identifiable {
    case ollama, studio, omlx, llama, mlx
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ollama: return "Ollama"
        case .studio: return "LM Studio"
        case .omlx: return "oMLX"
        case .llama: return "llama.cpp"
        case .mlx: return "MLX LM"
        }
    }
    var port: Int {
        switch self {
        case .ollama: return 11434
        case .studio: return 1234
        case .omlx: return 8011
        case .llama: return 8012
        case .mlx: return 8013
        }
    }
    var base: String { "http://127.0.0.1:\(port)/v1" }
    var usesHelper: Bool { self != .ollama && self != .studio }
    var tip: String {
        switch self {
        case .ollama: return "Use the Ollama model library."
        case .studio: return "Open LM Studio once to set up its CLI. Load a model in LM Studio before chatting."
        case .omlx: return "Choose a library folder containing MLX models. Requires macOS 15 or newer."
        case .llama: return "Choose a local GGUF model file."
        case .mlx: return "Choose one local MLX model folder containing config.json and weights."
        }
    }
    var pathKey: String { "localModel." + rawValue }
    var log: URL { root.appendingPathComponent(rawValue + ".log") }
}

@MainActor
final class Engines: ObservableObject {
    @Published private(set) var selected = Engine(rawValue: UserDefaults.standard.string(forKey: "aiEngine") ?? "") ?? .ollama
    @Published private(set) var installed = false
    @Published private(set) var state = "offline"
    @Published private(set) var child: Process?
    @Published private(set) var stopping = false
    @Published private(set) var restarting = false
    @Published private(set) var installing = false
    @Published private(set) var checking = false
    @Published private(set) var message = ""
    @Published private(set) var path = ""
    let studio = Studio()
    private var observer: AnyCancellable?
    private var probing = false

    init() {
        path = UserDefaults.standard.string(forKey: selected.pathKey) ?? ""
        checking = selected != .ollama
        observer = studio.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
    var alternate: Bool { selected != .ollama }
    var busy: Bool { restarting || installing || studio.busy || stopping || checking }
    var owned: Bool { child != nil || studio.owned }
    // A generic OpenAI-compatible response alone cannot identify a third-party process.
    var online: Bool { !restarting && !checking && !stopping && (selected == .studio ? studio.online : child?.isRunning == true && state == "online") }
    var conflict: Bool { selected.usesHelper && !owned && state != "offline" }
    var available: Bool { selected == .studio ? studio.installed : installed }
    var status: String {
        if restarting { return "Restarting…" }
        if checking { return "Checking…" }
        if installing { return "Installing…" }
        if stopping { return "Stopping…" }
        if online { return owned ? "Online" : "External" }
        if state == "auth" { return "Authentication required" }
        if child != nil || studio.owned { return "Starting…" }
        if conflict || state == "occupied" { return "Port in use" }
        return available ? "Stopped" : "Not installed"
    }
    var action: String {
        if conflict { return "Port in use" }
        if !available { return selected == .studio ? "Get LM Studio" : "Install " + selected.title }
        if selected.usesHelper && path.isEmpty { return "Choose model" }
        return "Start " + selected.title
    }
    func select(_ engine: Engine) {
        guard engine != selected, !busy, !owned else { return }
        installed = false
        message = ""
        state = "offline"
        path = UserDefaults.standard.string(forKey: engine.pathKey) ?? ""
        checking = engine != .ollama
        selected = engine
        UserDefaults.standard.set(engine.rawValue, forKey: "aiEngine")
    }
    func refresh() async {
        let engine = selected
        guard alternate, !restarting, !installing, !probing else { return }
        probing = true
        defer { probing = false; if selected == engine { checking = false } }
        if engine == .studio {
            if !studio.busy { await studio.refresh() }
            return
        }
        let present = await capture(engine.id, "status")
        let response = await capture(engine.id, "probe")
        guard selected == engine, !restarting, !installing, !Task.isCancelled else { return }
        installed = present == "installed"
        state = response ?? "offline"
    }
    func choose() {
        guard selected.usesHelper, !busy, !owned else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = selected == .llama
        panel.canChooseDirectories = !panel.canChooseFiles
        if panel.canChooseFiles { panel.allowedContentTypes = [UTType(filenameExtension: "gguf") ?? .data] }
        panel.message = selected.tip
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path
        UserDefaults.standard.set(path, forKey: selected.pathKey)
        message = ""
    }
    private func logged(_ action: String) throws -> Process {
        let task = command(selected.id, action)
        let url = selected.log
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            else { throw CocoaError(.fileWriteUnknown) }
        }
        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        task.standardOutput = file
        task.standardError = file
        return task
    }
    func install() {
        guard selected.usesHelper, !busy, !owned, !online, !installed else { return }
        installing = true
        message = ""
        Task {
            do {
                let ok = try await InstallControl.shared.run(logged("install"))
                message = ok ? "Installation complete." : "Installation failed. See the engine log."
            } catch is CancellationError { message = InstallControl.canceled }
            catch { message = error.localizedDescription }
            installing = false
            await refresh()
        }
    }
    func start() {
        guard alternate, !busy, !owned, !online else { return }
        if selected == .studio {
            if studio.installed { Task { await studio.start() } }
            else { NSWorkspace.shared.open(Studio.download) }
            return
        }
        guard installed else { return }
        if path.isEmpty { choose(); return }
        guard state == "offline" else { message = "Port \(selected.port) is already in use."; return }
        do {
            let task = try logged("start")
            task.arguments = (task.arguments ?? []) + [path]
            task.terminationHandler = { [weak self] finished in
                Task { @MainActor in
                    guard let self, self.child === finished else { return }
                    if !self.stopping { self.message = "Engine exited. Check the model and engine log." }
                    self.child = nil
                    self.stopping = false
                    self.state = "offline"
                }
            }
            try task.run()
            child = task
            message = ""
        } catch { message = error.localizedDescription }
    }
    func restart() {
        guard owned, online, !busy else { return }
        restarting = true
        Task {
            defer { restarting = false }
            if selected == .studio {
                if await studio.stop() { await studio.start() }
                return
            }
            await stop()
            guard await waitForExit({ self.child == nil && !self.probing }) else {
                message = "Shutdown timed out. No second engine was launched."
                return
            }
            state = "offline"
            restarting = false
            start()
        }
    }
    func stop() async {
        if studio.owned { await studio.stop() }
        if let child, child.isRunning, !stopping {
            stopping = true
            child.terminate()
        }
    }
}

struct EnginePicker: View {
    @ObservedObject var engines: Engines
    let locked: Bool
    let busy: Bool
    let launch: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("AI engine", selection: Binding(get: { engines.selected }, set: { engines.select($0) })) {
                ForEach(Engine.allCases) { engine in Text(engine.title).tag(engine) }
            }.pickerStyle(.segmented).disabled(locked || busy)
            if locked { Text("Stop managed services before switching engines.").font(.caption).foregroundStyle(.secondary) }
            if engines.alternate {
                let engine = engines.selected
                HStack {
                    Text(engine.title).font(.headline)
                    Spacer()
                    Text(engines.status).foregroundStyle(.secondary)
                }
                Text(engine.tip).foregroundStyle(.secondary)
                if engines.conflict {
                    Text("Port \(engine.port) is occupied. Stop the other server at its original launcher before starting here.").foregroundStyle(.orange)
                } else if engines.state == "auth" {
                    Text("The server needs a key. Configure authentication in your client and engine settings.").foregroundStyle(.orange)
                }
                if engines.online {
                    HStack {
                        Text(engine.base).font(.body.monospaced()).textSelection(.enabled)
                        Button("Copy API") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(engine.base, forType: .string)
                        }
                    }
                }
                HStack {
                    if engines.owned {
                        if engines.online { Button("Restart") { engines.restart() } }
                        Button("Stop", role: .destructive) { Task { await engines.stop() } }
                    } else if !engines.online {
                        Button(engines.action, action: launch).buttonStyle(.borderedProminent).disabled(engines.conflict)
                    }
                    if engine.usesHelper && !engines.path.isEmpty {
                        Button("Change model") { engines.choose() }.disabled(engines.owned)
                        Text(URL(fileURLWithPath: engines.path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if engine.usesHelper {
                        Button("Show log") { NSWorkspace.shared.open(engine.log) }
                            .disabled(!FileManager.default.fileExists(atPath: engine.log.path))
                    }
                }.disabled(busy)
                let notice = engine == .studio ? engines.studio.message : engines.message
                if !notice.isEmpty { Text(notice).textSelection(.enabled) }
            }
        }.padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
