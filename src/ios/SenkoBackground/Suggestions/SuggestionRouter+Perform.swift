import Foundation

extension SuggestionRouter {
    /// Handles a notification response. Returns false when it is not a suggestion, so the caller carries on.
    @MainActor
    static func handle(userInfo: [AnyHashable: Any], actionId: String) async -> Bool {
        var sessionIds = Set<String>()
        if userInfo["suggestion"] as? String == SuggestionKind.pickUp.rawValue {
            sessionIds = Set(await ChatStore.shared.listSessions().map(\.id))
        }
        let tasks = SenkoHomeTask.available
        guard let route = route(userInfo: userInfo, actionId: actionId,
                                taskExists: { id in tasks.first { $0.id == id } },
                                sessionExists: { sessionIds.contains($0) }) else { return false }
        if case .stop(let kind) = route {
            // Awaited, so the caller can hold the system's completion handler until the cancel is done.
            SuggestionSettings().set(kind, on: false)
            await SuggestionScheduler.cancel(kind)
            return true
        }
        if case .decline(let topic) = route {
            SuggestionSettings().decline(topic: topic)
            SuggestionFollowUpStore().remove(topic: topic)
            await SuggestionScheduler.replan()
            return true
        }
        perform(route, userInfo: userInfo)
        return true
    }

    /// Every route except `.stop` and `.decline` first marks the matching delivery as tapped.
    @MainActor
    static func perform(_ route: SuggestionRoute, userInfo: [AnyHashable: Any] = [:]) {
        if case .stop(let kind) = route {
            SuggestionSettings().set(kind, on: false)
            Task { await SuggestionScheduler.cancel(kind) }
            return
        }
        if case .decline = route { return }
        markTapped(userInfo)
        switch route {
        case .sendNewChat(let prompt):
            if QuickActionRouter.shared.isLocked() {
                perform(.draftNewChat(prompt: prompt))
            } else {
                Task { await sendInNewChat(prompt) }
            }
        case .draftNewChat(let prompt):
            QuickActionRouter.shared.openPrompt(prompt, source: SessionSource.nudge)
        case .openSession(let id):
            open(session: id)
        case .routineEditor(let name, let prompt):
            deferToRoot(.routineEditor(name: name, prompt: prompt))
        case .home:
            deferToRoot(.home)
        case .stop, .decline:
            break
        }
    }

    @MainActor
    private static func markTapped(_ userInfo: [AnyHashable: Any]) {
        guard let raw = userInfo["suggestion"] as? String, let kind = SuggestionKind(rawValue: raw),
              let fireAt = userInfo["fireAt"] as? TimeInterval else { return }
        let taskId = userInfo["taskId"] as? String
        let key = SuggestionHistory.key(kind: kind, taskId: taskId, sessionId: userInfo["sessionId"] as? String,
                                        topic: userInfo["topic"] as? String)
        let settings = SuggestionSettings()
        var history = settings.history
        history.markTapped(kind: kind, fireAt: Date(timeIntervalSince1970: fireAt), key: key)
        settings.history = history
    }

    /// Buffered, so a tap that launches the app still acts once the root view is up; the post wakes a root that is.
    @MainActor
    private static func deferToRoot(_ action: NotificationNavigationStore.SuggestionAction) {
        NotificationNavigationStore.shared.setPendingAction(action)
        NotificationCenter.default.post(name: .openAutomationEditorPrefilled, object: nil)
    }

    @MainActor
    private static func open(session id: String) {
        NotificationNavigationStore.shared.setPending(id)
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": id])
    }

    /// Same pipeline as Ask Senko: a new chat that sends now, then opens it.
    @MainActor
    private static func sendInNewChat(_ prompt: String) async {
        let vm = ViewModelCache.shared.createDraft()
        vm.sessionSource = SessionSource.nudge
        await vm.ensureSessionReturningId()
        vm.inputText = prompt
        vm.send()
        if let sid = vm.sessionId { open(session: sid) }
    }
}
