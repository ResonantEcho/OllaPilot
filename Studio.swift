import Foundation
import Combine

/// LM Studio exposes a shared server, not a child process. Never stop its daemon.
/// Forget ownership if the listening socket changes, even on the same port.
@MainActor
final class Studio: ObservableObject {
    static let download: URL = URL(string: "https://lmstudio.ai/download")!
    @Published var installed = false
    @Published var busy = false
    @Published var message = ""
    @Published var owned = false
    @Published var online = false

    private let cli = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio/bin/lms")
    private var owner: String?
    private var refreshing = false
    private var revision = 0

    struct Status: Decodable {
        let running: Bool
        let port: Int?
        var localPort: Bool { running && port == 1234 }
    }

    private func invoke(_ executable: URL, _ args: [String]) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            let process = Process()
            process.executableURL = executable
            process.arguments = args
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.environment = [
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
                "TMPDIR": FileManager.default.temporaryDirectory.path,
                "NO_COLOR": "1"
            ]
            // A daemon inheriting stdout must not hold a read pipe open.
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: output.path, contents: nil,
                                                  attributes: [.posixPermissions: 0o600]) else { return nil }
            defer { try? FileManager.default.removeItem(at: output) }
            do {
                let file = try FileHandle(forUpdating: output)
                defer { try? file.close() }
                process.standardOutput = file
                try process.run()
                for _ in 0..<200 {
                    if !process.isRunning { break }
                    try await Task.sleep(nanoseconds: 100_000_000)
                }
                if process.isRunning { process.terminate(); return nil }
                guard process.terminationStatus == 0 else { return nil }
                try file.seek(toOffset: 0)
                return String(decoding: try file.read(upToCount: 32768) ?? Data(), as: UTF8.self)
            } catch { return nil }
        }.value
    }

    private func status() async -> Status? {
        guard let text = await invoke(cli, ["server", "status", "--json", "--quiet"]) else { return nil }
        return try? JSONDecoder().decode(Status.self, from: Data(text.utf8))
    }

    private func listener() async -> String? {
        await invoke(URL(fileURLWithPath: "/usr/sbin/lsof"),
                     ["-nP", "-iTCP:1234", "-sTCP:LISTEN", "-FpfDdn"])
    }

    // Require a single IPv4 loopback socket. A redacted or absent device
    // identifier is insufficient evidence for issuing the global stop command.
    static func fingerprint(_ listing: String) -> String? {
        let fields = listing.split(separator: "\n")
        let names = fields.filter { $0.first == "n" }
        let devices = fields.filter { $0.first == "d" || $0.first == "D" }
        guard names == ["n127.0.0.1:1234"], devices.count == 1,
              let device = devices.first, device.dropFirst().hasPrefix("0x"),
              let number = UInt64(device.dropFirst(3), radix: 16), number > UInt64(UInt32.max),
              fields.filter({ $0.first == "p" }).count == 1 else { return nil }
        return listing
    }

    private func forget() { owner = nil; owned = false }

    func refresh() async {
        guard !busy, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let generation = revision
        installed = FileManager.default.isExecutableFile(atPath: cli.path)
        // Avoid waking LM Studio merely because OllaPilot is polling.
        guard installed, let listing = await listener() else {
            if generation == revision { online = false; forget() }
            return
        }
        let state = await status()
        guard generation == revision else { return }
        online = state?.localPort == true && listing.split(separator: "\n").contains("n127.0.0.1:1234")
        if !online || owner != Self.fingerprint(listing) { forget() }
    }

    func start() async {
        guard !busy else { return }
        busy = true
        revision += 1
        defer { busy = false }
        installed = FileManager.default.isExecutableFile(atPath: cli.path)
        guard installed else { message = "Install and open LM Studio once to enable its CLI."; return }
        guard let before = await status() else {
            message = "Open LM Studio or start llmster, then retry."
            return
        }
        guard !before.running else {
            message = "LM Studio already has a running server. No changes made."
            return
        }
        forget()
        online = false
        guard await listener() == nil else { message = "Port 1234 is occupied."; return }
        let output = await invoke(cli, ["server", "start", "--bind", "127.0.0.1", "--port", "1234"])
        guard await status()?.localPort == true, let listing = await listener(),
              listing.split(separator: "\n").contains("n127.0.0.1:1234") else {
            message = "Could not verify the local server. Check LM Studio’s Developer tab."
            return
        }
        online = true
        guard output?.localizedCaseInsensitiveContains("server is now running on port 1234") == true,
              let identity = Self.fingerprint(listing) else {
            message = "Use LM Studio to stop this server. Ownership could not be verified."
            return
        }
        owner = identity
        owned = true
        message = "Select and load a model in LM Studio."
    }

    @discardableResult
    func stop() async -> Bool {
        guard !busy, owned, let owner else { return false }
        busy = true
        revision += 1
        defer { busy = false }
        guard await status()?.localPort == true, let listing = await listener(),
              Self.fingerprint(listing) == owner else {
            forget()
            online = false
            message = "The server changed. No stop command was sent."
            return false
        }
        _ = await invoke(cli, ["server", "stop"])
        let after = await status()
        forget()
        online = after?.localPort == true
        message = after?.running == false ? "" : "Check server status in LM Studio."
        return after?.running == false
    }
}
