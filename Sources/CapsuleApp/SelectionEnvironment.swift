import AppKit
import CapsuleCore

/// OS boundaries used by a selection transaction; the transaction itself stays in ClipboardService.
@MainActor struct SelectionEnvironment {
    var hasPermission: () -> Bool
    var targetPID: () -> pid_t?
    var frontmostPID: () -> pid_t?
    var activate: (pid_t) -> Void
    var sendCopy: () -> Void
    var readClipboard: () throws -> ClipboardSnapshot
    var pause: (UInt64) async throws -> Void

    func wait(_ attempts: Int, while condition: () -> Bool) async throws {
        for _ in 0..<attempts {
            try Task.checkCancellation()
            if !condition() { return }
            try await pause(10_000_000)
        }
    }
}
