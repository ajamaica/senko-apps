import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The holes of `docs/cleanroom/ios/chat-screens-holes.md` that a test can see: computed values, hosted views'
/// accessibility elements and their frames, and what the screen does around them. Each test names its hole.
///
/// The whole-screen suites (`ChatScreenCharacterisationTests`, `ChatComposerScreenCharacterizationTests`) cover the
/// rest of what is observable; the spec lists what no test reaches.
///
/// Device-dependent like those suites: a 390×844 window on the iPhone Duo simulator (iOS 27.1, en).
@MainActor
final class ChatScreensHolesTests: XCTestCase {
    private var host: ChatScreenHost!
    private var sessionIDs: [String] = []
    private var savedDefaults: [String: Any?] = [:]
    private var savedPasteboard: [[String: Any]] = []
    private var savedTransfer: ViewModelCache.PendingTransfer?
    private var scratch: [URL] = []

    private static let pinnedDefaults: [String: Any] = [
        "chat.autoFocusAfterReply": false, "cloudSync.v2.enabled": false,
        "toolPreviewEnabled": true, "chat.composer.heightFraction": 0.0, "returnKeyBehavior": 0,
    ]

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        for (key, value) in Self.pinnedDefaults {
            savedDefaults[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        savedPasteboard = UIPasteboard.general.items
        savedTransfer = ViewModelCache.pendingTransfer
        ViewModelCache.pendingTransfer = nil
        VoiceModePreference.shared.isVoiceActive = false
        SenkoOpenURLBroker.shared.consume()
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        for id in sessionIDs { ViewModelCache.shared.remove(sessionId: id) }
        sessionIDs = []
        for (key, value) in savedDefaults {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UIPasteboard.general.items = savedPasteboard
        ViewModelCache.pendingTransfer = savedTransfer
        SenkoOpenURLBroker.shared.consume()
        for url in scratch { try? FileManager.default.removeItem(at: url) }
        scratch = []
    }

    // MARK: Harness

    private func viewModel() -> (String, AIChatViewModel) {
        let id = "holes-\(UUID().uuidString)"
        sessionIDs.append(id)
        let vm = ViewModelCache.shared.getOrCreate(for: id).vm
        vm.kernelStatus = .booted
        return (id, vm)
    }

    private func openChat(_ id: String, settle: TimeInterval = 1.5) -> UIWindow {
        host.host(NavigationStack { AIChatView(sessionId: id) }
            .environmentObject(ShareCoordinator.shared)
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.windowSize, CGSize(width: 390, height: 844)),
            width: 390, height: 844, settleFor: settle)
    }

    private func field(_ root: UIView) -> PastableUITextView? {
        (root as? PastableUITextView) ?? root.subviews.lazy.compactMap(field).first
    }

    private func key(_ field: PastableUITextView, _ input: String, _ window: UIWindow, line: UInt = #line) {
        guard let command = field.keyCommands?.first(where: { $0.input == input && $0.modifierFlags == [] }),
              let action = command.action else {
            return XCTFail("no key command for \(input.debugDescription)", line: line)
        }
        field.perform(action, with: command)
        host.settle(window, 0.4)
    }

    private func labels(_ window: UIWindow) -> [String] {
        _ = host.dump(window)   // SwiftUI fills its nodes in after a first walk
        return host.nodes(in: window).map(\.label)
    }

    private func identifiers(_ window: UIWindow) -> Set<String> {
        _ = host.dump(window)
        return Set(host.nodes(in: window).map(\.identifier))
    }

    private func scratchFile(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("holes-\(UUID().uuidString)-\(name)")
        try Data("{}".utf8).write(to: url)
        scratch.append(url)
        return url
    }

    // MARK: AIChatView

    /// Hole 5: the loading card carries its identifier while an empty session loads, and leaves with the load.
    func testH5_TheLoadingCardIsIdentifiedWhileAnEmptySessionLoads() {
        let (id, vm) = viewModel()
        vm.isLoadingSession = true
        let window = openChat(id, settle: 0.5)
        XCTAssertTrue(identifiers(window).contains("sessionLoadingCard"))
        vm.messages = [ChatMessage(role: .user, content: "Hello")]
        vm.isLoadingSession = false
        host.settle(window, 0.8)
        XCTAssertFalse(identifiers(window).contains("sessionLoadingCard"))
    }

    /// Holes 6 and 7: with the file menu open the arrows belong to the menu; Tab inserts the committed file when
    /// there is one and is left to the field when there is none.
    func testH6_H7_TheFileMenuTakesArrowsAndTab() throws {
        let (id, vm) = viewModel()
        let window = openChat(id)
        let view = try XCTUnwrap(field(window))
        view.insertText("one\ntwo @")
        host.settle(window, 0.6)
        XCTAssertTrue(vm.showMentionMenu)
        let caret = view.selectedRange
        let count = vm.filteredMentionEntries.count
        let before = vm.mentionSelectedIndex

        key(view, UIKeyCommand.inputUpArrow, window)
        XCTAssertEqual(view.selectedRange, caret, "the menu consumed the arrow, rows or not")
        XCTAssertEqual(vm.mentionSelectedIndex, MenuCursor.up(from: before, count: count))
        key(view, UIKeyCommand.inputDownArrow, window)
        XCTAssertEqual(view.selectedRange, caret)
        XCTAssertEqual(vm.mentionSelectedIndex, MenuCursor.down(from: MenuCursor.up(from: before, count: count), count: count))

        key(view, "\t", window)
        if count > 0 {
            XCTAssertFalse(view.text.contains("\t"), "the menu consumed Tab")
            XCTAssertFalse(vm.showMentionMenu)
            XCTAssertTrue(vm.inputText.hasPrefix("one\ntwo @/"), vm.inputText)
        } else {
            XCTAssertTrue(view.text.contains("\t"), "nothing to commit: Tab goes to the field")
        }
    }

    /// Holes 15 and 16: a transfer addressed to this chat lands in its composer, leaves the stash, and focuses the
    /// field once settled.
    func testH15_H16_ATransferForThisChatIsTakenAndFocusesTheField() throws {
        let (id, vm) = viewModel()
        ViewModelCache.pendingTransfer = .init(targetId: id, inputText: "moved here", attachments: [], source: "holes-source")
        let window = openChat(id)
        let view = try XCTUnwrap(field(window))
        XCTAssertNil(ViewModelCache.pendingTransfer)
        XCTAssertEqual(vm.inputText, "moved here")
        XCTAssertEqual(vm.sessionSource, "holes-source")
        XCTAssertTrue(view.isFirstResponder, "0.6 s after the transfer the field takes focus")
    }

    /// Hole 15: a fresh transfer for another chat is left for that chat, and nothing here changes.
    func testH15_AFreshTransferForAnotherChatIsLeftAlone() throws {
        let (id, vm) = viewModel()
        ViewModelCache.pendingTransfer = .init(targetId: "holes-someone-else", inputText: "not yours", attachments: [])
        let window = openChat(id)
        let view = try XCTUnwrap(field(window))
        XCTAssertEqual(ViewModelCache.pendingTransfer?.targetId, "holes-someone-else")
        XCTAssertEqual(vm.inputText, "")
        XCTAssertFalse(view.isFirstResponder)
    }

    /// Hole 21: the edit strip's button, by its label.
    func testH21_ExitEditModeIsALabelledButtonThatEndsTheEdit() {
        let (id, vm) = viewModel()
        vm.messages = [ChatMessage(role: .user, content: "First question")]
        let window = openChat(id)
        vm.editingMessageIndex = 0
        host.settle(window, 0.6)
        _ = host.dump(window)
        let node = host.node("Exit Edit Mode", in: window)
        XCTAssertEqual(node?.traits.contains(.button), true)
        _ = node?.object.accessibilityActivate()
        host.settle(window, 0.5)
        XCTAssertNil(vm.editingMessageIndex)
    }

    // MARK: Composer bar

    /// Hole 23: the strip above the composer while the chat waits for a slot.
    func testH23_TheSuspendedStripSaysItIsWaiting() {
        let (id, vm) = viewModel()
        let window = openChat(id)
        XCTAssertFalse(labels(window).contains("Waiting for other tasks to complete..."))
        vm.isSuspended = true
        host.settle(window, 0.8)
        XCTAssertTrue(labels(window).contains("Waiting for other tasks to complete..."))
    }

    // MARK: Popups

    private func popup(slash: ComposerPopupContent.Slash? = nil, mention: ComposerPopupContent.Mention? = nil) -> UIWindow {
        let content = ComposerPopupContent(slash: slash, mention: mention, slashShown: slash != nil, mentionShown: mention != nil)
        return host.host(ComposerPopupOverlay(content: content, maxContentWidth: nil, onCommand: { _ in },
                                              onSetThinkingLevel: { _ in }, onToggleThinking: {}, onMention: { _ in }),
                         width: 390, height: 844, settleFor: 0.8)
    }

    /// Holes 24 and 25: the memory row says in words whether memory is on; a plain row shows no status.
    func testH24_H25_TheMemoryRowNamesItsState() {
        let commands = [AIChatViewModel.SlashCommand(id: "memory", icon: "brain", title: "Memory", subtitle: "Remember things"),
                        AIChatViewModel.SlashCommand(id: "clear", icon: "trash", title: "Clear", subtitle: "Start over")]
        func window(_ enabled: Bool) -> UIWindow {
            popup(slash: .init(commands: commands, selected: -1, memoryEnabled: enabled, thinkingLevel: .off,
                               thinkingSupported: true, thinkingLevels: ThinkingLevel.allCases))
        }
        let on = labels(window(true))
        XCTAssertTrue(on.contains { $0.contains("Memory on") }, "\(on)")
        XCTAssertFalse(on.contains { $0.contains("Memory off") })
        let off = labels(window(false))
        XCTAssertTrue(off.contains { $0.contains("Memory off") }, "\(off)")
        XCTAssertFalse(off.contains { $0.contains("Memory on") })
    }

    /// Holes 26 and 27: a file row shows the name, the path under the home folder and where it lives (a mount's
    /// own name before the scope's); the scanning line shows under the rows only while scanning.
    func testH26_H27_FileRowsShowNamePathAndPlace() {
        let rows = [
            FileMentionEntry(linuxPath: "/var/senko/workspace/notes/plan.md", scope: .workspace, mountName: nil,
                             modifiedAt: Date(timeIntervalSince1970: 0), isDirectory: false),
            FileMentionEntry(linuxPath: "/var/senko/mounts/Drive/budget.csv", scope: .mount, mountName: "Drive",
                             modifiedAt: Date(timeIntervalSince1970: 0), isDirectory: false),
        ]
        let scanning = labels(popup(mention: .init(rows: rows, selected: 0, filter: "", scanning: true))).joined(separator: "|")
        for expected in ["plan.md", "workspace/notes/plan.md", "workspace", "budget.csv", "mounts/Drive/budget.csv", "Drive",
                         "Scanning more locations…"] {
            XCTAssertTrue(scanning.contains(expected), "\(expected) in \(scanning)")
        }
        let idle = labels(popup(mention: .init(rows: rows, selected: 0, filter: "", scanning: false))).joined(separator: "|")
        XCTAssertFalse(idle.contains("Scanning more locations…"))
    }

    // MARK: Chrome

    /// Holes 30 and 31: the boot cover says it is booting, or shows the reason it failed; otherwise nothing.
    func testH30_H31_TheKernelCoverSaysWhatIsHappening() {
        XCTAssertTrue(labels(host.host(KernelBootOverlay(status: .booting))).contains("Booting Kernel"))
        let failed = labels(host.host(KernelBootOverlay(status: .failed("No space left"))))
        XCTAssertTrue(failed.contains("No space left"))
        XCTAssertFalse(failed.contains("Booting Kernel"))
        let booted = labels(host.host(KernelBootOverlay(status: .booted)))
        XCTAssertFalse(booted.contains("Booting Kernel"))
    }

    /// Hole 32: the banner's close button has a spoken name and runs the dismissal.
    func testH32_TheErrorBannerHasANamedDismissButton() {
        var dismissed = 0
        let window = host.host(chatErrorBanner(message: "Rate limited (429)", onDismiss: { dismissed += 1 }))
        _ = host.dump(window)
        XCTAssertTrue(host.nodes(in: window).contains { $0.label.contains("Rate limited (429)") })
        let button = host.node("Dismiss error", in: window)
        XCTAssertEqual(button?.traits.contains(.button), true)
        _ = button?.object.accessibilityActivate()
        host.settle(window, 0.3)
        XCTAssertEqual(dismissed, 1)
    }

    /// Hole 33: a notice shows as a passing note and asks to be cleared once, 4 s after it appears, naming the text it
    /// showed.
    func testH33_ANoticeExpiresFourSecondsAfterItAppears() {
        var expired: [String] = []
        let window = host.host(Color.clear.frame(width: 10, height: 10)
            .modifier(ChatTransientNote(notice: "Images were left out", onExpire: { expired.append($0) })), settleFor: 0.4)
        _ = window
        XCTAssertEqual(SenkoPassingNote.currentText, "Images were left out")
        host.settle(window, 3.0)
        XCTAssertEqual(expired, [], "not before 4 s")
        host.settle(window, 1.4)
        XCTAssertEqual(expired, ["Images were left out"])
    }

    // MARK: Prompts

    /// Hole 35: the sync note shows the text it is given, nothing without one, and never takes away another note.
    func testH35_TheToastShowsItsText() {
        let (_, vm) = viewModel()
        func window(_ toast: String?) -> UIWindow {
            host.host(Color.clear.modifier(ChatPromptsModifier(vm: vm, sheets: .constant(ChatPresentation()), toast: toast,
                                                               onTitleSaved: { _, _, _ in }, onForcePull: {},
                                                               importProvider: { _ in nil }, onNewChat: {})))
        }
        _ = window("Pulling from the cloud")
        XCTAssertEqual(SenkoPassingNote.currentText, "Pulling from the cloud", "shown as a passing note")
        let unrelated = SenkoPassingNote.show("Table copied", systemImage: "checkmark.circle.fill", duration: nil)
        _ = window(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(SenkoPassingNote.currentText, "Table copied", "no note without a text, and a note it did not show stays")
        if let unrelated { SenkoPassingNote.dismiss(unrelated) }
    }

    // MARK: Session sheets

    /// Hole 37: short token counts at every edge of the rule.
    func testH37_ShortTokenCountsAtTheirEdges() {
        XCTAssertEqual(TokenCount.short(0), "0")
        XCTAssertEqual(TokenCount.short(999), "999")
        XCTAssertEqual(TokenCount.short(1_000), "1.0K")
        XCTAssertEqual(TokenCount.short(1_549), "1.5K")
        // Fixed after the rewrite (known bug 3): a count that rounds up to a thousand thousands is a million,
        // and a negative count is scaled like a positive one.
        XCTAssertEqual(TokenCount.short(999_949), "999.9K")
        XCTAssertEqual(TokenCount.short(999_950), "1.0M")
        XCTAssertEqual(TokenCount.short(999_999), "1.0M")
        XCTAssertEqual(TokenCount.short(1_000_000), "1.0M")
        XCTAssertEqual(TokenCount.short(12_340_000), "12.3M")
        XCTAssertEqual(TokenCount.short(-999), "-999")
        XCTAssertEqual(TokenCount.short(-1_500), "-1.5K")
        XCTAssertEqual(TokenCount.short(-2_500_000), "-2.5M")
    }

    /// Holes 38 and 39: the summary sheet's revert row, its close button, and its copy button, which puts the
    /// summary on the pasteboard and shows a check mark for 1.5 s. (Where the two bar buttons sit is the
    /// system's choice: on the iPhone Duo both go to the side rail.)
    func testH38_H39_TheSummarySheetCopiesAndConfirms() {
        let summary = "Earlier: a packing list. \(UUID().uuidString)"
        let window = host.host(CompactSummarySheet(summary: summary, onRevert: {}), settleFor: 1.0)
        _ = host.dump(window)
        XCTAssertEqual(host.node("Revert Compact", in: window)?.traits.contains(.button), true)
        XCTAssertTrue(host.nodes(in: window).contains { $0.label == "Compact Summary" && $0.traits.contains(.header) })
        let close = host.node(id: "xmark.circle.fill", in: window)
        let copy = host.node(id: "doc.on.doc.fill", in: window)
        XCTAssertEqual(close?.traits.contains(.button), true)
        XCTAssertEqual(copy?.traits.contains(.button), true)
        _ = copy?.object.accessibilityActivate()
        host.settle(window, 0.5)
        XCTAssertEqual(UIPasteboard.general.string, summary)
        var ids = identifiers(window)
        XCTAssertTrue(ids.contains("checkmark.circle.fill"))
        XCTAssertFalse(ids.contains("doc.on.doc.fill"))
        host.settle(window, 1.4)
        ids = identifiers(window)
        XCTAssertTrue(ids.contains("doc.on.doc.fill"), "back after 1.5 s")
        XCTAssertFalse(ids.contains("checkmark.circle.fill"))
    }

    /// Fixed after the rewrite (known bug 2): a second copy within 1.5 s keeps its check mark for its own 1.5 s.
    func testH39_ASecondCopyKeepsItsCheckMarkForItsOwnTime() {
        let window = host.host(CompactSummarySheet(summary: "Made-up summary.", onRevert: nil), settleFor: 1.0)
        _ = host.dump(window)
        _ = host.node(id: "doc.on.doc.fill", in: window)?.object.accessibilityActivate()
        host.settle(window, 1.0)
        _ = host.dump(window)
        let again = host.node(id: "checkmark.circle.fill", in: window)
        XCTAssertNotNil(again, "precondition: the first check mark shows")
        _ = again?.object.accessibilityActivate()
        host.settle(window, 0.9)
        XCTAssertTrue(identifiers(window).contains("checkmark.circle.fill"), "the first tap's timer leaves the second alone")
        host.settle(window, 1.0)
        XCTAssertTrue(identifiers(window).contains("doc.on.doc.fill"), "gone 1.5 s after the second tap")
    }

    /// How many pixels inside `frame` are clearly red (the tint these tests give the sheet).
    private func redPixels(in frame: CGRect, of window: UIWindow) -> Int {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        guard let cg = image.cgImage else { return -1 }
        let width = cg.width, height = cg.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var count = 0
        for y in max(0, Int(frame.minY))..<min(height, Int(frame.maxY)) {
            for x in max(0, Int(frame.minX))..<min(width, Int(frame.maxX)) {
                let i = (y * width + x) * 4
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                if r > 150, r - g > 70, r - b > 70 { count += 1 }
            }
        }
        return count
    }

    /// Hole 39: the copy glyph is drawn in the fixed secondary colour, so it stays grey whatever tint the bar's
    /// buttons take; the close glyph beside it is the one that follows the tint.
    func testH39_TheCopyGlyphDoesNotFollowTheTint() throws {
        let window = host.host(CompactSummarySheet(summary: "Earlier: a packing list.", onRevert: nil).tint(.red),
                               settleFor: 1.0)
        _ = host.dump(window)
        let copy = try XCTUnwrap(host.node(id: "doc.on.doc.fill", in: window))
        let close = try XCTUnwrap(host.node(id: "xmark.circle.fill", in: window))
        try XCTSkipIf(redPixels(in: close.frame, of: window) < 8, "this system does not tint bar buttons, so nothing to tell apart")
        XCTAssertLessThan(redPixels(in: copy.frame, of: window), 8, "grey, not the tint")
    }

    private final class ImportBox: ObservableObject {
        @Published var pending: ProviderImportCandidate?
        @Published var result: String?
        var label: String?
        var imported: [String] = []
        var attached: [URL] = []
    }

    private struct ImportHost: View {
        @ObservedObject var box: ImportBox
        var body: some View {
            Color.clear.modifier(ProviderImportPromptModifier(pending: $box.pending, result: $box.result,
                                                              onImport: { box.imported.append($0); return box.label },
                                                              onAttach: { box.attached.append($0) }))
        }
    }

    private func importSheet(label: String?) throws -> (ImportBox, URL, UIWindow) {
        let box = ImportBox()
        box.label = label
        let file = try scratchFile("provider.json")
        let window = host.host(ImportHost(box: box), settleFor: 0.4)
        box.pending = ProviderImportCandidate(json: "{\"name\":\"holes\"}", fileURL: file)
        host.settle(window, 1.2)
        _ = host.dump(window)
        return (box, file, window)
    }

    /// Holes 40 and 41: the import sheet's words and buttons; importing reports the new provider by name, closes
    /// the sheet and deletes the temporary copy.
    func testH40_H41_ImportingAProviderReportsItsNameAndDeletesTheCopy() throws {
        let (box, file, window) = try importSheet(label: "Work key")
        let shown = labels(window)
        XCTAssertTrue(shown.contains("Provider Configuration Detected"), "\(shown)")
        XCTAssertTrue(shown.contains { $0.hasPrefix("This JSON file looks like an exported provider configuration.") })
        for button in ["Import as Provider", "Add as Chat Attachment", "Cancel"] {
            XCTAssertEqual(host.node(button, in: window)?.traits.contains(.button), true, button)
        }
        host.activate("Import as Provider", in: window, settle: 0.8)
        XCTAssertEqual(box.imported, ["{\"name\":\"holes\"}"])
        XCTAssertNil(box.pending)
        XCTAssertEqual(box.result, "Imported provider \"Work key\".")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(box.attached, [])
    }

    /// Hole 40: a refused import says so, and the copy is deleted all the same.
    func testH40_ARefusedImportSaysSoAndStillDeletesTheCopy() throws {
        let (box, file, window) = try importSheet(label: nil)
        host.activate("Import as Provider", in: window, settle: 0.8)
        XCTAssertEqual(box.imported.count, 1)
        XCTAssertNil(box.pending)
        XCTAssertEqual(box.result, "Could not import this provider configuration.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: Toolbar

    private final class BarModel: ObservableObject {
        @Published var messagesEmpty = true
        @Published var tick = 0
        var tapped = 0
    }

    private struct BarHost: View {
        @ObservedObject var model: BarModel

        private var key: ChatToolbarKey {
            let title = NavTitleKey(sessionTitle: nil, canEditTitle: false, soulName: "Senko", spokenRepliesEnabled: false,
                                    modelName: "m", isGroupBound: false, showFastBolt: false, resolvedText: nil,
                                    hasBinding: false, hasProviders: true, showThinkingBadge: false, thinkingLevelName: "",
                                    fallbackTrigger: 0, fallbackPulse: 1, titleLocked: false, isProactive: false)
            return ChatToolbarKey(navTitle: title, canMoveDraft: false, messagesEmpty: model.messagesEmpty, hasSession: true,
                                  isForcePulling: false, iCloudSyncEnabled: false, memoryEnabled: false, speakEnabled: false,
                                  showEnhancedCacheToggle: false, enhancedCacheEnabled: false, showFastModeToggle: false,
                                  fastModeEnabled: false)
        }

        var body: some View {
            NavigationStack {
                Text("pass \(model.tick)")
                    .navigationBarTitleDisplayMode(.inline)
                    .background(
                        ChatToolbarHost(key: key, title: { Text("Bar title \(model.tick)") },
                                        trailing: { Button("Bar action") { model.tapped += 1 } })
                            .equatable()
                    )
            }
        }
    }

    /// Hole 42: the host puts its title and its trailing content in the navigation bar, and a new key rebuilds
    /// them from the parent's current state.
    func testH42_TheToolbarHostFillsTheBarAndFollowsItsKey() {
        let model = BarModel()
        let window = host.host(BarHost(model: model), settleFor: 1.0)
        let shown = labels(window)
        XCTAssertTrue(shown.contains("Bar title 0"), "\(shown)")
        XCTAssertTrue(shown.contains("pass 0"))
        XCTAssertEqual(shown.filter { $0 == "Bar action" }.count, 1, "one trailing item")
        let action = host.node("Bar action", in: window)
        XCTAssertEqual(action?.traits.contains(.button), true)
        _ = action?.object.accessibilityActivate()
        host.settle(window, 0.3)
        XCTAssertEqual(model.tapped, 1)
        if let title = host.node("Bar title 0", in: window) {
            XCTAssertLessThan(title.frame.midY, 120, "the title is in the bar")
        }

        model.tick = 1
        model.messagesEmpty = false
        host.settle(window, 0.6)
        let later = labels(window)
        XCTAssertTrue(later.contains("Bar title 1"), "\(later)")
        XCTAssertFalse(later.contains("Bar title 0"))
        XCTAssertEqual(later.filter { $0 == "Bar action" }.count, 1)
    }

    // MARK: Composer parts

    private func tileFrame(_ content: ComposerAttachmentTile.Content) -> CGRect? {
        let window = host.host(ComposerAttachmentTile(content: content, removeLabel: Text("Remove"), id: "holes.tile",
                                                      removeID: "holes.tile.remove", label: Text("Tile"), onRemove: {}))
        _ = host.dump(window)
        return host.node(id: "holes.tile", in: window)?.frame
    }

    private func picture(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.systemOrange.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Holes 46 and 47: picture tiles and file tiles are 64-point squares; a picture fills its square rather
    /// than fitting inside it (a wide one keeps the square's height and overflows sideways under the clip).
    func testH46_H47_TilesAreSixtyFourPointSquares() {
        let small = picture(CGSize(width: 40, height: 40))
        for content in [ComposerAttachmentTile.Content.image(small, isVideo: false), .image(small, isVideo: true),
                        .file(name: "a-very-long-quarterly-report-name-2026.pdf", systemImage: "doc")] {
            let frame = tileFrame(content)
            XCTAssertEqual(frame?.width ?? 0, 64, accuracy: 0.5)
            XCTAssertEqual(frame?.height ?? 0, 64, accuracy: 0.5)
        }
        let wide = tileFrame(.image(picture(CGSize(width: 300, height: 90)), isVideo: false))
        XCTAssertEqual(wide?.height ?? 0, 64, accuracy: 0.5, "filled, not fitted")
        XCTAssertGreaterThan(wide?.width ?? 0, 64)
    }

    // MARK: Tool bar, cards and sheet

    private func shell(_ command: String, _ status: ToolBlockStatus) -> AssistantBlock {
        AssistantBlock(kind: .shellTool(command: command), content: "line one\nline two", toolStatus: status,
                       toolUseId: "tu-\(command)")
    }

    /// Hole 48: the bar shows the shown step's title on one line, however long, and the pager when there is
    /// more than one step.
    func testH48_TheBarShowsTheShownStepsTitleOnOneLine() {
        let long = String(repeating: "swift test --filter Something ", count: 8)
        let blocks = [shell("make", .success), shell(long, .running)]
        let window = host.host(FloatingToolBar(toolBlocks: blocks), settleFor: 0.8)
        _ = host.dump(window)
        let shown = blocks[ToolBarSelection.displayedIndex(selected: nil, blocks: blocks)]
        let title = host.node(ToolKindLabels.barTitle(shown), in: window)
        XCTAssertNotNil(title, "\(host.nodes(in: window).map(\.label))")
        XCTAssertLessThanOrEqual(title?.frame.height ?? 99, 24, "one line")
        XCTAssertLessThan(title?.frame.maxX ?? 999, 390, "cut at the tail, inside the bar")
        let index = ToolBarSelection.displayedIndex(selected: nil, blocks: blocks)
        XCTAssertNotNil(host.node("\(index + 1)/2", in: window), "the pager")

        let single = host.host(FloatingToolBar(toolBlocks: [shell("make", .running)]), settleFor: 0.8)
        _ = host.dump(single)
        XCTAssertNil(host.node("1/1", in: single), "no pager for one step")
    }

    /// Holes 52 and 53: a command heading starts 14 points in from the leading edge; a caption sits in the middle.
    func testH52_H53_HeadingLeadsAndCaptionIsCentred() {
        let window = host.host(VStack(spacing: 0) {
            ToolCommandHeading(command: "ls -la")
            ToolContentCaption(text: "Output")
            Spacer()
        })
        _ = host.dump(window)
        let heading = host.node("$ ls -la", in: window)
        let caption = host.node("Output", in: window)
        // The Duo's side rail narrows the safe area, so the edges come from the window.
        let leading = window.safeAreaInsets.left, trailing = window.bounds.width - window.safeAreaInsets.right
        XCTAssertEqual(heading?.frame.minX ?? -1, leading + 14, accuracy: 0.6)
        XCTAssertEqual(caption?.frame.midX ?? -1, (leading + trailing) / 2, accuracy: 1)
        if let heading, let caption {
            // 14 above the heading's text sits outside this pair; 16 above the caption and nothing below the heading.
            XCTAssertEqual(caption.frame.minY - heading.frame.maxY, 16, accuracy: 0.6)
        }
    }

    /// Hole 55: the two things the sheet can present over itself never share an identity, and the same link is
    /// the same sheet.
    func testH55_SecondarySheetIdentities() throws {
        let a = try XCTUnwrap(URL(string: "https://example.com/a"))
        let b = try XCTUnwrap(URL(string: "https://example.com/b"))
        typealias Sheet = ToolLiveSheet.ActiveSecondarySheet
        XCTAssertEqual(Sheet.takeoverBrowser.id, Sheet.takeoverBrowser.id)
        XCTAssertEqual(Sheet.linkPreview(a).id, Sheet.linkPreview(a).id)
        XCTAssertNotEqual(Sheet.linkPreview(a).id, Sheet.linkPreview(b).id)
        XCTAssertNotEqual(Sheet.linkPreview(a).id, Sheet.takeoverBrowser.id)
        XCTAssertTrue(Sheet.linkPreview(a).id.contains(a.absoluteString))
    }

    /// Hole 56: while the sheet is up it shows web links a tool offers, and only those; one offered before it
    /// appeared is not replayed.
    func testH56_TheSheetShowsOfferedWebLinksOnly() throws {
        let broker = SenkoOpenURLBroker.shared
        let early = try XCTUnwrap(URL(string: "about:blank#early"))
        broker.offer(early)
        let window = host.host(ToolLiveSheet(toolBlocks: [shell("make", .success)], initialIdx: 0, browserPool: nil),
                               settleFor: 0.8)
        XCTAssertEqual(broker.pendingURL, early, "an older offer is not taken on appearing")
        broker.consume()

        let preview = try XCTUnwrap(URL(string: "senko://preview/file"))
        broker.offer(preview)
        host.settle(window, 0.5)
        XCTAssertEqual(broker.pendingURL, preview, "left for the chat")
        XCTAssertNil(window.rootViewController?.presentedViewController)
        broker.consume()

        let page = try XCTUnwrap(URL(string: "about:blank"))
        broker.offer(page)
        host.settle(window, 1.0)
        XCTAssertNotNil(window.rootViewController?.presentedViewController, "shown over the sheet")
        XCTAssertTrue(labels(window).contains("about:blank"))
        // [pinned, not fixed] The sheet consumes the offer while the broker is still publishing it, so the
        // broker ends up holding the link all the same.
        XCTAssertEqual(broker.pendingURL, page)
    }
}
