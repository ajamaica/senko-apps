import Foundation
import UIKit
import UniformTypeIdentifiers

// Decisions the chat screen makes, written as plain values and functions so
// they can be tested without a window: when the composer may send, how the
// resizable composer sizes, how a swipe on the composer resolves, when the
// keyboard comes back after a reply, where a tapped link goes, and so on.
// AIChatView and its parts apply them; they never touch UIKit state here.

// MARK: - Sending

/// What the composer's send button and return key may do.
struct ComposerSendRules {
    let text: String
    let isReady: Bool
    let isProcessing: Bool
    let hasLoadingAttachments: Bool
    let attachments: [InputAttachment]

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Only finished attachments count as content: a composer holding just
    /// loading or failed chips (and no text) cannot send, nor can any composer
    /// while a picked photo is still loading.
    var canSend: Bool {
        isReady && !hasLoadingAttachments && (hasText || attachments.contains { $0.loadState == .ready })
    }

    /// While a reply streams, typed text is queued for the running turn.
    var canEnqueue: Bool { isProcessing && hasText }

    /// Something worth moving to another chat (the "Move draft" action).
    var hasMovableContent: Bool { hasText || !attachments.isEmpty }

    var buttonState: ComposerSendButton.State {
        if isProcessing && canEnqueue { return .enqueue }
        return isProcessing ? .stop : .send(enabled: canSend)
    }

    /// The swipe hint says "queue" while busy unless a send is possible.
    var swipeEnqueues: Bool { isProcessing && !canSend }
}

/// What the return key does once the menus have had their turn.
enum ComposerReturnAction: Equatable {
    case enqueue, send, nothing

    static func resolve(_ rules: ComposerSendRules) -> Self {
        if rules.canEnqueue { return .enqueue }
        return rules.canSend ? .send : .nothing
    }
}

// MARK: - Resizable composer

/// The composer's draggable height on expanded (iPad-sized) windows, stored
/// as a fraction of the window height so it survives rotation and resizing.
/// A fraction of 0 means never resized: the composer sizes itself.
struct ComposerHeightPolicy {
    let windowHeight: CGFloat
    /// The persisted fraction (0 = untouched).
    let fraction: Double
    /// Live drag delta in points (upward positive).
    let dragOffset: CGFloat
    let enabled: Bool
    /// The natural cap, which is also the lowest a drag can go.
    let defaultHeight: CGFloat

    /// Half the window: past that the transcript stops being usable.
    var maxHeight: CGFloat { windowHeight * 0.5 }

    private var storedHeight: CGFloat { fraction > 0 ? windowHeight * fraction : 0 }

    /// The fixed text-view height, or nil to let the composer size itself.
    var textHeight: CGFloat? {
        guard enabled else { return nil }
        let stored = storedHeight
        guard stored > 0 || dragOffset != 0 else { return nil }
        let start = stored > 0 ? stored : defaultHeight
        return min(max(start + dragOffset, defaultHeight), maxHeight)
    }

    /// The height a drag starts from.
    var currentHeight: CGFloat {
        fraction > 0 ? min(max(windowHeight * fraction, defaultHeight), maxHeight) : defaultHeight
    }

    /// Where a drag that moved by `translation` (downward positive) ends.
    func heightAfterDrag(translation: CGFloat) -> CGFloat {
        min(max(currentHeight - translation, defaultHeight), maxHeight)
    }

    /// Double tap: from (nearly) the cap back to default, otherwise to the cap.
    var toggledHeight: CGFloat {
        currentHeight >= maxHeight - 0.5 ? defaultHeight : maxHeight
    }

    /// The fraction to store for `height`; back at the default clears it.
    func fractionToStore(for height: CGFloat) -> Double {
        height <= defaultHeight + 0.5 ? 0 : Double(height / windowHeight)
    }
}

// MARK: - Composer geometry

/// Decisions behind the measured composer height, which becomes the
/// transcript's bottom inset.
enum ComposerGeometryRules {
    /// A measurement counts only from a composer horizontally inside the
    /// window, allowing a quarter of its own width of slide: the outgoing chat
    /// of a navigation transition is pushed a full width out and is ignored,
    /// while a sidebar-inset pane on iPad still counts.
    static func isOnscreen(frame: CGRect, window: CGRect) -> Bool {
        let paneWidth = frame.width > 1 ? frame.width : window.width
        let slack = paneWidth * 0.25
        return frame.minX >= window.minX - slack && frame.maxX <= window.maxX + slack
    }

    /// On returning to the foreground, re-measure from scratch when the last
    /// on-screen sample disagrees with the committed height (or none exists):
    /// the composer has stopped reporting. Healthy composers are left alone.
    static func needsReseed(seeded: Bool, latest: CGFloat, committed: CGFloat) -> Bool {
        seeded && (latest <= 0 || abs(latest - committed) > 0.5)
    }

    /// A later sample that differs from what was committed replaces it.
    static func correction(committed: CGFloat, latest: CGFloat) -> CGFloat? {
        latest > 0 && abs(latest - committed) > 0.5 ? latest : nil
    }
}

// MARK: - Swipe to send

/// Swipe up on the composer to send (or queue). The text's own scroll has
/// priority while it can still scroll; once it is at its end — or never
/// overflowed — an upward pull arms the send.
enum SwipeToSend {
    /// Upward travel that completes a swipe.
    static let threshold: CGFloat = 120
    /// Progress at which the haptic ticks and a release sends.
    static let armFraction: CGFloat = 0.8

    struct Context {
        let hasSelection: Bool
        /// The composer text is not scrollable, or is scrolled to its end.
        let swipeAllowed: Bool
        let voiceActive: Bool
        let hasText: Bool
    }

    /// What a drag update changes. `progress` / `location` nil mean "leave as is".
    struct Update: Equatable {
        var progress: CGFloat?
        var anchor: AnchorChange = .keep
        var location: CGPoint?
        var haptic = false

        enum AnchorChange: Equatable { case keep, clear, set(CGFloat) }
    }

    static func changed(_ context: Context, translation: CGSize, location: CGPoint,
                        progress: CGFloat, anchor: CGFloat?) -> Update {
        guard !context.hasSelection, context.swipeAllowed else { return Update(anchor: .clear) }
        let reset = Update(progress: progress != 0 ? 0 : nil)
        // In voice mode the panel's own drags win; the swipe starts only once
        // the finger has left the composer upward.
        if context.voiceActive && location.y >= 0 { return reset }
        let vertical = abs(translation.height) > abs(translation.width)
        guard vertical, translation.height < 0, context.hasText else { return reset }
        // Measured from where the swipe took over from the text's scroll.
        let origin = anchor ?? translation.height
        let pulled = -(translation.height - origin)
        var update = reset
        if anchor == nil { update.anchor = .set(translation.height) }
        guard pulled > 0 else { return update }
        let next = max(0, min(1, pulled / threshold))
        update.progress = next
        update.location = location
        update.haptic = next >= armFraction && progress < armFraction
        return update
    }

    enum Release: Equatable {
        /// Leave progress alone (a non-zero value is cleared).
        case ignore
        /// Reset progress to 0 unconditionally.
        case reset
        /// Send / queue if armed, then animate progress back.
        case sendIfArmed
        case focus
        case unfocus
    }

    static func ended(_ context: Context, translation: CGSize, location: CGPoint, anchor: CGFloat?,
                      inputFocused: Bool, composerHeight: CGFloat) -> Release {
        guard !context.hasSelection, context.swipeAllowed else { return .reset }
        if context.voiceActive && location.y >= 0 { return .ignore }
        let vertical = abs(translation.height) > abs(translation.width)
        let swipedUp = vertical && translation.height - (anchor ?? 0) < 0
        if swipedUp && context.hasText { return .sendIfArmed }
        if swipedUp && !inputFocused { return .focus }
        if vertical && inputFocused && (location.y > composerHeight || location.y < 0) { return .unfocus }
        return .reset
    }
}

// MARK: - Keyboard after a reply

/// Whether the keyboard comes back when a reply ends.
enum ReplyFocusPolicy {
    /// Setting "chat.autoFocusAfterReply"; never set means on.
    static func isEnabled(_ stored: Any?) -> Bool { (stored as? Bool) ?? true }

    enum Decision: Equatable { case none, focusNow, checkLater }

    /// A retried turn ending is not "a reply arrived"; with a hardware
    /// keyboard the composer refocuses at once, otherwise after a beat.
    static func decide(wasRetry: Bool, hardwareKeyboard: Bool) -> Decision {
        if wasRetry { return .none }
        return hardwareKeyboard ? .focusNow : .checkLater
    }

    /// The delayed check: still looking at an idle chat, nothing queued, no
    /// retry started since, and the reply was short.
    static func shouldFocusLater(overlay: Bool, visible: Bool, processing: Bool, queueEmpty: Bool,
                                 retryStarted: Bool, lastAssistantLength: Int) -> Bool {
        !overlay && visible && !processing && queueEmpty && !retryStarted && lastAssistantLength < 600
    }

    static func lastAssistantLength(_ messages: [ChatMessage]) -> Int {
        guard let last = messages.last, last.role == .assistant else { return 0 }
        return last.blocks.reduce(0) { $0 + $1.content.count }
    }
}

// MARK: - Links

/// Where a tapped link in the chat goes.
enum ChatLinkRoute: Equatable {
    /// http(s): the in-chat web preview.
    case web
    /// Not a senko:// link: let the system open it.
    case system
    /// senko://open_terminal?init_command=…
    case terminal(command: String?)
    /// senko://views/alarm
    case alarms
    /// senko://settings/…
    case settings
    /// Any other senko:// link names a chat resource file.
    case resource

    static func classify(_ url: URL) -> Self {
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" { return .web }
        guard url.scheme == "senko" else { return .system }
        switch url.host {
        case "open_terminal":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            return .terminal(command: TerminalPrefill.clean(items?.first { $0.name == "init_command" }?.value))
        case "views" where url.path == "/alarm":
            return .alarms
        case "settings":
            return .settings
        default:
            return .resource
        }
    }

    /// The name shown when a resource link's file is gone.
    static func missingName(_ url: URL) -> String {
        let name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        return name.isEmpty ? url.absoluteString : name
    }
}

/// The one gate where a chat hands a link to the app. A Code project's conversation acts only on a plain web link
/// (`isPlainWeb`: an absolute http or https URL with a host); every other link is inert, whatever it looks like: the
/// app's own schemes, paths, relative and fragment links, `file:`, `javascript:`, `data:`, `blob:`, `about:`, unknown or
/// malformed schemes. Its text came from the agent, so such a link routes nowhere, publishes nothing to a coordinator,
/// opens no screen or preview, pre-fills no form. Decided by the conversation's stored kind before anything is
/// published, failing closed (`isCodeConversation`), also after a relaunch and with Code's flag off. Other chats are
/// unchanged. Its two callers: the chat
/// screen's router (markers, cards) and every transcript row (`rowAction`), the chat screen's and an editor panel's.
@MainActor enum ChatLinkEntry {
    struct Handoff {
        /// The chat took the link: the system must not open it.
        let taken: Bool
        /// Set while an app link waits for the conversation's kind.
        let decided: Task<Void, Never>?
    }

    /// Opens a link outside the chat, as the system would (tests record).
    static var systemOpen: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }
    /// The last app link's decision (tests await it).
    private(set) static var lastDecision: Task<Void, Never>?

    /// `senko` and the schemes in the app's Info.plist, lowercased.
    static let appSchemes: Set<String> = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }.map { $0.lowercased() }
        return Set(schemes).union(["senko"])
    }()

    static func isAppLink(_ url: URL) -> Bool {
        url.scheme.map { appSchemes.contains($0.lowercased()) } ?? false
    }

    /// The only links a Code conversation acts on: an absolute http or https URL (scheme in any case) with a host, and
    /// no whitespace or control character anywhere in it.
    static func isPlainWeb(_ url: URL) -> Bool {
        let text = url.absoluteString
        guard url.baseURL == nil, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              text.lowercased().hasPrefix(scheme + "://"), let host = url.host, !host.isEmpty else { return false }
        return !text.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) || $0 == "\\" }
    }

    /// `deliver` routes the link (false: the system should open it). A plain web link is delivered at once; any other
    /// link is taken at once and delivered only once the conversation is known not to be a Code project's.
    static func open(_ url: URL, isCodeConversation: @escaping @MainActor () async -> Bool,
                     deliver: @escaping @MainActor (URL) -> Bool) -> Handoff {
        guard !isPlainWeb(url) else { return Handoff(taken: deliver(url), decided: nil) }
        let decided = Task { @MainActor in
            if await isCodeConversation() { return }
            if !deliver(url) { systemOpen(url) }
        }
        lastDecision = decided
        return Handoff(taken: true, decided: decided)
    }

    /// A transcript row's links. Each row is its own SwiftUI hierarchy (a hosting configuration), so the chat screen's
    /// environment doesn't reach it: past this gate a link goes to the router the screen showing the chat left on its
    /// view model (`screenLinkRouter`: chat files and web pages open in the chat's previews), and to the system when
    /// no screen did or that router leaves it.
    static func rowAction(_ vm: AIChatViewModel) -> SenkoURLAction {
        SenkoURLAction { [weak vm] url in
            guard let vm else { return isPlainWeb(url) ? .systemAction : .handled }
            return open(url, isCodeConversation: { await vm.isCodeConversation() },
                        deliver: { [weak vm] url in vm?.screenLinkRouter?(url) ?? false }).taken
                ? .handled : .systemAction
        }
    }

    /// The app routes of a chat link: terminal, alarms and Settings go to the app's coordinators; web pages and chat
    /// files to the chat (`web`, `resource`). False when the system should open it.
    static func deliver(_ url: URL, shareCoordinator: ShareCoordinator, web: (URL) -> Void, resource: (URL) -> Void) -> Bool {
        switch ChatLinkRoute.classify(url) {
        case .web:
            web(url)
        case .system:
            return false
        case .terminal(let command):
            // A command from the chat's content is shown for confirmation first.
            let links = DeepLinkCoordinator.shared
            if let command { links.offerTerminalCommand(command) } else { links.showTerminal = true }
        case .alarms:
            DeepLinkCoordinator.shared.showAlarmList = true
        case .settings:
            // Every senko://settings/… path goes to Settings (never to the
            // file resolver, which would call "logs" a missing file).
            DeepLinkRouter.handle(url: url, shareCoordinator: shareCoordinator)
        case .resource:
            resource(url)
        }
        return true
    }
}

/// How a resolved chat file is previewed, by the link's extension.
enum ChatFilePreview: Equatable {
    case image, video, audio, markdown, text, html, document, share

    static func forExtension(_ ext: String) -> Self {
        let ext = ext.lowercased()
        if senkoImageExtensions.contains(ext) { return .image }
        if senkoVideoExtensions.contains(ext) { return .video }
        if senkoAudioExtensions.contains(ext) { return .audio }
        if senkoMarkdownExtensions.contains(ext) { return .markdown }
        if senkoTextExtensions.contains(ext) { return .text }
        if senkoHTMLExtensions.contains(ext) { return .html }
        if senkoDocumentExtensions.contains(ext) { return .document }
        return .share
    }
}

// MARK: - Composer text merges

/// How text arriving from elsewhere joins what is already in the composer.
/// Each join is the exact sequence of edits the composer receives (every
/// edit publishes and re-evaluates the slash / mention menus), so they are
/// returned as appends rather than as the final text.
enum ComposerTextMerge {
    /// A shared item: on its own line; a URL gets a trailing space so the caret
    /// doesn't stick to it.
    static func sharedAppends(_ item: String, inputEmpty: Bool) -> [String] {
        let isLink = item.hasPrefix("http://") || item.hasPrefix("https://")
        let piece = isLink ? item + " " : item
        return inputEmpty ? [piece] : ["\n", piece]
    }

    /// Text moved in from another chat (nothing for an empty move).
    static func transferAppends(_ moved: String, inputEmpty: Bool) -> [String] {
        guard !moved.isEmpty else { return [] }
        return inputEmpty ? [moved] : ["\n", moved]
    }

    enum Restore: Equatable {
        case replace(String)
        case append(String)
        case none
    }

    /// A move nobody picked up: the text comes back to the source composer.
    static func restoringUnclaimed(_ moved: String, inputEmpty: Bool) -> Restore {
        if inputEmpty { return .replace(moved) }
        return moved.isEmpty ? .none : .append("\n" + moved)
    }

    /// Ask Senko from the browser continues the draft.
    static func appendingPrompt(_ prompt: String, to input: String) -> String {
        let draft = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft.isEmpty ? prompt : draft + "\n\n" + prompt
    }

    /// The composer after `appends` (for tests).
    static func applying(_ appends: [String], to input: String) -> String {
        appends.reduce(input, +)
    }
}

// MARK: - Drops

/// Whether a dropped item is a file the chat can attach.
enum ChatDropRules {
    static func isFile(typeIdentifiers: [String], suggestedName: String?) -> Bool {
        let fileLike = typeIdentifiers.contains { identifier in
            guard let type = UTType(identifier) else { return false }
            return type.conforms(to: .fileURL) || type.conforms(to: .image) || type.conforms(to: .movie)
                || type.conforms(to: .pdf) || (type.conforms(to: .data) && !type.conforms(to: .plainText))
        }
        let named = suggestedName.map { !($0 as NSString).pathExtension.isEmpty } ?? false
        return fileLike || named
    }

    /// The first registered type that is data, for a file-representation load.
    static func dataType(_ typeIdentifiers: [String]) -> String? {
        typeIdentifiers.first { UTType($0)?.conforms(to: .data) ?? false }
    }

    /// How a dropped item is read, or nil when the chat cannot use it.
    enum Handler: Equatable {
        case fileURL
        case image
        case fileRepresentation(String)
    }

    static func handler(for provider: NSItemProvider) -> Handler? {
        let types = provider.registeredTypeIdentifiers
        let named = provider.suggestedName.map { !($0 as NSString).pathExtension.isEmpty } ?? false
        guard isFile(typeIdentifiers: types, suggestedName: nil) || named else { return nil }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { return .fileURL }
        if provider.canLoadObject(ofClass: UIImage.self) { return .image }
        return dataType(types).map { .fileRepresentation($0) }
    }
}

// MARK: - Markdown image gallery

/// Every inline image across the session's replies, for the paged gallery a
/// tapped markdown image opens.
enum MarkdownGalleryIndex {
    struct Reference: Equatable {
        let messageId: UUID
        let source: String
        let title: String
    }

    private static let pattern = try? NSRegularExpression(pattern: #"!\[([^\]]*)\]\(([^)\s]+)\)"#)

    /// `![alt](src)` occurrences in assistant text blocks, in order; video and
    /// audio sources are left out.
    static func references(in messages: [ChatMessage]) -> [Reference] {
        var found: [Reference] = []
        for message in messages where message.role == .assistant {
            for block in message.blocks {
                guard case .text = block.kind else { continue }
                let text = block.content as NSString
                pattern?.enumerateMatches(in: block.content, range: NSRange(location: 0, length: text.length)) { match, _, _ in
                    guard let match, match.numberOfRanges >= 3 else { return }
                    let source = text.substring(with: match.range(at: 2))
                    let alt = text.substring(with: match.range(at: 1))
                    let ext = (URL(string: source)?.pathExtension ?? (source as NSString).pathExtension).lowercased()
                    if senkoVideoExtensions.contains(ext) || senkoAudioExtensions.contains(ext) { return }
                    found.append(Reference(messageId: message.id, source: source,
                                           title: alt.isEmpty ? (source as NSString).lastPathComponent : alt))
                }
            }
        }
        return found
    }

    /// The tapped image's page: same message and source, else the first with
    /// that source, else the first page.
    static func startIndex(_ references: [Reference], messageId: UUID, source: String) -> Int {
        references.firstIndex { $0.messageId == messageId && $0.source == source }
            ?? references.firstIndex { $0.source == source }
            ?? 0
    }
}

// MARK: - Toolbar and layout

/// Codex Fast Mode applies to Responses-API requests to gpt models: any
/// `.openAIResponses` provider, or genuine Codex OAuth (OpenAI, OAuth, no
/// custom base URL).
enum FastModeEligibility {
    static func supports(providerType: ProviderType, credentialType: ProviderCredential,
                         customBaseURL: String?, modelId: String) -> Bool {
        guard modelId.lowercased().contains("gpt") else { return false }
        if providerType == .openAIResponses { return true }
        return providerType == .openAI && credentialType == .oauth && (customBaseURL?.isEmpty ?? true)
    }
}

/// Size-dependent pieces of the chat layout.
enum ChatLayoutRules {
    /// Readable column on regular width.
    static func maxContentWidth(regular: Bool) -> CGFloat? { regular ? 900 : nil }

    /// Senko Computer docks beside the chat only in a wide enough expanded window.
    static func canDockComputer(expanded: Bool, width: CGFloat) -> Bool { expanded && width >= 780 }

    static func dockedComputerWidth(_ available: CGFloat) -> CGFloat { min(520, available * 0.44) }

    /// The navigation title never gets wider than the window minus its chrome.
    static func titleWidthCap(windowWidth: CGFloat) -> CGFloat { max(120, windowWidth - 140) }

    /// The title's first line: the chat's own title, or "Senko" for a chat with none or with its lock up.
    static func titleText(sessionTitle: String?, locked: Bool) -> String {
        let title = sessionTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty || locked ? "Senko" : title
    }

    /// Ties a short last word (three characters or fewer, such as "+.") to the one before it, so it never wraps alone.
    static func keepingLastWordTogether(_ text: String) -> String {
        guard let space = text.lastIndex(of: " "), text[text.index(after: space)...].count <= 3 else { return text }
        return text.replacingCharacters(in: space...space, with: "\u{00A0}")
    }

    /// Room under the floating scroll buttons: the composer, plus the tool bar when shown.
    static func floatingButtonsInset(composerHeight: CGFloat, toolBarShown: Bool) -> CGFloat {
        composerHeight + (toolBarShown ? 80 : 12)
    }

    /// The download button sits above the (up to two) scroll buttons.
    static let downloadButtonLift: CGFloat = 92

    /// The text field's top padding tightens under attachment chips.
    static func fieldTopPadding(hasAttachments: Bool, loadingVideos: Int) -> CGFloat {
        !hasAttachments && loadingVideos == 0 ? 16 : 11
    }
}

/// The tool steps of the conversation, as the floating bar and the docked
/// computer list them.
enum ChatToolSteps {
    static func blocks(in messages: [ChatMessage]) -> [AssistantBlock] {
        messages.filter { $0.role == .assistant && !$0.isCompactedHistory }
            .flatMap { $0.blocks.filter { $0.toolStatus != nil } }
    }

    /// The floating bar shows while a turn runs (or the user drives the browser).
    static func showsFloatingBar(processing: Bool, takeover: Bool, messages: [ChatMessage]) -> Bool {
        (processing || takeover) && messages.contains {
            $0.role == .assistant && !$0.isCompactedHistory && $0.blocks.contains { $0.toolStatus != nil }
        }
    }
}

/// The loading dots on entering a session: a real session with nothing on
/// screen, before its first load has finished (or while one runs).
enum SessionEntryLoading {
    static func isShown(hasSessionId: Bool, messagesEmpty: Bool, hasCompletedInitialLoad: Bool, isLoadingSession: Bool) -> Bool {
        let enteringUnloaded = hasSessionId && messagesEmpty && !hasCompletedInitialLoad
        return (isLoadingSession || enteringUnloaded) && messagesEmpty
    }
}

/// The stored chat a chat view binds on appear: its own session, or for a
/// draft, the one its first send already stored (the view was rebuilt mid-turn
/// and found the running view model through its draft id). A fresh draft has
/// none, so it stays in draft mode. [T-ios-draft-rebuild]
enum ChatSessionBinding {
    static func stored(viewSessionId: String?, viewModelSessionId: String?) -> String? {
        viewSessionId ?? viewModelSessionId
    }
}
