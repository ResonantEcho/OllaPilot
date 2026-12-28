import SwiftUI

// Model operations must stay on the local endpoint, including during redirects.
private final class LoopbackOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct ModelFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct LocalModel: Decodable, Identifiable {
    let name: String
    let size: Int64
    let remote_model: String?
    let remote_host: String?
    var id: String { name }
    var local: Bool {
        remote_model == nil && remote_host == nil && !name.lowercased().contains("cloud") && size > 0
    }
}

enum ModelAPI {
    private static let session = URLSession(configuration: .ephemeral, delegate: LoopbackOnly(), delegateQueue: nil)
    private struct Inventory: Decodable { let models: [LocalModel] }
    private struct Event: Decodable {
        let status, error, response: String?
        let completed, total, eval_count, eval_duration: Double?
        let done: Bool?
    }
    private static func request(_ path: String, _ body: [String: Any]? = nil) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/" + path)!,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: body == nil ? 5 : 120)
        if let body {
            request.httpMethod = path == "delete" ? "DELETE" : "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }
    private static func checked(_ response: URLResponse, _ data: Data? = nil) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if let data, let message = (try? JSONDecoder().decode(Event.self, from: data))?.error {
                throw ModelFailure(String(message.prefix(200)))
            }
            throw ModelFailure("Ollama rejected the request. Check the server and model tag.")
        }
    }
    static func list(loaded: Bool) async throws -> [LocalModel] {
        let (data, response) = try await session.data(for: request(loaded ? "ps" : "tags"))
        try checked(response, data)
        return try JSONDecoder().decode(Inventory.self, from: data).models
    }
    static func delete(_ name: String) async throws {
        let (data, response) = try await session.data(for: request("delete", ["model": name]))
        try checked(response, data)
    }
    static func generate(_ name: String, test: Bool) async throws -> String {
        var body: [String: Any] = ["model": name, "stream": false]
        if test {
            body["prompt"] = "Reply with a short greeting in English."
            body["options"] = ["num_predict": 192]
        } else { body["keep_alive"] = 0 }
        let (data, response) = try await session.data(for: request("generate", body))
        try checked(response, data)
        let event = try JSONDecoder().decode(Event.self, from: data)
        guard event.done == true else { throw ModelFailure(event.error ?? "Generation stopped early.") }
        if !test { return "Unloaded " + name }
        guard let reply = event.response?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty else {
            throw ModelFailure("No greeting within the test limit. Try a non-reasoning chat model.")
        }
        let speed: String
        if let count = event.eval_count, let duration = event.eval_duration, duration > 0 {
            speed = String(format: " · %.1f tokens/s", count * 1e9 / duration)
        } else { speed = "" }
        return name + speed + "  ·  " + String(reply.prefix(160))
    }
    static func pull(_ name: String, progress: @escaping @MainActor (String, Double?) -> Void) async throws {
        let (bytes, response) = try await session.bytes(for: request("pull", ["model": name, "stream": true]))
        defer { bytes.task.cancel() }
        try checked(response)
        try await withTaskCancellationHandler {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let event = try JSONDecoder().decode(Event.self, from: Data(line.utf8))
                if let error = event.error { throw ModelFailure(String(error.prefix(200))) }
                if event.status == "success" { return }
                var fraction: Double?
                if let completed = event.completed, let total = event.total, total > 0 {
                    fraction = min(1, max(0, completed / total))
                }
                await progress(event.status ?? "Downloading", fraction)
            }
            throw ModelFailure("Download interrupted. Choose Install again to retry.")
        } onCancel: { bytes.task.cancel() }
    }
}

func unloadModel(_ name: String) async throws {
    _ = try await ModelAPI.generate(name, test: false)
}

enum ModelFit {
    static func allowance(_ note: ModelNote) -> Int64 { Int64(note.sizeMB + 1000) * 1_000_000 }
    static func comfortable(_ note: ModelNote, ram: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        UInt64(note.sizeMB) * 1_000_000 <= ram / 2
    }
    static func space(_ folder: URL) -> Int64? {
        // Ollama can create a missing models directory on the first pull.
        let exists = FileManager.default.fileExists(atPath: folder.path)
        guard exists || LibraryLocation.custom == nil else { return nil }
        let target = exists ? folder : folder.deletingLastPathComponent()
        return try? target.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
    }
}

@MainActor
struct ManagerView: View {
    @ObservedObject var model: Service
    let folder: URL
    @State private var installed: [LocalModel] = []
    @State private var loaded: [LocalModel] = []
    @State private var taskFilter = ModelTask.all
    @State private var query = ""
    @State private var selected: LocalModel?
    @State private var available: Int64?
    @State private var message = ""
    @State private var status = ""
    @State private var fraction: Double?
    @State private var operation: Task<Void, Never>?
    @State private var current = false
    private var enabled: Bool { model.live != nil && model.canStop && current && operation == nil }
    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private func reload() async {
        available = ModelFit.space(folder)
        guard model.live != nil else { current = false; installed = []; loaded = []; return }
        do {
            let saved = try await ModelAPI.list(loaded: false)
            let active = try await ModelAPI.list(loaded: true)
            try Task.checkCancellation()
            installed = saved
            loaded = active
            current = true
        } catch {
            if !Task.isCancelled { current = false; message = "Refresh failed. " + error.localizedDescription }
        }
    }
    private func run(_ title: String, action: @escaping @MainActor () async throws -> String) {
        guard enabled else { return }
        status = title
        message = ""
        fraction = nil
        operation = Task {
            do {
                try Task.checkCancellation()
                message = try await action()
            } catch {
                message = Task.isCancelled ? "Canceled. Partial downloads may remain on disk." : error.localizedDescription
            }
            operation = nil
            if !Task.isCancelled { await reload() }
        }
    }
    private func install(_ note: ModelNote) {
        run("Installing " + note.tag) {
            guard let space = ModelFit.space(folder), space >= ModelFit.allowance(note) else {
                throw ModelFailure("Check your storage folder and free space, then refresh.")
            }
            try await ModelAPI.pull(note.tag) { text, value in
                status = note.tag + " · " + text
                fraction = value
            }
            return "Installed " + note.tag + ". Choose Test to check the response of a chat model."
        }
    }
    private func savedRow(_ item: LocalModel) -> some View {
        let active = loaded.contains { $0.name == item.name }
        let embedding = ModelNote.catalog.first { $0.tag == item.name }?.uses.contains(.search) == true
        return HStack {
            VStack(alignment: .leading) {
                Text(item.name).bold()
                Text((active ? "Loaded" : "Installed") + " · " + size(item.size)).foregroundStyle(.secondary)
            }
            Spacer()
            if !embedding && item.local {
                Button("Test") { run("Testing " + item.name) { try await ModelAPI.generate(item.name, test: true) } }
            }
            if active {
                Button("Unload") {
                    run("Unloading " + item.name) {
                        try await unloadModel(item.name)
                        return "Unloaded " + item.name
                    }
                }
            } else {
                Button("Delete…", role: .destructive) { selected = item }
            }
        }.disabled(!enabled)
    }
    private func catalogRow(_ note: ModelNote) -> some View {
        let fits = (available ?? 0) >= ModelFit.allowance(note)
        let saved = installed.contains { $0.name == note.tag }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(note.tag).font(.headline)
                    Text("~" + note.size).foregroundStyle(.secondary)
                    if !saved && !ModelFit.comfortable(note) {
                        Label("High RAM demand", systemImage: "memorychip").foregroundStyle(.orange)
                    } else if !saved && fits && model.canStop {
                        Label("Likely fit", systemImage: "checkmark.circle").foregroundStyle(.teal)
                    }
                }
                Text(note.strength).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("Model details and license", destination: note.source).font(.caption)
            }
            Spacer()
            if saved { Text("Installed").foregroundStyle(.secondary) }
            else {
                Button(fits ? "Install" : "Check space") { install(note) }
                    .buttonStyle(.borderedProminent).disabled(!enabled || !fits)
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("RAM · " + String(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) + " GB", systemImage: "memorychip")
                Spacer()
                Text(available.map { size($0) + " free" } ?? "Storage unavailable")
                Button("Refresh") { Task { await reload() } }.disabled(operation != nil)
            }
            if model.live == nil || !model.canStop {
                Text("Start Ollama from OllaPilot to manage models. External servers are read-only.")
            }
            if operation != nil {
                HStack {
                    ProgressView(status + " · Keep this window open", value: fraction, total: 1.0)
                    Button("Cancel") { operation?.cancel() }
                }
            } else if !message.isEmpty {
                Text(message).textSelection(.enabled)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text("On this Mac").font(.headline)
                    Text("Choose Test on a chat model to generate a short greeting and measure speed. Unload frees memory and keeps the model.").foregroundStyle(.secondary)
                    if current && installed.isEmpty { Text("Install a chat model below to get started.") }
                    ForEach(installed) { item in savedRow(item) }
                    Divider()
                    Text("Find a model").font(.headline)
                    HStack {
                        TextField("Search models", text: $query).textFieldStyle(.roundedBorder)
                        Picker("Use", selection: $taskFilter) {
                            ForEach(ModelTask.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.frame(width: 210)
                    }
                    Text("Estimates reserve 1 GB of extra disk space and half your RAM for macOS, apps and context. Longer chats may need more memory. Download progress is per layer.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    let matches = ModelNote.catalog.filter { $0.matches(taskFilter, query: query) }
                    if matches.isEmpty { Text("No matches. Try another use or clear the search.") }
                    ForEach(matches) { note in
                        catalogRow(note).padding(12).background(.background, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }.padding(16)
        .task(id: model.live) { await reload() }
        .onDisappear { operation?.cancel() }
        .alert("Delete model?", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { item in
            Button("Delete", role: .destructive) {
                run("Deleting " + item.name) {
                    try await ModelAPI.delete(item.name)
                    return "Deleted " + item.name
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("Remove " + item.name + " from Ollama? You will need to download or recreate it to use it again.")
        }
    }
}
