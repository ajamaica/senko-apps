import Foundation

extension Notification.Name {
    static let newChatRequested = Notification.Name("newChatRequested")
    static let sessionDidCreate = Notification.Name("sessionDidCreate")
    static let sessionDidUpdate = Notification.Name("sessionDidUpdate")
    static let sessionAgentLoopDidEnd = Notification.Name("sessionAgentLoopDidEnd")
    static let moveInputToSession = Notification.Name("moveInputToSession")
    static let sessionModelBindingChanged = Notification.Name("sessionModelBindingChanged")
    /// Wakes a root view that is already up to act on the suggestion action buffered in
    /// `NotificationNavigationStore` (routine editor or Home). Carries no payload.
    static let openAutomationEditorPrefilled = Notification.Name("openAutomationEditorPrefilled")
    static let dismissAllImmersivePresentations = Notification.Name("dismissAllImmersivePresentations")
}
