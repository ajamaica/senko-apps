import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Chat spec part D (§D.2, §D.4–D.7, test gaps D.18 14, 16–21): attachment
/// tile metrics, the composer chip grid, user rows (display text, queued
/// withdraw, Copy), the fallback info card, tool durations and the thinking
/// header count — observed through the hosted accessibility tree.
///
/// Device-dependent: hosted in a 390 pt window; labels were recorded on the
/// iPhone Duo simulator (iOS 27.1, en locale).
@MainActor
final class ChatMessageRenderingCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!
    private var savedPasteboard: [[String: Any]] = []

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
        savedPasteboard = UIPasteboard.general.items
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
        UIPasteboard.general.items = savedPasteboard
    }

    private func labels(_ window: UIWindow) -> [String] {
        host.nodes(in: window).map(\.label).filter { !$0.isEmpty }
    }

    // MARK: - Tile metrics (shared with the height estimator)

    func testUserAttachmentTileMetrics() {
        XCTAssertEqual(UserAttachmentTileMetrics.tile, 64)
        XCTAssertEqual(UserAttachmentTileMetrics.gap, 6)
        XCTAssertEqual(UserAttachmentTileMetrics.vStackSpacing, 6)
        XCTAssertEqual(UserAttachmentTileMetrics.tilesPerRow(availableWidth: 64), 1)
        XCTAssertEqual(UserAttachmentTileMetrics.tilesPerRow(availableWidth: 134), 2)
        XCTAssertEqual(UserAttachmentTileMetrics.tilesPerRow(availableWidth: 133), 1)
        XCTAssertEqual(UserAttachmentTileMetrics.tilesPerRow(availableWidth: 0), 1)
        XCTAssertEqual(UserAttachmentTileMetrics.blockHeight(count: 0, availableWidth: 300), 0)
        XCTAssertEqual(UserAttachmentTileMetrics.blockHeight(count: 5, availableWidth: 300), 140)
        XCTAssertEqual(UserAttachmentTileMetrics.blockHeight(count: 4, availableWidth: 300), 70)
    }

    // MARK: - Composer chips

    func testOnlyTheFailedChipHasARemoveButton() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("char-chip.txt")
        let ready = InputAttachment(fileName: "ready.txt", cacheURL: file, kind: .document)
        let failed = InputAttachment(fileName: "bad.png", cacheURL: file, kind: .image, loadState: .failed)
        let loading = InputAttachment(fileName: "", cacheURL: file, kind: .image, loadState: .loading)
        var removed: [UUID] = []
        let window = host.host(InputAttachmentGridView(attachments: [ready, failed, loading], loadingVideoCount: 1,
                                                       onRemove: { removed.append($0.id) }))
        let removeButtons = host.nodes(in: window).filter { $0.label == "Remove" }
        XCTAssertEqual(removeButtons.count, 1, "\(labels(window))")
        XCTAssertTrue(labels(window).contains { $0.contains("Failed") }, "\(labels(window))")
        host.activate("Remove", in: window)
        XCTAssertEqual(removed, [failed.id])
    }

    // MARK: - User rows

    private func userRow(_ text: String, queued: Bool = false, onWithdraw: (() -> Void)? = nil) -> UIWindow {
        let message = ChatMessage(role: .user, content: text, isQueued: queued)
        return host.host(ChatMessageRow(message: message, isActiveMessage: false, onWithdraw: onWithdraw))
    }

    func testUserBubbleHidesTheAttachedFilesMetadata() {
        let closed = userRow("hi\n<user-attached-files>a</user-attached-files>")
        XCTAssertTrue(labels(closed).contains("hi"), "\(labels(closed))")
        XCTAssertFalse(labels(closed).contains { $0.contains("user-attached-files") })

        let unclosed = userRow("hi <user-attached-files>a")
        XCTAssertTrue(labels(unclosed).contains("hi"), "\(labels(unclosed))")
    }

    func testQueuedBubbleHasOneWithdrawButtonAndSentHasNone() {
        var withdrawn = 0
        let queued = userRow("later", queued: true, onWithdraw: { withdrawn += 1 })
        let queuedButtons = host.nodes(in: queued).filter { $0.traits.contains(.button) }
        XCTAssertEqual(queuedButtons.count, 1, "\(queuedButtons.map(\.label))")
        _ = queuedButtons.first?.object.accessibilityActivate()
        host.settle(queued, 0.2)
        XCTAssertEqual(withdrawn, 1)

        let sent = userRow("sent", queued: false, onWithdraw: { withdrawn += 1 })
        XCTAssertEqual(host.nodes(in: sent).filter { $0.traits.contains(.button) }.count, 0)
    }

    /// Runs the "Copy" item of the first context menu under `window`.
    /// Returns nil on success, else what was found (for the skip message).
    private func runContextMenuCopy(in window: UIWindow) -> String? {
        func interactions(_ view: UIView) -> [(UIView, UIContextMenuInteraction)] {
            view.interactions.compactMap { ($0 as? UIContextMenuInteraction).map { (view, $0) } }
                + view.subviews.flatMap(interactions)
        }
        var notes: [String] = []
        let targets = host.nodes(in: window).map { CGPoint(x: $0.frame.midX, y: $0.frame.midY) }
        let found = interactions(window)
        notes.append("interactions=\(found.count)")
        for (view, interaction) in found {
            let points = targets.map { view.convert($0, from: nil) } + [CGPoint(x: view.bounds.midX, y: view.bounds.midY)]
            guard let config = points.lazy.compactMap({ interaction.delegate?.contextMenuInteraction(interaction, configurationForMenuAtLocation: $0) }).first else {
                notes.append("noConfig(\(type(of: view)))"); continue
            }
            // The action provider is an Objective-C block; call it as one.
            guard let raw = config.value(forKey: "actionProvider") as AnyObject? else {
                notes.append("nilProvider"); continue
            }
            typealias Provider = @convention(block) (NSArray) -> UIMenu?
            guard let menu = unsafeBitCast(raw, to: Provider.self)([]) else { notes.append("nilMenu"); continue }
            func find(_ element: UIMenuElement) -> UIAction? {
                if let a = element as? UIAction, a.title == "Copy" { return a }
                return (element as? UIMenu)?.children.lazy.compactMap(find).first
            }
            guard let copy = find(menu) else { notes.append("noCopy(\(menu.children.map(\.title)))"); continue }
            copy.perform(NSSelectorFromString("performWithSender:target:"), with: nil, with: nil)
            return nil
        }
        return notes.joined(separator: " ")
    }

    /// R-D6: Copy copies what the bubble shows, without `<user-attached-files>`.
    func testCopyCopiesTheDisplayedText() throws {
        let window = userRow("hi\n<user-attached-files>a</user-attached-files>")
        UIPasteboard.general.string = "before"
        if let why = runContextMenuCopy(in: window) {
            throw XCTSkip("the row's context menu could not be driven in this host: \(why)")
        }
        XCTAssertEqual(UIPasteboard.general.string, "hi")
    }

    // MARK: - Assistant blocks

    private func blockWindow(_ block: AssistantBlock, streaming: Bool = false) -> UIWindow {
        let message = ChatMessage(role: .assistant, content: "", blocks: [block])
        return host.host(AssistantBlockView(block: block, message: message, isActiveMessage: streaming,
                                            detailBlock: .constant(nil))
            .padding().environmentObject(AIChatViewModel()))
    }

    func testInfoCardFoldsTheMiddleReasons() {
        let reasons = (1...10).map { "⚠️ R\($0)" }
        let window = blockWindow(AssistantBlock(kind: .info, content: (reasons + ["Switched to X"]).joined(separator: "\n")))
        let all = labels(window).joined(separator: "\n")
        for shown in ["R1", "R2", "R3", "R4", "R7", "R8", "R9", "R10", "⋯ 2 more", "Switched to X"] {
            XCTAssertTrue(all.contains(shown), "missing \(shown): \(all)")
        }
        XCTAssertFalse(all.contains("R5"), all)
        XCTAssertFalse(all.contains("R6"), all)

        let nine = blockWindow(AssistantBlock(kind: .info, content: (1...9).map { "⚠️ Q\($0)" }.joined(separator: "\n")))
        let nineText = labels(nine).joined(separator: "\n")
        for i in 1...9 { XCTAssertTrue(nineText.contains("Q\(i)"), nineText) }
        XCTAssertFalse(nineText.contains("more"), nineText)
    }

    func testToolDurationText() {
        for (duration, text) in [(0.44, "0.4s"), (45.2, "45s"), (130.0, "2m 10s")] {
            let block = AssistantBlock(kind: .shellTool(command: "ls"), content: "ok", toolStatus: .success, toolUseId: "t")
            block.toolDuration = duration
            let all = labels(blockWindow(block)).joined(separator: " | ")
            XCTAssertTrue(all.contains(text), "\(duration) → \(text): \(all)")
        }
    }

    func testThinkingHeaderCountsCharacters() {
        let long = AssistantBlock(kind: .thinking, content: String(repeating: "x", count: 1500))
        let longLabels = labels(blockWindow(long))
        XCTAssertTrue(longLabels.joined(separator: " ").contains("1K"), "\(longLabels)")
        let exact = AssistantBlock(kind: .thinking, content: String(repeating: "y", count: 1000))
        // The count is interpolated into a localized Text, so 1000 renders with
        // the locale's grouping (en: "1,000").
        let exactLabels = labels(blockWindow(exact))
        XCTAssertTrue(exactLabels.joined(separator: " ").contains("1,000"), "\(exactLabels)")
    }
}
