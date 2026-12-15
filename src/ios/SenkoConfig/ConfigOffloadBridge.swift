import Foundation

/// Entry points for callers outside the main actor: the `senko-config` native
/// tool (which runs on the guest's thread), debug RPC and the Logs UI.
///
/// The work itself runs on the main actor in `ConfigService`. The blocking
/// functions here wait for it from a background thread. They never wait on the
/// main thread: a call made there runs the synchronous operations in place and
/// answers writes and reverts (which may wait up to 120 s for the user) with an
/// `internal_error` envelope instead of deadlocking. Main-actor callers use the
/// `async` variants.
enum ConfigOffloadBridge {

    /// Longest a blocking call waits: the 120 s gate plus room for an image
    /// download and the apply phase.
    private static let maxWait: TimeInterval = 300

    // MARK: - Synchronous (callable from any thread)

    static func isEnabled() -> Bool { SenkoConfigPermissionStore.isEnabled() }

    static func disabledErrorEnvelope() -> NSDictionary { ConfigService.disabledEnvelope() as NSDictionary }

    static func allTopics() -> [String] {
        onMain { ConfigService.topics() }
    }

    static func fieldsForTopic(_ topic: String) -> [NSDictionary] {
        onMain { ConfigService.fieldDescriptions(topic: topic).map { $0 as NSDictionary } }
    }

    static func readField(path: String, filter: String?, page: Int, pageSize: Int) -> NSDictionary {
        onMain { ConfigService.read(path: path, filter: filter, page: page, pageSize: pageSize) as NSDictionary }
    }

    static func auditList(limit: Int, scope: String?) -> NSDictionary {
        onMain { ConfigService.auditList(limit: limit, scope: scope) as NSDictionary }
    }

    static func auditGet(id: String) -> NSDictionary {
        onMain { ConfigService.auditGet(id: id) as NSDictionary }
    }

    // MARK: - Blocking (background threads only)

    /// Agent write. `actorRaw` can only name an agent actor; `user` is recorded as `agent`.
    static func writeFields(items: [NSDictionary], caption: String?, actorRaw: String, sessionId: String?) -> NSDictionary {
        let payload = items.map { ($0 as? [String: Any]) ?? [:] }
        let actor = ConfigAuditActor.agentSide(actorRaw)
        return blocking {
            await ConfigService.write(items: payload, caption: caption, actor: actor, sessionId: sessionId,
                                      skipConfirmation: false)
        }
    }

    /// Agent revert. The recorded actor is always an agent actor; reverts made
    /// from the Logs screen go through `revertFromSettings(id:)`.
    static func auditRevert(id: String, actorRaw: String, sessionId: String?, skipConfirmation: Bool) -> NSDictionary {
        let actor = ConfigAuditActor.agentSide(actorRaw)
        return blocking {
            await ConfigService.auditRevert(id: id, actor: actor, sessionId: sessionId, skipConfirmation: skipConfirmation)
        }
    }

    #if DEBUG
    /// Debug RPC write; may skip the sheet for unattended runs. Agent actors only.
    static func writeFieldsForDebug(items: [NSDictionary], caption: String?, actorRaw: String, sessionId: String?,
                                    skipConfirmation: Bool) -> NSDictionary {
        let payload = items.map { ($0 as? [String: Any]) ?? [:] }
        let actor = ConfigAuditActor.agentSide(actorRaw)
        return blocking {
            await ConfigService.write(items: payload, caption: caption, actor: actor, sessionId: sessionId,
                                      skipConfirmation: skipConfirmation)
        }
    }
    #endif

    // MARK: - Async (app UI)

    /// Revert requested by the user from Settings › Logs › Config Changes,
    /// which has its own confirmation dialog. The only path that records `user-revert`.
    @MainActor
    static func revertFromSettings(id: String) async -> NSDictionary {
        await ConfigService.auditRevert(id: id, actor: .userRevert, sessionId: nil, skipConfirmation: true) as NSDictionary
    }

    // MARK: - Threading

    private static func onMain<T>(_ body: @MainActor () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated { body() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { body() } }
    }

    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var value: [String: Any]?
    }

    private static func blocking(_ operation: @escaping @MainActor () async -> [String: Any]) -> NSDictionary {
        guard !Thread.isMainThread else {
            return ConfigService.failure(
                "internal_error",
                "senko-config writes wait for the user and cannot run on the main thread; use the async API") as NSDictionary
        }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let value = await operation()
            box.lock.withLock { box.value = value }
            done.signal()
        }
        guard NativeTool.wait(done, seconds: maxWait) else {
            return ConfigService.failure("internal_error", "senko-config was cancelled before the change finished") as NSDictionary
        }
        return box.lock.withLock { box.value ?? [:] } as NSDictionary
    }
}
