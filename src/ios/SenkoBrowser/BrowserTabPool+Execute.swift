import Foundation
import WebKit

// Routing one `browser_use` action to a tab (browser-automation spec §5.4).

extension BrowserTabPool {

    /// Runs an action on the right tab. `singleTab` (the shell command) never
    /// fans `navigate` out to a new tab. Navigation failures throw.
    func execute(action input: BrowserActionInput, singleTab: Bool = false) async throws -> BrowserActionResult {
        let monitor = BrowserResourceMonitor.shared
        let token = monitor.actionWillStart(action: input.action.rawValue,
                                            url: input.url ?? activeManager?.currentURL, tabId: input.tabId)
        do {
            let result = try await route(input, singleTab: singleTab)
            monitor.actionDidFinish(token, success: result.success, error: result.success ? nil : result.text)
            return result
        } catch {
            monitor.actionDidFinish(token, success: false, error: "throw: \(error.localizedDescription)")
            throw error
        }
    }

    /// Nil when `input` may run on `manager` (tab `target`, resolved once by `route` and held under its serial gate):
    /// it needs no yes (`BrowserActionGuard`), or the user allowed it. Otherwise the declined or unanswered result.
    /// A script outside the Browser's own chat is the permission row's to decide (`scriptRefusal`), not a card's.
    /// The intent is read here, after every earlier action on the tab has run, so it sees the page this action will
    /// hit. After an Allow the action still doesn't run when the run stopped meanwhile (unanswered), or when the tab
    /// is gone, now shows another host than the card named, or the page changed under the card so the click or Enter
    /// would now do something else (declined). The intent is read again for that: a re-laid-out page or a changed DOM
    /// can put another control under the same selector or point. The Allow is bound to the control the card was about:
    /// only the same reason and the same intent (submits, sensitive and the control's label, kept for a sensitive
    /// non-submit too though its card doesn't show it) run, so "Show password" turning into "Sign in" in a login form,
    /// both `.sensitive`, is declined. A changed read declines and never asks a second time, so the user gets no
    /// surprise second card.
    private func confirmation(for input: BrowserActionInput, target: Int,
                              manager: BrowserUseManager) async -> BrowserActionResult? {
        guard input.action == .executeJS || input.action == .fetch || BrowserActionGuard.needsIntent(input) else { return nil }
        if input.action == .executeJS, BrowserActionGuard.isOwnPage(Self.page(manager)) { return nil }
        if input.action == .executeJS, !followsVisibleTab { return await scriptRefusal() }
        let host = Self.pageHost(manager)
        var intent: BrowserSubmitIntent?
        if BrowserActionGuard.needsIntent(input) { intent = await submitIntentReader(manager, input) }
        guard let reason = BrowserActionGuard.reason(for: input, intent: intent, pageHost: host) else { return nil }
        let answer = await confirmer.confirm(reason)
        if let refused = BrowserActionGuard.refusal(answer) { return refused }
        if Task.isCancelled { return BrowserActionGuard.refusal(.unanswered) }
        guard tab(target)?.manager === manager, Self.pageHost(manager) == host else {
            return BrowserActionGuard.refusal(.declined)
        }
        if BrowserActionGuard.needsIntent(input) {
            let now = await submitIntentReader(manager, input)
            if Task.isCancelled { return BrowserActionGuard.refusal(.unanswered) }
            guard tab(target)?.manager === manager, now == intent,
                  BrowserActionGuard.reason(for: input, intent: now, pageHost: Self.pageHost(manager)) == reason else {
                return BrowserActionGuard.refusal(.declined)
            }
        }
        return nil
    }

    /// Nil when a script may run in this chat, which is not the Browser's own: the "Website scripts" permission row
    /// allows it, or the user did when asked. Otherwise the row's refusal, or unanswered when the run stopped meanwhile.
    private func scriptRefusal() async -> BrowserActionResult? {
        let result = await scriptPermission(sessionId)
        if Task.isCancelled { return BrowserActionGuard.refusal(.unanswered) }
        if case .denied(let reason) = result { return BrowserActionResult(text: reason, success: false) }
        return nil
    }

    /// The refusal for a Senko `new_tab` whose address isn't a web page, or nil when it may load: the same allow-list as
    /// `navigate` (http, https, senko), read from the string `loadURL` loads (an address without "://" gets https://),
    /// plus about:blank, which opens a blank tab. Worded as navigate's, and as Android's (ruling R15). The user's own
    /// address bar doesn't come through here.
    static func newTabSchemeRefusal(_ url: String?) -> BrowserActionResult? {
        guard var address = url?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty,
              !isBlankPage(address) else { return nil }
        if !address.contains("://") { address = "https://" + address }
        guard let scheme = URL(string: address)?.scheme?.lowercased() ?? address.components(separatedBy: ":").first?.lowercased(),
              !["http", "https", "senko"].contains(scheme) else { return nil }
        return .error("Unsupported URL scheme '\(scheme)'. new_tab opens http, https and senko URLs only.")
    }

    /// about:blank, in any case.
    static func isBlankPage(_ url: String?) -> Bool {
        url?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "about:blank"
    }

    /// The address the tab shows.
    static func page(_ manager: BrowserUseManager) -> String {
        manager.webView.url?.absoluteString ?? manager.currentURL
    }

    /// The host the tab shows ("" for a blank page).
    static func pageHost(_ manager: BrowserUseManager) -> String {
        let page = page(manager)
        return page.isEmpty || page == "about:blank" ? "" : BrowserInputResolver.displayHost(page)
    }

    static func reclaimed(_ id: Int) -> BrowserActionResult {
        .error("Browser tab \(id) was reclaimed under memory pressure (another session needed the slot). "
               + "Please retry — the page URL has been saved and will be restored.")
    }

    /// For an action chosen before the person took the browser over.
    static var takenOver: BrowserActionResult {
        .error("[Browser takeover] The user took control of the browser before this action ran, so it was not run. "
               + "Look at the page again before you act.")
    }

    /// Consumes a pending "reclaimed" for `id`.
    private func takePreempted(_ id: Int) -> Bool {
        preemptedTabIds.remove(id) != nil
    }

    private func route(_ input: BrowserActionInput, singleTab: Bool) async throws -> BrowserActionResult {
        // 1. Tab actions.
        switch input.action {
        case .newTab:
            let end = beginFrontAgentAction()
            defer { end() }
            if let refused = Self.newTabSchemeRefusal(input.url) { return refused }
            if Self.isBlankPage(input.url) { return newTab(url: nil, forAgent: true, restoreSaved: false) }
            return newTab(url: input.url)
        case .closeTab:
            let end = beginFrontAgentAction()
            defer { end() }
            return closeTab(id: input.tabId ?? selectedTabId)
        case .listTabs: return listTabs()
        default: break
        }

        let control = takeovers
        // 2. Pick the target. A requested tab that isn't open may be one
        //    reclaimed under memory pressure: say so first.
        if input.tabId.flatMap(tab) == nil {
            let requested = input.tabId ?? (input.action == .navigate ? 0 : selectedTabId)
            if takePreempted(requested) { return Self.reclaimed(requested) }
        }
        // The page an implicit navigate is about to replace. Local to this
        // call, so no other action can ever report it.
        let (target, replacedPage) = pickTarget(input, singleTab: singleTab)

        // 3. The target may have been preempted or closed meanwhile.
        if takePreempted(target) { return Self.reclaimed(target) }
        guard let i = index(of: target) else {
            return .error("Browser tab \(target) is not available. Use list_tabs to see the open tabs.")
        }

        // 4. Hold the tab for the agent; on every exit, touch it and re-arm
        //    the grace period.
        tabs[i].inUse = true
        tabs[i].graceTask?.cancel()
        tabs[i].graceTask = nil
        tabs[i].lastActivity = Date()
        if selectedTabId != target { selectedTabId = target }
        // Held, not looked up again at the end: a dead tab is replaced meanwhile.
        let driven = tabs[i].manager
        let endAgentAction = driven.beginAgentAction()
        defer {
            endAgentAction()
            touch(target)
            armGrace(target)
        }

        // 5–6. Pool-wide identity and viewport.
        switch input.action {
        case .setUserAgent:
            guard let profile = input.userAgent else {
                return .error("set_user_agent requires 'user_agent' (mobile_safari, desktop_safari or custom)")
            }
            setUserAgentProfile(profile, persist: false)
            let size = resolvedViewportSize()
            // R7: report the viewport actually in force.
            return BrowserActionResult(text: "Switched to \(profile.rawValue) (\(Int(size.width))x\(Int(size.height)))")
        case .setViewport:
            if input.viewportReset == true {
                setSessionViewport(width: nil, height: nil)
                let size = resolvedViewportSize()
                return BrowserActionResult(text: "Viewport reset to default (\(Int(size.width))x\(Int(size.height)))")
            }
            guard let w = input.viewportWidth, let h = input.viewportHeight, w > 0, h > 0 else {
                return .error("set_viewport requires positive viewport_width and viewport_height, or reset=true")
            }
            setSessionViewport(width: w, height: h)
            return BrowserActionResult(text: "Viewport set to \(w)x\(h) for this session")
        default:
            break
        }

        // 7. One action at a time per tab.
        let link: BrowserSerialLink
        switch await serialGate.enter(target, waitingUpTo: Self.serialWaitSeconds) {
        case .acquired(let l): link = l
        case .timedOut:
            return .error(AppLocalized("Browser tab \(target) is busy: several actions are already operating on it. Open a new tab with new_tab, or pass another tab_id, and retry there."))
        }
        defer { serialGate.release(link, tabId: target) }

        // 8. The tab may have gone while waiting. Ids are reused, so one with this id can be another tab: the action
        //    was not meant for its page, and only `driven` is marked as Senko's.
        if takePreempted(target) { return Self.reclaimed(target) }
        if control != takeovers { return Self.takenOver }
        guard let manager = tab(target)?.manager, manager === driven else {
            return .error("Browser tab \(target) was closed. Use list_tabs to see the open tabs.")
        }

        // 9. Ask first (spec 2026-11-25 §4.4), inside the tab's serial gate: an action the user didn't allow never
        //    reaches its tab.
        if let refused = await confirmation(for: input, target: target, manager: manager) {
            var result = refused
            result.tabId = target
            return result
        }

        if control != takeovers { return Self.takenOver }

        // 10. Run against the dead ceiling.
        runningActions[target] = input.action
        let outcome = await runBounded(input, on: manager)
        runningActions[target] = nil
        let result: BrowserActionResult
        switch outcome {
        case .dead where control != takeovers:
            // The tab is the person's now: not closed under them.
            return Self.takenOver
        case .dead(let seconds):
            return replaceDeadTab(target, manager: manager, action: input.action, seconds: seconds)
        case .threw(let error):
            if takePreempted(target) { return Self.reclaimed(target) }
            persist()
            throw error
        case .finished(let r):
            if takePreempted(target) { return Self.reclaimed(target) }
            result = r
        }

        var stamped = result
        stamped.pageURL = manager.webView.url?.absoluteString ?? manager.currentURL
        if let previous = replacedPage, stamped.success {
            stamped.text = "[Note] Reused existing tab \(target), which was showing \(previous). That page is no longer "
                + "open in this tab; navigate back to it if you still need it.\n" + stamped.text
        }
        stamped.tabId = target
        if !stamped.text.contains("tab_id:") { stamped.text += "\n  tab_id: \(target)" }
        persist()
        return stamped
    }

    /// The tab an action runs on, and for an implicit agent `navigate` the
    /// page it replaces: the requested tab when open; else the front tab for
    /// non-navigate actions, the shell (`singleTab`) and a pool that
    /// `followsVisibleTab`; else (agent `navigate`) a free or new tab.
    func pickTarget(_ input: BrowserActionInput, singleTab: Bool) -> (Int, String?) {
        if let id = input.tabId, tab(id) != nil { return (id, nil) }
        let front = input.action != .navigate || singleTab || (followsVisibleTab && input.tabId == nil)
        if front { return (tab(selectedTabId) != nil ? selectedTabId : ensureDefaultTab(), nil) }
        if input.tabId == nil { return pickNavigateTab(for: input.url) }
        return (ensureDefaultTab(), nil)
    }

    /// Implicit `navigate` (agent mode): the first free tab; else a new tab
    /// while there is room; else the default tab. Also returns the other page
    /// a free tab was showing, for the reuse note.
    private func pickNavigateTab(for requested: String?) -> (Int, String?) {
        if let free = tabs.first(where: { !$0.inUse }) {
            let previous = free.manager.currentURL
            let replaced = !previous.isEmpty && previous != "about:blank" && !Self.sameAddress(previous, requested)
            return (free.id, replaced ? previous : nil)
        }
        if tabs.count < Self.maxTabs, BrowserTabPoolRegistry.shared.requestSlot(for: self) {
            return (createTab(inUse: true, restore: true).id, nil)
        }
        return (ensureDefaultTab(), nil)
    }

    /// Whether the requested address is the page already shown. Only parts
    /// known to be equivalent are normalised: scheme and host case, a default
    /// port, and an empty path versus "/". Path, query and fragment keep
    /// their case.
    static func sameAddress(_ current: String, _ requested: String?) -> Bool {
        guard var r = requested?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else { return false }
        if !r.contains("://") { r = "https://" + r }
        guard let a = canonical(current), let b = canonical(r) else { return current == r }
        return a == b
    }

    private static func canonical(_ text: String) -> String? {
        guard var c = URLComponents(string: text), let scheme = c.scheme?.lowercased() else { return nil }
        c.scheme = scheme
        c.host = c.host?.lowercased()
        if (scheme == "http" && c.port == 80) || (scheme == "https" && c.port == 443) { c.port = nil }
        if c.host != nil, c.percentEncodedPath.isEmpty { c.percentEncodedPath = "/" }
        return c.string
    }

    private func listTabs() -> BrowserActionResult {
        guard !tabs.isEmpty else { return BrowserActionResult(text: "No tabs open.") }
        var lines = ["Open tabs:"]
        for t in tabs {
            let title = t.manager.pageTitle.isEmpty ? "(untitled)" : t.manager.pageTitle
            let url = t.manager.currentURL.isEmpty ? "(blank)" : t.manager.currentURL
            lines.append("  Tab \(t.id): \(title) — \(url)\(t.id == selectedTabId ? " *" : "")")
        }
        return BrowserActionResult(text: lines.joined(separator: "\n"))
    }

    /// Clears `inUse` after the grace period unless another action re-arms it.
    func armGrace(_ id: Int) {
        guard let i = index(of: id) else { return }
        tabs[i].graceTask?.cancel()
        let seconds = Self.postActionGraceSeconds
        tabs[i].graceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1_000_000_000))
            guard !Task.isCancelled, let self, let j = self.index(of: id) else { return }
            self.tabs[j].inUse = false
            self.tabs[j].graceTask = nil
        }
    }

    // MARK: - Dead ceiling

    enum BoundedOutcome {
        case finished(BrowserActionResult)
        case threw(Error)
        case dead(TimeInterval)
    }

    /// The action races a wall-clock timer; the loser is abandoned, not
    /// awaited (the page keeps running in WebKit).
    private func runBounded(_ input: BrowserActionInput, on manager: BrowserUseManager) async -> BoundedOutcome {
        let seconds = Self.actionDeadTimeoutOverride ?? Self.actionDeadTimeout
        let box = BrowserOnce<BoundedOutcome>()
        return (try? await box.wait { box in
            Task { @MainActor in
                do {
                    box.finish(.success(.finished(try await manager.execute(action: input))))
                } catch {
                    box.finish(.success(.threw(error)))
                }
            }
            BrowserClock.after(seconds) { box.finish(.success(.dead(seconds))) }
        }) ?? .dead(seconds)
    }

    /// Closes a wedged tab and opens a fresh one in its place.
    private func replaceDeadTab(_ id: Int, manager: BrowserUseManager, action: BrowserAction,
                                seconds: TimeInterval) -> BrowserActionResult {
        let deadURL = manager.webView.url?.absoluteString ?? manager.currentURL
        let knownURL = deadURL.isEmpty || deadURL == "about:blank" ? nil : deadURL
        // The replacement starts blank: restoring the hung tab's saved URL
        // would reload the page that just wedged. The agent decides whether
        // to retry it.
        savedURLs[id] = nil
        removeTab(id)
        let fresh = newTab(url: nil, forAgent: true, restoreSaved: false)
        let where_ = knownURL.map { " while on \($0)" } ?? ""
        var text = "Browser tab \(id) became unresponsive: the '\(action.rawValue)' action ran for over "
            + "\(BrowserClock.wholeSeconds(seconds))s without completing\(where_) — its web page most likely wedged "
            + "(an infinite script, a never-completing navigation, or a background-suspended renderer). "
            + "The tab could not be recovered and was closed."
        var result: BrowserActionResult
        if let freshId = fresh.tabId {
            let retry = knownURL.map { " (e.g. navigate it to \($0) again, or take a different approach if that page keeps hanging)" } ?? ""
            text += " A fresh tab (id \(freshId)) has been opened for you. To continue, retry on tab_id \(freshId)\(retry)."
            result = BrowserActionResult(text: text, success: false)
            result.tabId = freshId
        } else {
            text += " No fresh tab could be opened (\(fresh.text.replacingOccurrences(of: "Error: ", with: ""))) "
                + "Close a tab or retry later."
            result = BrowserActionResult(text: text, success: false)
        }
        result.pageURL = knownURL
        persist()
        return result
    }
}
