import Foundation

/// The shell entry captures its invocation before scheduling any main-actor work.
enum BrowserUseOffloadBridge {
    private static let unmounted = "__unmounted__"
    @MainActor private static var fallbackPools: [String: BrowserTabPool] = [:]

    static func execute(withJson json: String, withBase64: Bool,
                        completion: @escaping @Sendable (BrowserBridgeResult) -> Void) {
        let began = ProcessInfo.processInfo.systemUptime
        guard let input = BrowserActionInput.parse(from: json) else {
            completion(.init(text: "Error: Invalid browser_use input. Required: 'action' parameter.", success: false))
            trace("invalid input", "?", began: began)
            return
        }
        let action = "\(input.action.rawValue) tab=\(input.tabId.map(String.init) ?? "nil")"
        trace("received", action, began: began)
        let invocation = RustNativeInvocation.current
        let sessionID: String
        if let invocation { sessionID = invocation.sessionID ?? unmounted }
        else { sessionID = ExecutionCoordinator.mountedSessionIdSnapshot ?? unmounted }
        let work = Task { @MainActor in
            defer { trace("completed", "\(action) session=\(sessionID.prefix(8))", began: began) }
            if invocation?.isCancelled == true {
                completion(.init(text: "Browser invocation cancelled", success: false))
                return
            }
            guard let pool = await pool(for: sessionID) else {
                log.warning("browser command for deleted session \(sessionID.prefix(8))")
                completion(.init(text: "Error: session \(sessionID) no longer exists — cannot run browser_use.", success: false))
                return
            }
            trace("resolved pool", action, began: began)
            // A chat on a borrowed (Home) pool records the tabs this shell action takes there, as the browser_use tool
            // does, so they are given back with the pool instead of reading "Senko is browsing" for the grace period.
            let owner = sessionID == unmounted ? nil : ViewModelCache.shared.get(for: sessionID)
            // A shell command still running while the person has the browser must not act on their page.
            guard owner?.checkoutHold != true, owner?.browserTakeoverActive != true else {
                let text = owner?.checkoutHold == true ? CheckoutHold.notRun : BrowserTabPool.takenOver.text
                completion(.init(text: text, success: false))
                return
            }
            let taps = owner?.checkoutTaps
            let borrower = owner?.borrowedBrowserPool === pool ? owner : nil
            let heldBefore = borrower?.borrowedTabsInUse()
            do {
                let result: BrowserActionResult
                do { result = try await pool.execute(action: input, singleTab: true) } catch {
                    borrower?.noteBorrowedTabs(before: heldBefore)
                    throw error
                }
                borrower?.noteBorrowedTabs(before: heldBefore)
                trace("ran action", "\(action) success=\(result.success)", began: began)
                guard owner?.checkoutTaps == taps else {
                    completion(.init(text: CheckoutHold.leftOut, success: result.success))
                    return
                }
                guard invocation?.isCancelled != true else {
                    completion(.init(text: "Browser invocation cancelled", success: false))
                    return
                }
                let folder: URL?
                if let invocation {
                    folder = invocation.hostPath("/var/senko/browser", writing: true).map { URL(fileURLWithPath: $0) }
                } else {
                    folder = sessionID == unmounted ? nil : AIChatViewModel.senkoBrowserPersistentDir(for: sessionID)
                }
                completion(BrowserBridgeOutput.make(result, folder: folder, allowHostPath: invocation == nil, withBase64: withBase64))
            } catch {
                log.info("failed \(action): \(error.localizedDescription.prefix(120))")
                guard owner?.checkoutTaps == taps else {
                    completion(.init(text: CheckoutHold.leftOut, success: false))
                    return
                }
                completion(.init(text: "Error: \(error.localizedDescription)", success: false))
            }
        }
        // A stopped run (or the shell command's timeout) cancels the work, so a confirmation card it is waiting on goes
        // away and a late Allow can't act for a run that no longer exists.
        if let invocation {
            let watcher = watchCancellation(of: work) { invocation.isCancelled }
            Task { await work.value; watcher.cancel() }
        }
    }

    /// Cancels `work` once `isCancelled` turns true. Polled, because the invocation has no cancel callback. Cancel
    /// the returned task when `work` is done.
    @discardableResult
    static func watchCancellation(of work: Task<Void, Never>, every nanoseconds: UInt64 = 250_000_000,
                                  isCancelled: @escaping @Sendable () -> Bool) -> Task<Void, Never> {
        Task.detached {
            while !Task.isCancelled {
                if isCancelled() { work.cancel(); return }
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
        }
    }

    static func releasePool(forSession sessionID: String) {
        Task { @MainActor in fallbackPools.removeValue(forKey: sessionID) }
    }

    @MainActor private static func pool(for sessionID: String) async -> BrowserTabPool? {
        if sessionID != unmounted, let live = ViewModelCache.shared.get(for: sessionID) {
            fallbackPools.removeValue(forKey: sessionID)
            return live.browserTabPool
        }
        if let existing = fallbackPools[sessionID] { return existing }
        if sessionID != unmounted {
            guard await ChatStore.shared.getSession(sessionID) != nil else { return nil }
            // Storage suspends: another command or an opened chat may have supplied the pool.
            if let live = ViewModelCache.shared.get(for: sessionID) {
                fallbackPools.removeValue(forKey: sessionID)
                return live.browserTabPool
            }
            if let existing = fallbackPools[sessionID] { return existing }
        }
        log.info("fallback browser pool for session \(sessionID.prefix(8)) (no open chat)")
        let created = BrowserTabPool()
        created.sessionId = sessionID
        fallbackPools[sessionID] = created
        return created
    }

    private static let log = AppLogger(category: "BrowserBridge")

    /// Elapsed time at each step, kept in release builds: it is how a hung
    /// shell browser command is traced.
    private static func trace(_ phase: String, _ detail: String, began: TimeInterval) {
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - began) * 1000)
        log.info("[BridgeTiming] \(phase) elapsed=\(elapsed)ms \(detail)")
    }
}
