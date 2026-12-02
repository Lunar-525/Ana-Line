import Foundation

/// One-frame rendezvous between the export's renderer and its writer.
///
/// A buffered hand-off would be easier, but a buffered frame and the frame being
/// written and the frame being simulated is three previews — each holding a full
/// CGImage plus the recovered audio — alive at once. A rendezvous keeps exactly two:
/// the writer cannot start a frame the renderer has not finished, and the renderer
/// cannot start frame N+2 until the writer has taken N+1.
final class TVExportHandoff: @unchecked Sendable {
    private let lock = NSLock()
    private var waitingReceiver: CheckedContinuation<TVRenderer.Preview, Error>?
    private var waitingSender: (frame: TVRenderer.Preview, continuation: CheckedContinuation<Void, Error>)?
    private var failure: Error?
    private var finished = false

    /// Hand `preview` over and return once the writer has taken it. There is only
    /// one producer, so at most one sender is parked at a time.
    func send(_ preview: TVRenderer.Preview) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if let failure { lock.unlock(); continuation.resume(throwing: failure); return }
                if let receiver = waitingReceiver {
                    waitingReceiver = nil
                    lock.unlock()
                    receiver.resume(returning: preview)
                    continuation.resume()
                    return
                }
                if finished {
                    lock.unlock(); continuation.resume(throwing: TVVideoError.invalidFrame); return
                }
                if Task.isCancelled {
                    lock.unlock(); continuation.resume(throwing: CancellationError()); return
                }
                waitingSender = (preview, continuation)
                lock.unlock()
            }
        } onCancel: {
            // A parked sender is the one way the renderer can outlive a cancelled
            // export, so waking it here is what keeps cancellation prompt.
            lock.lock()
            let parked = waitingSender
            waitingSender = nil
            lock.unlock()
            parked?.continuation.resume(throwing: CancellationError())
        }
    }

    func receive() async throws -> TVRenderer.Preview {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TVRenderer.Preview, Error>) in
                lock.lock()
                if let failure { lock.unlock(); continuation.resume(throwing: failure); return }
                if let sender = waitingSender {
                    waitingSender = nil
                    lock.unlock()
                    sender.continuation.resume()
                    continuation.resume(returning: sender.frame)
                    return
                }
                if finished {
                    lock.unlock(); continuation.resume(throwing: TVVideoError.invalidFrame); return
                }
                if Task.isCancelled {
                    lock.unlock(); continuation.resume(throwing: CancellationError()); return
                }
                waitingReceiver = continuation
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let parked = waitingReceiver
            waitingReceiver = nil
            lock.unlock()
            parked?.resume(throwing: CancellationError())
        }
    }

    /// Release both sides with the error the export actually hit, instead of making
    /// one of them wait for task-group cancellation to reach it.
    func fail(_ error: Error) {
        lock.lock()
        if failure == nil { failure = error }
        let receiver = waitingReceiver, sender = waitingSender
        waitingReceiver = nil; waitingSender = nil
        lock.unlock()
        receiver?.resume(throwing: error)
        sender?.continuation.resume(throwing: error)
    }

    /// The renderer produced every frame. A receiver still parked asked for one that
    /// will never exist.
    func finish() {
        lock.lock()
        finished = true
        let receiver = waitingReceiver, sender = waitingSender
        waitingReceiver = nil; waitingSender = nil
        lock.unlock()
        receiver?.resume(throwing: TVVideoError.invalidFrame)
        sender?.continuation.resume(throwing: TVVideoError.invalidFrame)
    }
}
