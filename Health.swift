import AppKit
import Darwin
import SwiftUI

private struct HealthSample {
    struct Entry: Decodable {
        let name: String
        let size: Int64
    }
    struct Listing: Decodable {
        let models: [Entry]
        var total: String {
            let bytes = models.reduce(0.0) { $0 + Double($1.size) }
            return String(format: "%.1f GB", bytes / 1e9)
        }
    }

    var chip = "Checking Mac…"
    var available: UInt64?
    var free: Int64?
    var loaded: Listing?
    var library: Listing?
    var uptime: [Int32: String] = [:]
    var occupied = Set<Int>()
    var brew = false
    var ready = false

    // Only fixed executables and arguments. Keep local probes off the UI thread.
    private static func read(_ path: String, _ args: [String]) -> Data? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let pipe = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? data : nil
    }

    private static func output(_ path: String, _ args: [String]) -> String? {
        read(path, args).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    private static func listing(_ endpoint: String) -> Listing? {
        guard let data = read("/usr/bin/curl", ["-q", "--noproxy", "*", "--max-time", "2",
            "--max-filesize", "4194304", "-fsS", "http://127.0.0.1:11434/api/" + endpoint]),
            let result = try? JSONDecoder().decode(Listing.self, from: data),
            result.models.allSatisfy({ $0.size >= 0 }) else { return nil }
        return result
    }

    private static func freeAndInactive() -> UInt64? {
        var stats = vm_statistics64_data_t()
        let capacity = MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return (UInt64(stats.free_count) + UInt64(stats.inactive_count)) * UInt64(getpagesize())
    }

    static func collect(_ folder: URL, _ pids: [Int32], _ online: Bool) -> HealthSample {
        var result = HealthSample()
        result.chip = output("/usr/sbin/sysctl", ["-n", "machdep.cpu.brand_string"]) ?? "Unknown chip"
        result.available = freeAndInactive()
        result.brew = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
        let home = FileManager.default.homeDirectoryForCurrentUser
        let isDefault = folder.standardizedFileURL.path == home.appendingPathComponent(".ollama/models").standardizedFileURL.path
        let volume = isDefault && !FileManager.default.fileExists(atPath: folder.path) ? home : folder.resolvingSymlinksInPath()
        result.free = (try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey]))?.volumeAvailableCapacity.map { Int64($0) }
        for pid in pids {
            result.uptime[pid] = output("/bin/ps", ["-o", "etime=", "-p", String(pid)])
        }
        for port in [11434, 8080] {
            if read("/usr/bin/nc", ["-z", "-w", "1", "127.0.0.1", String(port)]) != nil {
                result.occupied.insert(port)
            }
        }
        if online {
            result.loaded = listing("ps")
            result.library = listing("tags")
        }
        result.ready = true
        return result
    }
}

@MainActor
struct HealthView: View {
    @ObservedObject var model: Service
    @ObservedObject var web: Service
    @ObservedObject var clients: Clients
    let folder: URL
    let busy: Bool
    @State private var sample = HealthSample()
    @State private var copied = false
    @State private var sampling = false

    private var ram: String { "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB" }
    private var space: String {
        sample.free.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Unknown"
    }
    private var chatStatus: String {
        let chat = clients.choice
        if chat == .custom { return Chat.localURL(clients.custom) == nil ? "Check URL" : "URL saved" }
        if chat == .engine { return model.status }
        if chat == .web { return web.status }
        return clients.status(chat)
    }
    private var report: String {
        // Allowlist only app-defined labels, counts and OS facts. Never copy server strings or paths.
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return [
            "OllaPilot Full · macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
            "Memory \(ram) · Model volume free \(space)",
            "Homebrew executable \(sample.brew ? "found" : "missing")",
            "Ollama \(model.status) · Open WebUI \(web.status)",
            "Chat \(clients.choice.title) · \(chatStatus)",
            "Listening ports checked \(sample.occupied.sorted())",
            "Installed \(sample.library.map { String($0.models.count) } ?? "unknown") · Loaded \(sample.loaded.map { String($0.models.count) } ?? "unknown")"
        ].joined(separator: "\n")
    }

    private func refresh() async {
        guard !sampling else { return }
        sampling = true
        defer { sampling = false }
        let pids = [model.child, web.child].compactMap { $0?.processIdentifier }
        let location = folder
        let online = model.live != nil
        let next = await Task.detached(priority: .utility) {
            HealthSample.collect(location, pids, online)
        }.value
        if !Task.isCancelled { sample = next }
    }

    private var resources: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Unified memory", value: ram)
                if let available = sample.available {
                    LabeledContent("Free + inactive memory", value: String(format: "%.1f GB", Double(available) / 1_073_741_824))
                }
                LabeledContent("Free on selected model volume", value: space)
                if sample.ready && sample.free == nil {
                    Text("Check that your model drive is connected and accessible.").foregroundStyle(.orange)
                } else if let free = sample.free, free < 5_000_000_000 {
                    Text("Less than 5 GB free. Check space before downloading models.").foregroundStyle(.orange)
                }
                if model.live != nil {
                    Divider()
                    if let library = sample.library {
                        LabeledContent("Library · \(library.models.count) models", value: library.total)
                        Text("Sum of model sizes. Shared files can reduce actual disk use.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let loaded = sample.loaded {
                        LabeledContent("Loaded models · estimated memory", value: loaded.total)
                        if !loaded.models.isEmpty {
                            Text(loaded.models.prefix(8).map { String($0.name.prefix(100)) }.joined(separator: "  ·  "))
                                .lineLimit(3).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    if sample.ready && (sample.loaded == nil || sample.library == nil) {
                        Text("Ollama model details unavailable. Check the server and refresh.").foregroundStyle(.orange)
                    }
                }
            }.padding(8)
        } label: { Label(sample.chip, systemImage: "cpu") }
    }

    private func serviceRow(_ service: Service, port: Int) -> some View {
        let blocked = service.live == nil && service.child == nil && sample.occupied.contains(port)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(service.title).bold()
                Text(service.status).foregroundStyle(.secondary)
                Spacer()
                if let pid = service.child?.processIdentifier, let elapsed = sample.uptime[pid] {
                    Text("Up \(elapsed)").monospacedDigit()
                }
                if service.installed && service.live == nil && service.child == nil && !blocked && !service.stopping && service.installer == nil {
                    Button("Start " + service.title) { service.run("start") }
                        .disabled(busy || !sample.ready)
                }
            }
            if blocked {
                Text("Port \(port) is in use without a recognized response. Check its owner before retrying.").foregroundStyle(.orange)
            } else if service.needsRepair {
                Text("Quit OllaPilot, move the env folder aside and reinstall Open WebUI. Preserve the data folder.")
                Button("Reveal environment") {
                    NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent("env")])
                }
            } else if service.live == nil && !service.installed && service.installer == nil {
                Text("Use the dashboard to review installation requirements.").foregroundStyle(.secondary)
            }
            if !service.message.isEmpty {
                Text(service.message).font(.callout).textSelection(.enabled)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            resources
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    serviceRow(model, port: 11434)
                    if clients.choice == .web || web.child != nil || web.live != nil {
                        Divider()
                        serviceRow(web, port: 8080)
                    }
                    Divider()
                    LabeledContent("Chat · " + clients.choice.title, value: chatStatus)
                    if sample.ready && !sample.brew {
                        Text("Homebrew is missing. Install it from setup when a package needs it.").foregroundStyle(.secondary)
                    }
                }.padding(8)
            } label: { Label("Connection checks", systemImage: "stethoscope") }
            HStack {
                Button("Refresh") { Task { await refresh() } }.disabled(sampling)
                Button(copied ? "Copied" : "Copy diagnostic report") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(report, forType: .string)
                }.disabled(!sample.ready)
                Spacer()
                if sampling { ProgressView().controlSize(.small) }
            }
            Text("Report excludes paths, model names, chat content, URLs and logs. Nothing is sent automatically.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: folder) {
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
                copied = false
            }
        }
    }
}
