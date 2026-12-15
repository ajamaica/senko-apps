import Foundation
import os

/// A job's progress report (SE_JOB_WAIT): "counting", "receiving", "resolving", "sending" (git), "syncing", "running".
struct CodeJobProgress: Codable, Equatable, Sendable {
    let phase: String
    let done: UInt64
    /// 0: not known.
    let total: UInt64
}

/// One engine job (fetch, pull, push), followed by SE_JOB_WAIT on a task of its own (reconcile §4.a.11): never the
/// main actor, never the coordinator, never under a session's lock. It yields the job's output, each new progress report
/// and its end, then finishes. `.lost` means the engine no longer knows the job (forgotten, or its project closed): the
/// outcome is unknown, so the caller reads the status again rather than calling it a success or a failure. Ending the
/// iteration early (the Git tab went away, the project closed) cancels the job. One iteration per stream.
/// Android twin: code/core/CodeJobStream.kt.
final class CodeJobStream: AsyncSequence, Sendable {
    typealias Element = Event
    typealias AsyncIterator = AsyncStream<Event>.Iterator

    enum Event: Sendable {
        case output(Data)
        case progress(CodeJobProgress)
        /// The end: `status` 0 and the action's answer, or the failure's status and `{"failure":code,...}`.
        case done(status: UInt32, result: Data?)
        case lost
    }

    let job: UInt64
    private let stream: AsyncStream<Event>

    /// `timeoutMs`: how long one SE_JOB_WAIT may wait (git jobs: at most 1000; shorter keeps a stop quick).
    init(job: UInt64, timeoutMs: Int = 250) {
        self.job = job
        let (stream, continuation) = AsyncStream<Event>.makeStream()
        self.stream = stream
        let poller = Task.detached(priority: .userInitiated) {
            await Self.follow(job: job, timeoutMs: timeoutMs, continuation: continuation)
        }
        continuation.onTermination = { reason in
            poller.cancel()
            // Never on the cancelling thread (it can be the main one): SE_JOB_CANCEL goes from a task of its own.
            if case .cancelled = reason { Task.detached(priority: .userInitiated) { Self.sendCancel(job) } }
        }
    }

    func makeAsyncIterator() -> AsyncStream<Event>.Iterator { stream.makeAsyncIterator() }

    /// Asks the job to stop (SE_JOB_CANCEL), off the caller's thread; it still ends with its own last update, usually
    /// `cancelled`. Again, or after the end, is fine.
    func cancel() {
        let job = job
        Task.detached(priority: .userInitiated) { Self.sendCancel(job) }
    }

    private static func sendCancel(_ job: UInt64) {
        _ = try? CodeNative.call(.jobCancel, json: CodeNative.encode(["job": job]))
    }

    private static func follow(job: UInt64, timeoutMs: Int, continuation: AsyncStream<Event>.Continuation) async {
        struct Wait: Encodable { let job: UInt64; let afterSeq: UInt64; let timeoutMs: Int }
        var seq: UInt64 = 0
        var lastProgress: CodeJobProgress?
        defer { continuation.finish() }
        while !Task.isCancelled {
            let bytes: Data
            do {
                bytes = try CodeNative.call(.jobWait, json: CodeNative.encode(Wait(job: job, afterSeq: seq, timeoutMs: timeoutMs))).bytes
            } catch let error as CodeNative.BridgeError where error.status == CodeNative.Status.limit {
                // No room for the answer right now: the update waits in the job.
                try? await Task.sleep(for: .milliseconds(100))
                continue
            } catch {
                // noJob (forgotten, or its project closed) or an answer that can't be read: nobody can tell how it ended.
                continuation.yield(.lost)
                return
            }
            guard let update = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
                continuation.yield(.lost)
                return
            }
            if let out = update["out"] as? String, !out.isEmpty, let data = Data(base64Encoded: out) {
                continuation.yield(.output(data))
            }
            if let next = (update["seq"] as? NSNumber)?.uint64Value { seq = next }
            if let report = update["progress"] as? [String: Any], let phase = report["phase"] as? String {
                let progress = CodeJobProgress(phase: phase, done: (report["done"] as? NSNumber)?.uint64Value ?? 0,
                                               total: (report["total"] as? NSNumber)?.uint64Value ?? 0)
                if progress != lastProgress {
                    lastProgress = progress
                    continuation.yield(.progress(progress))
                }
            }
            if update["state"] as? String == "done" {
                let status = (update["status"] as? NSNumber)?.uint32Value ?? CodeNative.Status.panic
                let result = update["result"].flatMap { value -> Data? in
                    value is NSNull ? nil : try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
                }
                continuation.yield(.done(status: status, result: result))
                return
            }
        }
    }
}
