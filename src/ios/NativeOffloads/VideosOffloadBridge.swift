import Foundation

extension Notification.Name { static let senkoVideosChanged = Notification.Name("SenkoVideosChanged") }

/// Guest-thread entry. Permission decisions are bounded; edits execute off the main actor.
@objc public final class VideosOffloadBridge: NSObject {
    @MainActor private static var permissionQueue: Task<Void, Never>?
    @objc public static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        let invocation = DocsOffloadBridge.Invocation(timeout: 35)
        let runtime = RustNativeInvocation.current
        let sessionId = runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for: fsContext)
        Task.detached { @MainActor in
            let action = args.first ?? "help"
            if !["help", "--help", "-h"].contains(action) {
                let previous = permissionQueue
                let check = Task { @MainActor in
                    await previous?.value
                    guard !invocation.isAbandoned, runtime?.isCancelled != true else { return PermissionResult.denied("Videos permission request timed out.") }
                    return await OffloadPermissionManager.shared.checkPermission(for: "senko-videos", sessionId: sessionId, fullCommand: (["senko-videos"] + args).joined(separator: " "))
                }
                permissionQueue = Task { _ = await check.value }
                if case .denied(let message) = await check.value {
                    invocation.finish(["exit": Int(NativeTool.Exit.authDenied), "json": NativeTool.failure("senko-videos", action, .authorizationDenied, message)])
                    return
                }
            }
            guard runtime?.isCancelled != true, invocation.proceed() else {
                invocation.finish(["exit": 130, "json": NativeTool.failure("senko-videos", action, .internalError, "Invocation cancelled")]); return
            }
            do {
                let reply = try await dispatch(args, session: sessionId)
                let data = try JSONSerialization.jsonObject(with: reply.data)
                invocation.finish(["exit": 0, "json": NativeTool.envelope("senko-videos", action, data)])
                // A write the open editor's host made shows there already, inside Senko's message.
                if !reply.routed, ["create", "run", "export", "cancel"].contains(action) { NotificationCenter.default.post(name: .senkoVideosChanged, object: nil) }
            } catch let busy as Busy {
                invocation.finish(["exit": 1, "json": NativeTool.failure("senko-videos", action, .notAvailable, busy.message)])
            } catch {
                invocation.finish(["exit": 1, "json": NativeTool.failure("senko-videos", action, .internalError, error.localizedDescription)])
            }
        }
        return invocation.wait() ?? ["exit": Int(NativeTool.Exit.authDenied), "json": NativeTool.failure("senko-videos", args.first ?? "unknown", .authorizationDenied, "Videos permission request timed out; no edit was started.")]
    }
}

extension VideosOffloadBridge {
    /// A write refused because Senko is editing the project in the open editor for another chat's message.
    struct Busy: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let busyMessage = "This video project is busy: Senko is editing it in Videos. Try again in a moment." // l10n-ok: said to the model

    /// One permitted senko-videos call. A `run` on a project whose Ask Senko host is mid-message for the chat `session`
    /// ran it goes through that host (VideosEditorHost.agentRun), so it lands in the message's one Undo step under its
    /// lock (`routed`). Any other `run` on a project a host holds is refused busy, as the editor's lock refuses the user.
    /// Everything else (reads among them) goes to the engine as before.
    @MainActor
    static func dispatch(_ args: [String], session: String?) async throws -> (data: Data, routed: Bool) {
        if args.first == "run", args.count == 3, let id = UUID(uuidString: args[1]) {
            if let host = VideosEditorHost.messageHost(for: id, session: session) {
                return (try await host.agentRun(args), true)
            }
            if VideosEditorHost.isHeld(id) { throw Busy(message: busyMessage) }
        }
        let bytes = try await Task.detached { try VideoSession.agent(args.isEmpty ? ["help"] : args, library: VideosWorker.directory()) }.value
        return (bytes, false)
    }
}
