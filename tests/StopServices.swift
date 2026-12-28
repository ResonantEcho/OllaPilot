import Foundation

// Use disposable processes only. No local AI services are contacted.
@main
struct StopServicesTests {
    @MainActor
    static func main() throws {
        func sleeper() throws -> Process {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sleep")
            task.arguments = ["15"]
            try task.run()
            return task
        }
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
    }
}
