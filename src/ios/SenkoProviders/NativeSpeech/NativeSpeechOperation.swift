import Foundation

/// Cancels a resource once, including when its handle arrives after completion.
final class NativeSpeechCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var action: (@Sendable () -> Void)?
    init(_ action: @escaping @Sendable () -> Void = {}) { self.action = action }
    func cancel() {
        lock.lock()
        let pending = action
        action = nil
        lock.unlock()
        pending?()
    }
}

/// Callback APIs may complete synchronously, concurrently, or after cancellation.
/// Continuations and cleanup always run outside the state lock.
final class NativeSpeechOperation<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var continuation: CheckedContinuation<Value, Error>?
    private var resources: [NativeSpeechCancellation] = []

    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return result != nil
    }

    func attach(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        let finished = result
        if finished == nil { self.continuation = continuation }
        lock.unlock()
        if let finished { continuation.resume(with: finished) }
    }

    func retain(_ resource: NativeSpeechCancellation) {
        lock.lock()
        let finished = result != nil
        if !finished { resources.append(resource) }
        lock.unlock()
        if finished { resource.cancel() }
    }

    func finish(_ value: Result<Value, Error>) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = value
        let waiter = continuation
        continuation = nil
        let cleanup = resources
        resources.removeAll()
        lock.unlock()
        cleanup.forEach { $0.cancel() }
        waiter?.resume(with: value)
    }
}

final class NativeRecognitionOperation: @unchecked Sendable {
    let completion = NativeSpeechOperation<String>()
    private let lock = NSLock()
    private var partial = ""

    func receive(_ event: NativeSpeechRecognitionEvent) {
        lock.lock()
        switch event {
        case .transcript(let text, let final):
            if !text.isEmpty { partial = text }
            lock.unlock()
            if final { completion.finish(.success(text)) }
        case .failure(let message):
            let saved = partial
            lock.unlock()
            completion.finish(saved.isEmpty ? .failure(VoiceProviderError.parseError(message)) : .success(saved))
        }
    }

    func timeout() {
        lock.lock()
        let saved = partial
        lock.unlock()
        completion.finish(.success(saved))
    }
}
