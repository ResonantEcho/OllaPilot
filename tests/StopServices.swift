import Foundation

// Use disposable processes only. No local AI services are contacted.
@main
struct StopServicesTests {
    @MainActor
    static func main() async throws {
        func sleeper() throws -> Process {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sleep")
            task.arguments = ["15"]
            try task.run()
            return task
        }
        precondition(Engine.allCases.count == 5)
        precondition(Set(Engine.allCases.map { $0.port }).count == 5)
        precondition(Engine.allCases.filter { $0.usesHelper }.count == 3)
        precondition(Engine.allCases.allSatisfy { $0.base.hasPrefix("http://127.0.0.1:") && $0.port != 8080 })
        precondition(Studio.fingerprint("p123\nf8\nd0x123456789abcdef0\nn127.0.0.1:1234\n") != nil)
        precondition(Studio.fingerprint("p123\nf8\nd0x0\nn*:1234\n") == nil)
        precondition(AITerm.all.count == 25)
        precondition(Set(AITerm.all.map { $0.id }).count == AITerm.all.count)
        precondition(AITerm.search("  rag  ").contains { $0.name.contains("(RAG)") })
        precondition(AITerm.search("TOKENS").contains { $0.name == "Tokens" })
        let notes = ModelNote.catalog
#if FULL
        let stage = InstallStage("2|4|Preparing Python 3.12\n")
        precondition(stage?.index == 2 && stage?.total == 4 && stage?.title == "Preparing Python 3.12")
        for invalid in ["", "2|1|Too far", "0|2|Zero", "1|99|Huge", "1|2|", "1|2|A|B", "1|2|A\nB"] {
            precondition(InstallStage(invalid) == nil)
        }
        let first = notes[0]
        let threshold = UInt64(first.sizeMB) * 2_000_000
        precondition(ModelFit.comfortable(first, ram: threshold))
        precondition(!ModelFit.comfortable(first, ram: threshold - 1))
        precondition(ModelFit.allowance(first) == Int64(first.sizeMB + 1000) * 1_000_000)
        precondition(!LibraryLocation.valid(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        let remote = try JSONDecoder().decode(LocalModel.self, from: Data(#"{"name":"sample","size":100,"remote_host":"example.org"}"#.utf8))
        precondition(!remote.local)
        print("Full memory, storage and remote model checks passed.")
#endif
        precondition(notes.count == 16 && Set(notes.map { $0.id }).count == notes.count)
        precondition(notes.allSatisfy { $0.source.host == "ollama.com" && !$0.caution.isEmpty && !$0.example.isEmpty })
        precondition(ModelTask.allCases.allSatisfy { task in notes.contains { $0.matches(task, query: "") } })
        precondition(notes.filter { $0.matches(.small, query: "") }.allSatisfy { $0.sizeMB < 5000 })
        precondition(notes.filter { $0.matches(.coding, query: "QWEN3-CODER") }.count == 1)
        precondition(notes.filter { $0.matches(.search, query: "") }.first?.size == "274 MB")
        print("Guide catalog, glossary, search and filter checks passed.")
        for code in [200, 204, 302, 401, 403, 405] { precondition(Chat.portalResponded(code)) }
        for code in [0, 404, 500, 503] { precondition(!Chat.portalResponded(code)) }
        precondition(Chat.allCases.count == 8)
        precondition(Set(Chat.allCases.map { $0.id }).count == 8)
        precondition(Chat.allCases.filter { $0.desktop }.count == 4)
        for url in ["http://localhost:8080", "http://127.0.0.1:3000/chat", "https://[::1]:4000/"] {
            precondition(Chat.localURL(url) != nil)
        }
        for url in ["file:///tmp/a", "https://localhost.example.org", "http://user@localhost", "http://localhost:99999",
                    "https://example.org", "http://localhost/?token=abc", "javascript:alert(1)"] {
            precondition(Chat.localURL(url) == nil)
        }
        for isModel in [true, false] {
            let service = Service(isModel)
            service.installed = true
            precondition(!service.endpointReady)
            service.live = "1.0"
            precondition(service.endpointReady)
            service.stopping = true
            precondition(!service.endpointReady)
        }
        for state in ["absent", "installed", "starting", "partial", "external", "unavailable", "online"] {
            precondition((Clients.portal(forLibreStatus: state) != nil) == (state == "online"))
        }
        let unmanaged = Service(false)
        unmanaged.live = "external"
        unmanaged.restart(engine: .ollama)
        precondition(!unmanaged.canRestart && !unmanaged.restarting && unmanaged.child == nil)
        let timeout = await waitForExit(attempts: 0) { false }
        precondition(!timeout)
        let managed = Service(true)
        let original = try sleeper()
        managed.child = original
        precondition(!managed.canRestart)
        managed.live = "1.0"
        precondition(managed.canRestart)
        managed.stop()
        precondition(!managed.canRestart)
        let exited = await waitForExit(attempts: 25) { !original.isRunning }
        precondition(exited)
        let external = try sleeper()
        defer { if external.isRunning { external.terminate() } }
        for mask in 0...3 {
            let engine = Service(true)
            let ui = Service(false)
            if mask & 1 != 0 { engine.child = try sleeper() }
            if mask & 2 != 0 { ui.child = try sleeper() }
            ui.live = "external or managed"
            precondition((engine.canStop || ui.canStop) == (mask != 0))
            Service.stopAll(model: engine, web: ui)
            precondition(!engine.canStop && !ui.canStop)
            Service.stopAll(model: engine, web: ui)
            for task in [engine.child, ui.child].compactMap({ $0 }) {
                task.waitUntilExit()
                precondition(task.terminationReason == .uncaughtSignal)
            }
            precondition(external.isRunning)
        }
        print("Stop services passed all four managed process combinations.")
        let control = InstallControl()
        for code in [130, 0] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", """
                control=$OLLAPILOT_CONTROL
                for ((n=0; n<100; n++)); do
                    if [ -e "$control/cancel" ]; then exit \(code); fi
                    sleep 0.05
                done
                exit 1
                """]
            let result = Task { try await control.run(process) }
            for _ in 0..<100 {
                if control.directory != nil { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            guard let path = control.directory else { fatalError("Helper did not start") }
            control.cancel()
            control.cancel()
            precondition(control.requested)
            do {
                let completed = try await result.value
                precondition(code == 0 && completed && !control.notice.isEmpty)
            } catch is CancellationError {
                precondition(code == 130)
            }
            precondition(!control.requested && control.directory == nil)
            precondition(!FileManager.default.fileExists(atPath: path.path))
        }
        print("Cancellation, repeated requests, late completion and cleanup passed.")
    }
}
