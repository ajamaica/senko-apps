import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The whole chat screen (`AIChatView` in a NavigationStack, as ContentView
/// shows it) hosted in a window for its key states, with the accessibility
/// tree compared against transcripts recorded before the chat-core PR 8
/// rewrite. The view model comes from `ViewModelCache` (pre-created and
/// filled in, kernel marked booted) so the screen takes its cached-session
/// path; the session has no rows in the database.
///
/// Values that depend on the simulator's settings (the model name, the
/// assistant's name) are replaced by placeholders before comparison.
@MainActor
final class ChatScreenCharacterisationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var sessionIDs: [String] = []
    private var savedDefaults: [String: Any?] = [:]
    private var transcript = ""

    private static let pinnedDefaults = ["chat.autoFocusAfterReply": false as Any, "cloudSync.v2.enabled": false as Any,
                                         "toolPreviewEnabled": true as Any, "chat.composer.heightFraction": 0.0 as Any]

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        for (key, value) in Self.pinnedDefaults {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        VoiceModePreference.shared.isVoiceActive = false
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        for id in sessionIDs { ViewModelCache.shared.remove(sessionId: id) }
        for (key, value) in savedDefaults {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    // MARK: Fixtures

    private func viewModel() -> (String, AIChatViewModel) {
        let id = "chat8-\(UUID().uuidString)"
        sessionIDs.append(id)
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        vm.kernelStatus = .booted
        return (id, vm)
    }

    private static func conversation(turns: Int) -> [ChatMessage] {
        var out: [ChatMessage] = []
        for t in 0..<turns {
            out.append(ChatMessage(role: .user, content: "Question \(t): what should I pack for a weekend hike?"))
            out.append(ChatMessage(role: .assistant, content: "",
                                   blocks: [AssistantBlock(kind: .text, content: "Answer \(t). Bring water, layers and a map.")]))
        }
        return out
    }

    private func tool(_ command: String, _ status: ToolBlockStatus) -> AssistantBlock {
        AssistantBlock(kind: .shellTool(command: command), content: "building…", toolStatus: status, toolUseId: "tu-\(command)")
    }

    private func screen(_ id: String, wide: Bool) -> some View {
        NavigationStack { AIChatView(sessionId: id) }
            .environmentObject(ShareCoordinator.shared)
            .environment(\.horizontalSizeClass, wide ? .regular : .compact)
            .environment(\.windowSize, wide ? CGSize(width: 1180, height: 820) : CGSize(width: 390, height: 844))
    }

    /// Placeholders for values that come from the simulator's settings.
    private func redactor(_ id: String) -> (String) -> String {
        let model = SessionModelDisplay(store: ProviderConfigStore.shared, draftGroupId: nil).displayName(for: id)
        return { text in
            var out = ChatGolden.redactVolatile(text)
            if !model.isEmpty { out = out.replacingOccurrences(of: model, with: "<model>") }
            return out
        }
    }

    private func open(_ id: String, wide: Bool = false, settle: TimeInterval = 1.5) -> UIWindow {
        let size = wide ? CGSize(width: 1180, height: 820) : CGSize(width: 390, height: 844)
        return host.host(screen(id, wide: wide), width: size.width, height: size.height, settleFor: settle)
    }

    private func record(_ name: String, _ id: String, _ window: UIWindow, shoot: Bool = true) {
        transcript += "## \(name)\n" + host.dump(window, redact: redactor(id)) + "\n"
        if shoot { host.shoot("chat-\(name)", window) }
    }

    private func close(_ window: UIWindow) {
        window.rootViewController?.dismiss(animated: false)
        host.settle(window, 0.3)
        window.isHidden = true
    }

    private func flags(_ vm: AIChatViewModel) -> String {
        "processing=\(vm.isProcessing) input=\(ChatGolden.clip(vm.inputText)) attachments=\(vm.attachments.count)"
            + " error=\(vm.errorMessage != nil) slash=\(vm.showSlashMenu) mention=\(vm.showMentionMenu)\n"
    }

    private func check(_ name: String, _ expected: String) {
        let window = host.windows.first ?? UIWindow()
        let fingerprint = ChatScreenHost.fingerprint(window: window)
            + " voiceOut=\(VoiceOutputState.shared.isEnabled) providers=\(!ProviderConfigStore.shared.instances.isEmpty)"
        ChatGolden.check(name, transcript, expected, fingerprint: fingerprint, recorded: ChatScreenGoldens.chatFingerprint,
                         portable: .identifiers)
    }

    /// Every scroll view except the transcript, scrolled to its bottom.
    private static func scrollListsToEnd(in window: UIWindow) {
        func visit(_ view: UIView) {
            if let scroll = view as? UIScrollView, !(scroll is NoAnimationCollectionView), !(scroll is UITextView) {
                let bottom = scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom
                if bottom > 0 { scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false) }
            }
            view.subviews.forEach(visit)
        }
        visit(window)
    }

    private static func listCoordinator(in window: UIWindow) -> CollectionViewMessageListV3.Coordinator? {
        func find(_ view: UIView) -> NoAnimationCollectionView? {
            if let list = view as? NoAnimationCollectionView { return list }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(window)?.delegate as? CollectionViewMessageListV3.Coordinator
    }

    // MARK: Scenarios

    func testEmptyAndHistory() {
        let (emptyID, _) = viewModel()
        let empty = open(emptyID)
        record("empty", emptyID, empty)
        close(empty)
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 3)
        let window = open(id)
        record("history", id, window)
        transcript += flags(vm)
        check("chatBasics", ChatScreenGoldens.chatBasics)
    }

    func testStreamingToolRunningAndStop() {
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 2)
        let window = open(id)
        vm.isProcessing = true
        vm.messages.append(ChatMessage(role: .user, content: "Now build it"))
        let reply = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "Working on it")])
        vm.messages.append(reply)
        host.settle(window, 1.0)
        record("streaming", id, window)
        reply.blocks.append(tool("make", .running))
        reply.objectWillChange.send()
        vm.objectWillChange.send()
        host.settle(window, 1.2)
        record("tool-running", id, window)
        if let stop = host.node(id: "chat.composer.stop", in: window) {
            _ = stop.object.accessibilityActivate()
            host.settle(window, 1.0)
        } else {
            transcript += "no stop button\n"
        }
        transcript += "after stop: userDidCancel=\(vm.userDidCancel) " + flags(vm)
        record("after-stop", id, window, shoot: false)
        check("chatStreaming", ChatScreenGoldens.chatStreaming)
    }

    func testBannersAndOverlays() {
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 1)
        let window = open(id)
        vm.errorMessage = "The provider returned an error (429)."
        host.settle(window, 0.8)
        record("error-banner", id, window)
        host.activate("Dismiss error", in: window, settle: 0.6)
        transcript += "after dismiss: " + flags(vm)
        vm.transientNotice = "Older images were left out of this request."
        host.settle(window, 0.8)
        record("transient-notice", id, window)
        vm.transientNotice = nil
        vm.isSuspended = true
        host.settle(window, 0.8)
        record("suspended", id, window)
        vm.isSuspended = false
        vm.kernelStatus = .booting
        host.settle(window, 0.8)
        record("kernel-booting", id, window)
        vm.kernelStatus = .failed("Kernel boot failed: no space left")
        host.settle(window, 0.8)
        record("kernel-failed", id, window)
        vm.kernelStatus = .booted
        check("chatBanners", ChatScreenGoldens.chatBanners)
    }

    func testComposerStates() {
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 1)
        let window = open(id)
        vm.inputText = "Hello there"
        host.settle(window, 0.6)
        record("typed", id, window)
        let image = FileManager.default.temporaryDirectory.appendingPathComponent("chat8-attach.png")
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        try? UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40), format: format)
            .image { ctx in UIColor.systemOrange.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40)) }
            .pngData()?.write(to: image)
        vm.attachments = [InputAttachment(fileName: "photo.png", cacheURL: image, kind: .image),
                          InputAttachment(fileName: "report.pdf", cacheURL: image, kind: .document, loadState: .loading)]
        host.settle(window, 1.0)
        record("attachments-pending", id, window)
        vm.attachments = []
        vm.inputText = ""
        vm.editingMessageIndex = 0
        host.settle(window, 0.6)
        record("editing", id, window)
        vm.editingMessageIndex = nil
        vm.inputText = "/"
        host.settle(window, 0.8)
        record("slash-menu", id, window)
        transcript += flags(vm)
        vm.inputText = ""
        host.settle(window, 0.6)
        record("composer-cleared", id, window, shoot: false)
        try? FileManager.default.removeItem(at: image)
        check("chatComposer", ChatScreenGoldens.chatComposer)
    }

    func testOptionsAttachmentSheetAndAlerts() {
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 1)
        let window = open(id)
        host.activate("More options", in: window, settle: 1.2)
        record("options-sheet", id, window)
        window.rootViewController?.dismiss(animated: false)
        host.settle(window, 0.8)
        if let attach = host.node(id: "chat.composer.attach", in: window) {
            _ = attach.object.accessibilityActivate()
            host.settle(window, 1.2)
        }
        record("attachment-sheet", id, window)
        window.rootViewController?.dismiss(animated: false)
        host.settle(window, 0.8)
        vm.clearChatConfirmRequested = true
        host.settle(window, 1.0)
        transcript += "clear request consumed: \(!vm.clearChatConfirmRequested)\n"
        record("clear-alert", id, window)
        window.rootViewController?.dismiss(animated: false)
        host.settle(window, 0.8)
        vm.showCompactBeforeSendPrompt = true
        host.settle(window, 1.0)
        record("compact-alert", id, window)
        window.rootViewController?.dismiss(animated: false)
        vm.showCompactBeforeSendPrompt = false
        host.settle(window, 0.6)
        check("chatSheets", ChatScreenGoldens.chatSheets)
    }

    func testWideLayoutAndDockedComputer() {
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 2)
        let window = open(id, wide: true)
        record("wide-history", id, window)
        vm.isProcessing = true
        let reply = ChatMessage(role: .assistant, content: "", blocks: [AssistantBlock(kind: .text, content: "Running the build"),
                                                                       tool("make", .running)])
        vm.messages.append(reply)
        host.settle(window, 1.2)
        record("wide-tool-running", id, window)
        // A tool capsule tap reaches the chat through the list coordinator's
        // `openComputer` (the chat's environment closure); wide windows dock it.
        if let coordinator = Self.listCoordinator(in: window), let open = coordinator.openComputer,
           let step = reply.blocks.last {
            open(step.id)
            host.settle(window, 1.2)
            record("wide-docked-computer", id, window)
            transcript += "docked pane: \(host.node(id: "Senko Computer pane", in: window) != nil)\n"
            host.activate("Close Senko Computer", in: window, settle: 1.0)
            transcript += "docked pane after close: \(host.node(id: "Senko Computer pane", in: window) != nil)\n"
        } else {
            transcript += "no computer opener\n"
        }
        vm.isProcessing = false
        check("chatWide", ChatScreenGoldens.chatWide)
    }

    func testOptionsPagesTokenUsageAndCompactSummary() {
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 1)
        let window = open(id)
        host.activate("More options", in: window, settle: 1.2)
        // On a short screen the row is below the fold, and the lazy list hasn't made it yet.
        if host.node("Chat details", in: window) == nil {
            Self.scrollListsToEnd(in: window)
            host.settle(window, 0.8)
        }
        host.activate("Chat details", in: window, settle: 1.0)
        record("options-chat-details", id, window)
        // The row closes the options sheet; the usage sheet opens once it is gone.
        host.activate("Usage", in: window, settle: 2.0)
        record("token-usage", id, window)
        window.rootViewController?.dismiss(animated: false)
        host.settle(window, 0.8)
        host.activate("More options", in: window, settle: 1.2)
        // Scroll the options list to its end so the rows below the fold exist.
        Self.scrollListsToEnd(in: window)
        host.settle(window, 0.8)
        host.activate("Advanced", in: window, settle: 1.0)
        record("options-advanced", id, window)
        window.rootViewController?.dismiss(animated: false)
        host.settle(window, 0.8)
        close(window)
        let summary = host.host(CompactSummarySheet(summary: "Earlier: packing list for a weekend hike, two turns.", onRevert: {}),
                                width: 390, height: 844, settleFor: 1.0)
        record("compact-summary", id, summary)
        host.activate("Revert Compact", in: summary, settle: 1.0)
        record("compact-revert-alert", id, summary)
        check("chatOptionsPages", ChatScreenGoldens.chatOptionsPages)
    }

    /// [pinned, not fixed] A transient notice clears itself 4 s after it
    /// appears — but only the one that appeared: a second notice replacing it
    /// while shown keeps the banner (and its timer) and so never clears.
    /// Fixed after the rewrite (known bug 1 of chat-screens-holes.md): a notice that replaces another gets its
    /// own 4 s and then goes.
    func testReplacedTransientNoticeIsClearedAfterItsOwnFourSeconds() {
        // The same timeline on a shorter lifetime; the 4 s itself is pinned by ChatScreensHolesTests' H33.
        let fullLifetime = ChatTransientNote.lifetimeMilliseconds
        ChatTransientNote.lifetimeMilliseconds = 1500
        defer { ChatTransientNote.lifetimeMilliseconds = fullLifetime }
        let (id, vm) = viewModel()
        vm.messages = Self.conversation(turns: 1)
        let window = open(id)
        vm.transientNotice = "first"
        host.settle(window, 0.75)
        vm.transientNotice = "second"
        host.settle(window, 1.0)
        XCTAssertEqual(vm.transientNotice, "second", "the first notice's timer does not take the second one away")
        settle(window, upTo: 10) { vm.transientNotice == nil }
        XCTAssertNil(vm.transientNotice, "the second notice goes one lifetime after it appeared")
        vm.transientNotice = nil
        host.settle(window, 0.3)
        vm.transientNotice = "alone"
        settle(window, upTo: 10) { vm.transientNotice == nil }
        XCTAssertNil(vm.transientNotice)
    }

    /// Runs the window until `done` holds, or `seconds` pass.
    private func settle(_ window: UIWindow, upTo seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { host.settle(window, 0.05) }
    }
}
