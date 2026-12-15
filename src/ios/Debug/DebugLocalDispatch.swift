#if DEBUG
import Foundation

/// Synchronous entry point for native commands that invoke RPC inside the app.
@objc public final class DebugLocalDispatch: NSObject, @unchecked Sendable {
    @objc(sharedInstance) public static let shared = DebugLocalDispatch()

    @MainActor private var session: DebugJSONRPC?

    private override init() {
        super.init()
    }

    /// Call from a background thread while the app's main run loop is running.
    @objc public func dispatch(envelopeJSON: String) -> String {
        guard !Thread.isMainThread else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32000,"message":"DebugLocalDispatch invoked on main thread (would deadlock); call from a background queue."}}"#
        }

        let reply = PendingReply()
        Task { @MainActor in
            let activeSession: DebugJSONRPC
            if let existing = self.session {
                activeSession = existing
            } else {
                activeSession = DebugJSONRPC(inspector: DebugViewInspector())
                self.session = activeSession
            }
            reply.deliver(await activeSession.handle(json: envelopeJSON))
        }
        return reply.receive()
    }

    // Each caller waits on its own condition; suspension of one RPC does not
    // prevent another RPC from entering the retained main-actor session.
    private final class PendingReply: @unchecked Sendable {
        private let condition = NSCondition()
        private var value: String?

        func deliver(_ result: String) {
            condition.lock()
            value = result
            condition.signal()
            condition.unlock()
        }

        func receive() -> String {
            condition.lock()
            defer { condition.unlock() }
            while value == nil {
                condition.wait()
            }
            return value!
        }
    }
}
#endif
