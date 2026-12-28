import SwiftUI

/// A separate, private mailbox per helper. Only the helper knows which child
/// can be interrupted. Keep the app busy until it acknowledges and exits.
@MainActor
final class InstallControl: ObservableObject {
    static let shared = InstallControl()
    static let canceled = "Installation canceled. Completed steps were kept. Choose Install to retry."
    @Published private(set) var directory: URL?
    @Published private(set) var requested = false
    @Published private(set) var error = ""
    @Published var notice = ""

    func cancel() {
        guard let directory, !requested else { return }
        do {
            try Data().write(to: directory.appendingPathComponent("cancel"), options: .atomic)
            requested = true
            error = ""
        } catch {
            self.error = "Could not request cancellation. Try again."
        }
    }

    func run(_ process: Process, combined: Bool = false) async throws -> Bool {
        guard directory == nil else { throw CocoaError(.fileWriteFileExists) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OllaPilot-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer {
            try? FileManager.default.removeItem(at: folder)
            directory = nil
            requested = false
            error = ""
#if FULL
            if process.environment?["OLLAPILOT_PROGRESS"] != nil { InstallStage.clear() }
#endif
        }
        var env = process.environment ?? ProcessInfo.processInfo.environment
        env["OLLAPILOT_CONTROL"] = folder.path
        process.environment = env
        notice = ""
        directory = folder
        let code = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int32, Error>) in
            process.terminationHandler = { p in done.resume(returning: p.terminationStatus) }
            do { try process.run() } catch { done.resume(throwing: error) }
        }
        if requested && (code == 130 || (combined && code == 0)) {
            throw CancellationError()
        }
        if requested && code == 0 {
            notice = "The final step completed before cancellation. The installation was kept."
        }
        return code == 0
    }
}

struct CancelInstallation: View {
    @ObservedObject private var control = InstallControl.shared
    var body: some View {
        if let folder = control.directory {
            HStack {
                TimelineView(.periodic(from: .now, by: 0.4)) { _ in
                    let protected = FileManager.default.fileExists(atPath: folder.appendingPathComponent("protected").path)
                    Text(control.error.isEmpty ? hint(protected) : control.error)
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(control.requested ? "Canceling…" : "Cancel Installation", role: .destructive) {
                    control.cancel()
                }.disabled(control.requested)
            }
        } else if !control.notice.isEmpty {
            HStack {
                Text(control.notice).font(.callout)
                Spacer()
                Button("Dismiss") { control.notice = "" }.buttonStyle(.link)
            }
        }
    }
    private func hint(_ protected: Bool) -> String {
        if protected {
            return control.requested ? "Finishing the protected step. Completed installs will be kept."
                : "Cancellation waits for this step to finish. This package may still install."
        }
        return control.requested ? "Waiting for the installer to stop safely…" : "Completed steps will be kept."
    }
}
