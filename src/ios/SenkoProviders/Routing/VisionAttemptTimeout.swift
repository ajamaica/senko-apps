import Foundation

/// The winning result resumes the caller immediately, even if cancelled work
/// takes time to unwind. Every completion path cancels the remaining tasks.
enum VisionAttemptTimeout {
    struct Expired: Error {}
    private final class Completion: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<String, Error>?
        private var continuation: CheckedContinuation<String, Error>?
        private var tasks: [Task<Void, Never>] = []

        func install(_ continuation: CheckedContinuation<String, Error>) -> Bool {
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(with: result)
                return false
            }
            self.continuation = continuation
            lock.unlock()
            return true
        }
        func install(_ tasks: [Task<Void, Never>]) {
            lock.lock()
            let finished = result != nil
            if !finished { self.tasks = tasks }
            lock.unlock()
            if finished { tasks.forEach { $0.cancel() } }
        }
        func finish(_ result: Result<String, Error>) {
            lock.lock()
            guard self.result == nil else { lock.unlock(); return }
            self.result = result
            let continuation = self.continuation
            self.continuation = nil
            let tasks = self.tasks
            self.tasks = []
            lock.unlock()
            tasks.forEach { $0.cancel() }
            continuation?.resume(with: result)
        }
    }
    static func run(seconds: TimeInterval, operation: @escaping @MainActor @Sendable () async throws -> String) async throws -> String {
        let completion = Completion()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard completion.install(continuation) else { return }
                let work = Task {
                    do { try Task.checkCancellation(); completion.finish(.success(try await operation())) }
                    catch { completion.finish(.failure(error)) }
                }
                let timer = Task {
                    do { try await Task.sleep(for: .seconds(seconds)); completion.finish(.failure(Expired())) }
                    catch { }
                }
                completion.install([work, timer])
            }
        } onCancel: { completion.finish(.failure(CancellationError())) }
    }
}
