import UIKit

/// A table cell whose text can be selected and whose links can be tapped. A cell with links is one from the
/// start; any other cell is a `TableCellLabel` that puts one of these in its place while the user selects text.
final class TableCellTextView: UITextView, UITextViewDelegate {
    /// Called for a tapped link instead of letting the system open it.
    var onOpenURL: ((URL) -> Void)?
    /// The chat's link gate, read when a link is used. Gated (a Code conversation, or a kind not known yet): a link that
    /// isn't http(s) goes only to `onOpenURL` (the chat's gate), never to UIKit's own menu or Open. Not gated (every other
    /// chat): UIKit's handling, as on main.
    var linksGate = ChatLinksGate { false }
    /// `linksGate` now; setting it fixes the gate (tests).
    var gatesLinks: Bool {
        get { linksGate() }
        set { linksGate = ChatLinksGate { newValue } }
    }
    /// Called every time the view is asked to give up focus, whatever came of it.
    var onResignFirstResponder: (() -> Void)?
    var copyTableAction: (() -> Void)?
    var copyTableImageAction: (() -> Void)?

    /// A cell with the chat's own layout manager, which draws the rounded patch behind inline code.
    convenience init() {
        let storage = NSTextStorage()
        let layoutManager = SenkoLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        self.init(frame: .zero, textContainer: container)
    }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TableCellTextView is built in code") }

    // MARK: Links

    // Every chat but a Code conversation: main's handling (a tap goes to `onOpenURL`, everything else is UIKit's).
    // A Code conversation (`gatesLinks`): UIKit's own Open (the tap's default, the long-press menu, the preview) would
    // hand a link to the system, which routes the app's own schemes back into it past the chat's link gate
    // (ChatLinkEntry). There a web link keeps UIKit's handling; any other link goes only to `onOpenURL` (the chat's
    // handler, and so its gate), or nowhere (ChatTextLinks).

    @available(iOS 17.0, *)
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content else { return defaultAction }
        guard gatesLinks else { return onOpenURL.map { open in UIAction { _ in open(url) } } ?? defaultAction }
        return UIAction { [weak self] _ in ChatTextLinks.open(url, handler: self?.onOpenURL) }
    }

    @available(iOS 17.0, *)
    func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        guard gatesLinks, case .link(let url) = textItem.content, !ChatTextLinks.isWeb(url) else {
            return UITextItem.MenuConfiguration(menu: defaultMenu)
        }
        return UITextItem.MenuConfiguration(preview: nil, menu: ChatTextLinks.menu(for: url, handler: onOpenURL))
    }

    func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange,
                  interaction: UITextItemInteraction) -> Bool {
        guard gatesLinks else {
            guard interaction == .invokeDefaultAction, let onOpenURL else { return true }
            onOpenURL(URL)
            return false
        }
        if interaction == .invokeDefaultAction, let onOpenURL {
            onOpenURL(URL)
            return false
        }
        if ChatTextLinks.isWeb(URL) { return true }
        if interaction == .invokeDefaultAction { ChatTextLinks.open(URL, handler: onOpenURL) }
        if interaction == .presentActions { ChatTextLinks.presentActions(for: URL, in: textView, range: characterRange, handler: onOpenURL) }
        return false
    }

    // MARK: Menu

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let hasSelection = selectedRange.length > 0
        if action == #selector(copyTable) { return copyTableAction != nil }
        if action == #selector(copyTableImage) { return copyTableImageAction != nil }
        if action == #selector(addSelectionToChatInput(_:)) { return hasSelection }
        if action == #selector(readSelectedAloud) { return hasSelection }
        if action == #selector(readAllAloud) { return !(text ?? "").isEmpty }

        // The cell is read-only, and speech goes through the app's own voices, so the system's editing, speech
        // and picture commands are refused by name.
        let name = NSStringFromSelector(action)
        if name.contains("speak") || name.contains("Speak") { return false }
        if Self.refusedSelectors.contains(name) { return false }
        if name.lowercased().contains("image") { return false }
        return super.canPerformAction(action, withSender: sender)
    }

    private static let refusedSelectors: Set<String> = [
        "paste:", "cut:", "delete:", "_addShortcut:", "_speak:", "_accessibilitySpeak:",
    ]

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.remove(menu: .speech)

        let hasSelection = selectedRange.length > 0
        var commands: [UIMenuElement] = []
        if hasSelection {
            commands.append(Self.command("Add to Chat Input", symbol: "text.insert", #selector(addSelectionToChatInput(_:))))
        }
        if copyTableAction != nil {
            commands.append(Self.command("Copy Table", symbol: "tablecells", #selector(copyTable)))
            if copyTableImageAction != nil {
                commands.append(Self.command("Copy Table Image", symbol: "tablecells.badge.ellipsis", #selector(copyTableImage)))
            }
        }
        if hasSelection {
            commands.append(Self.command("Read Selected Aloud", symbol: "speaker.wave.2", #selector(readSelectedAloud)))
        }
        commands.append(Self.command("Read All Aloud", symbol: "play.circle", #selector(readAllAloud)))
        builder.insertSibling(UIMenu(title: "", options: .displayInline, children: commands), afterMenu: .standardEdit)
    }

    private static func command(_ title: String.LocalizationValue, symbol: String, _ action: Selector) -> UICommand {
        UICommand(title: AppLocalized(title), image: UIImage(systemName: symbol), action: action)
    }

    @objc func copyTable() { copyTableAction?() }

    @objc func copyTableImage() { copyTableImageAction?() }

    @objc func addSelectionToChatInput(_ sender: Any?) {
        guard let selected = selectedText() else { return }
        NotificationCenter.default.post(name: .chatInputAppendRequested, object: nil,
                                        userInfo: ChatInputAppendRequest.userInfo(text: selected, from: window))
        _ = resignFirstResponder()
    }

    private func selectedText() -> String? {
        let range = selectedRange
        let all = (text ?? "") as NSString
        guard range.length > 0, NSMaxRange(range) <= all.length else { return nil }
        return all.substring(with: range)
    }

    // MARK: Reading aloud

    @objc func readSelectedAloud() {
        guard let selected = selectedText() else { return }
        speak(selected)
    }

    @objc func readAllAloud() {
        speak(text ?? "")
    }

    private func speak(_ words: String) {
        let player = VoiceOutputPlayer.shared
        player.stopAll()
        Self.activateReadAloudState()
        player.enqueueSegmented(words, sessionId: VoiceOutputPlayer.manualOwnerId)
    }

    /// Makes the app show that it is reading aloud: spoken replies on, not muted, reading and not paused.
    /// Asking for speech by hand overrides both switches.
    static func activateReadAloudState() {
        let state = VoiceOutputState.shared
        if !state.isEnabled { state.isEnabled = true }
        if state.isMuted { state.isMuted = false }
        if let chat = state.activeController as? AIChatViewModel {
            chat.isReadingAloud = true
            chat.speechPaused = false
            chat.syncSpeechStateToGlobal(registerActive: true)
        } else {
            state.syncState(reading: true, paused: false, speed: VoiceOutputPreferences.speedMultiplier)
        }
    }

    // MARK: Focus

    /// The message list this cell is in, if any. Taking or giving up focus makes UIKit scroll the nearest
    /// scroll view to the text; the list is locked for that moment so the conversation does not jump.
    private var messageList: NoAnimationCollectionView? {
        var ancestor = superview
        while let view = ancestor {
            if let list = view as? NoAnimationCollectionView { return list }
            ancestor = view.superview
        }
        return nil
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let list = messageList
        list?.offsetLocked = true
        let became = super.becomeFirstResponder()
        list?.offsetLocked = false
        // The list ends editing before it applies a snapshot; it needs to know who holds focus.
        if became { list?.trackedTextResponder = self }
        return became
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let list = messageList
        if list?.isApplyingSnapshot == true {
            responderLogger.warning("[Responder] table cell resigned first responder while the message list was applying a snapshot")
        }
        list?.offsetLocked = true
        let resigned = super.resignFirstResponder()
        list?.offsetLocked = false
        if list?.trackedTextResponder === self { list?.trackedTextResponder = nil }
        // Taken out first: the callback may clear or replace itself.
        let callback = onResignFirstResponder
        callback?()
        return resigned
    }
}
