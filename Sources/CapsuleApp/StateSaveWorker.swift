import Foundation
import CapsuleCore

/// Owns all encoding and file writes. A final flush joins the same queue, so an
/// older autosave can never finish after a clear or the termination snapshot.
final class StateSaveWorker {
    private let queue = DispatchQueue(label: "FormatCapsule.state-save", qos: .utility)
    private let save: (PersistedState) throws -> Void

    init(save: @escaping (PersistedState) throws -> Void) { self.save = save }

    func enqueue(_ state: PersistedState, completion: @escaping @MainActor (Result<Void, Error>) -> Void) {
        queue.async { [save] in
            let result = autoreleasepool { Result { try save(state) } }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func flush(_ state: PersistedState) -> Result<Void, Error> {
        let outcome = FlushOutcome()
        // DispatchQueue.sync may run a block on the caller's thread. Enqueue and
        // wait instead so even the final encode/write stays on the worker.
        let work = DispatchWorkItem { [save] in
            outcome.result = autoreleasepool { Result { try save(state) } }
        }
        queue.async(execute: work)
        work.wait()
        return outcome.result!
    }

    private final class FlushOutcome { var result: Result<Void, Error>? }
}
