import Foundation

/// `senko-wait` for the guest shell. Called from WaitTool on the guest thread.
@objc public final class WaitOffloadBridge: NSObject {
    private static let tool = "senko-wait"
    private static let instruction = "End your turn now. This chat resumes automatically; do not wait or poll in this turn. "
        + "On iOS this resumes when Senko is open, when iOS allows a background check, or when the user taps the reminder."

    /// Blocks the calling thread on a semaphore while the work hops to the MainActor. That is safe only
    /// because the handler runs on the guest thread, never the main thread (same as SessionsOffloadBridge).
    @objc public static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        let request: WaitCommand.Request
        switch WaitCommand.parse(args) {
        case .failure(let e): return result(Int(NativeTool.Exit.invalidArgs), NativeTool.failure(tool, "unknown", .invalidArgs, e.message))
        case .success(let r): request = r
        }
        let runtime = RustNativeInvocation.current
        guard let sessionId = (runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for: fsContext)) else {
            return result(Int(NativeTool.Exit.invalidArgs), NativeTool.failure(tool, action(request), .invalidArgs,
                                                                  "senko-wait: run this from a chat (no chat session found)"))
        }
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: NSDictionary = [:]
        Task.detached { @MainActor in
            if runtime?.isCancelled == true {
                out = result(130, NativeTool.failure(tool, action(request), .internalError, "Invocation cancelled"))
            } else {
                out = handle(request, sessionId: sessionId)
            }
            sem.signal()
        }
        sem.wait()
        return out
    }

    @MainActor private static func handle(_ request: WaitCommand.Request, sessionId: String) -> NSDictionary {
        let scheduler = WaitScheduler.shared
        switch request {
        case .wait, .watch:
            if case .watch(_, _, let until, _) = request {
                let names = Set(OffloadPermissionManager.allCommands.map(\.name))
                if let denied = WaitPlanner.deniedTool(until, isAllowed: { OffloadPermissionManager.shared.permissionLevel(for: $0) == .bypass }, toolNames: names) {
                    return result(Int(NativeTool.Exit.invalidArgs), NativeTool.failure(tool, action(request), .invalidArgs,
                        "senko-wait: the check can't use \(denied) because its permission is not \"Allow\". Use a plain command or allow \(denied) in Settings."))
                }
            }
            switch scheduler.create(request, sessionId: sessionId) {
            case .failure(let e):
                return result(Int(NativeTool.Exit.invalidArgs), NativeTool.failure(tool, action(request), .invalidArgs, e.message))
            case .success(let wait):
                var data = json(wait)
                data["delivery"] = "notification"
                data["instruction"] = instruction
                return result(Int(NativeTool.Exit.success), NativeTool.envelope(tool, action(request), data))
            }
        case .list:
            let waits = scheduler.waits.filter { $0.sessionId == sessionId }
            return result(Int(NativeTool.Exit.success), NativeTool.envelope(tool, "list", ["waits": waits.map(json), "count": waits.count]))
        case .cancel(let id):
            let gone = scheduler.cancel(sessionId: sessionId, id: id)
            if let id, gone.isEmpty {
                return result(Int(NativeTool.Exit.error), NativeTool.failure(tool, "cancel", .noData, "senko-wait: no wait \(id) in this chat"))
            }
            return result(Int(NativeTool.Exit.success), NativeTool.envelope(tool, "cancel", ["cancelled": gone]))
        }
    }

    private static func action(_ r: WaitCommand.Request) -> String {
        switch r { case .wait: "in"; case .watch: "watch"; case .list: "list"; case .cancel: "cancel" }
    }

    private static func iso(_ s: Int) -> String {
        let f = ISO8601DateFormatter()
        f.timeZone = .current
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(s)))
    }

    private static func json(_ w: Wait) -> [String: Any] {
        var d: [String: Any] = ["id": w.id, "kind": w.kind.rawValue, "note": w.note, "next_at": iso(w.nextAt)]
        if let deadline = w.deadline { d["deadline"] = iso(deadline) }
        if let until = w.until { d["until"] = until }
        return d
    }

    private static func result(_ exit: Int, _ json: [AnyHashable: Any]) -> NSDictionary { ["exit": exit, "json": json] }
}
