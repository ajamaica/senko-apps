import Foundation

/// Only one library preview may submit engine work at a time. Waiting rows can
/// leave immediately on cancellation without ever entering an editor's queue.
@MainActor
final class SuitePreviewGate {
    private var occupied = false
    private var waiters: [(UUID, CheckedContinuation<Void, Error>)] = []

    func run<Value>(_ work: () async throws -> Value) async throws -> Value {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await work()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if !occupied { occupied = true; return }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append((id, continuation))
            }
        } onCancel: {
            Task { @MainActor in
                guard let index = self.waiters.firstIndex(where: { $0.0 == id }) else { return }
                self.waiters.remove(at: index).1.resume(throwing: CancellationError())
            }
        }
        // Cancellation can race with release handing this row the permit.
        if Task.isCancelled { release(); throw CancellationError() }
    }

    private func release() {
        if waiters.isEmpty { occupied = false }
        else { waiters.removeFirst().1.resume() }
    }
}

@MainActor
enum SuitePreviewWork {
    /// Even a cancelled open returns an owned native session. Release it before
    /// giving the next preview permission; never leave cleanup in an unawaited task.
    static func withSession<Session, Value>(
        open: () async throws -> Session,
        close: (Session) async throws -> Void,
        render: (Session) async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        let session = try await open()
        let value: Value
        do {
            try Task.checkCancellation()
            value = try await render(session)
            try Task.checkCancellation()
        } catch {
            try? await close(session)
            throw error
        }
        try await close(session)
        return value
    }
}
