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
