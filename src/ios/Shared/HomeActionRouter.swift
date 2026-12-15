import Foundation
import UIKit
import Combine

enum ChatLaunchAction: Equatable { case startVoice, openCamera }

@MainActor final class QuickActionRouter: ObservableObject {
    static let shared = QuickActionRouter()
    static let maxLinkPromptLength = 2000
    enum ShortcutType {
        static let newChat = "com.usesenko.app.newChat"
        static let voiceChat = "com.usesenko.app.voiceChat"
        static let cameraChat = "com.usesenko.app.cameraChat"
    }
    @Published private(set) var newChatTrigger = 0
    var isLocked: () -> Bool
    private(set) var heldWhileLocked: (() -> Void)?
    private var draft: String?
    /// `ChatSession.source` for the chat the draft opens, when Senko (not the person) started it.
    private var widgetSource: String?
    private var lockObservation: AnyCancellable?

    init(lockStore: SessionLockStore = .shared) {
        isLocked = { lockStore.refreshedAppLock() }
        lockObservation = lockStore.$appIsLocked.sink { [weak self] locked in
            if !locked {
                Task { @MainActor [weak self] in self?.releaseHeld() }
            }
        }
    }

    static func registerShortcutItems() {
        let values = [(ShortcutType.newChat, AppLocalized("shortcut.newChat.title"), "bubble.left.and.bubble.right"),
                      (ShortcutType.voiceChat, AppLocalized("shortcut.voiceChat.title"), "mic.fill"),
                      (ShortcutType.cameraChat, AppLocalized("shortcut.cameraChat.title"), "camera.fill")]
        UIApplication.shared.shortcutItems = values.map { type, title, symbol in
            UIApplicationShortcutItem(type: type, localizedTitle: title, localizedSubtitle: nil, icon: UIApplicationShortcutIcon(systemImageName: symbol))
        }
    }

    @discardableResult func handle(_ item: UIApplicationShortcutItem) -> Bool {
        draft = nil
        widgetSource = nil
        let legacy = "me.wsen.minis."
        let type = item.type.hasPrefix(legacy) ? "com.usesenko.app." + item.type.dropFirst(legacy.count) : item.type
        switch type {
        case ShortcutType.newChat: begin(action: nil, draft: nil)
        case ShortcutType.voiceChat: whenUnlocked { [weak self] in self?.begin(action: .startVoice, draft: nil) }
        case ShortcutType.cameraChat: whenUnlocked { [weak self] in self?.begin(action: .openCamera, draft: nil) }
        default: return false
        }
        return true
    }

    func openWidget(taskID: String? = nil, voice: Bool = false) {
        let draft = taskID.flatMap { id in SenkoHomeTask.available.first(where: { $0.id == id })?.prompt }
        if voice { whenUnlocked { [weak self] in self?.begin(action: .startVoice, draft: draft) } }
        else { begin(action: nil, draft: draft) }
    }

    func openPrompt(_ text: String, source: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf16.count <= Self.maxLinkPromptLength else { return }
        begin(action: nil, draft: trimmed, source: source)
    }

    func consumeWidgetDraft() -> String? { defer { draft = nil }; return draft }
    func consumeWidgetSource() -> String? { defer { widgetSource = nil }; return widgetSource }

    func releaseHeld() {
        guard !isLocked(), let action = heldWhileLocked else { return }
        heldWhileLocked = nil
        action()
    }

    private func whenUnlocked(_ action: @escaping () -> Void) {
        if isLocked() { heldWhileLocked = action }
        else { action() }
    }

    private func begin(action: ChatLaunchAction?, draft: String?, source: String? = nil) {
        self.draft = draft
        widgetSource = source
        if let action { QuickActionWorkflow.shared.start(action) }
        else { QuickActionWorkflow.shared.reset(reason: "new chat request") }
        newChatTrigger &+= 1
    }
}
