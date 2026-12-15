import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Chat spec §D.16 and §E.22 (test gap E.24 37): accessibility identifiers
/// and labels the UI tests query. The rewritten views must keep them.
///
/// Device-dependent: the "hittable without scrolling" check uses the screen
/// bounds of the iPhone Duo simulator (iOS 27.1) it was recorded on.
@MainActor
final class ChatAccessibilityIdentifierCharacterizationTests: XCTestCase {
    private var host: ChatScreenHost!

    override func setUp() async throws {
        host = ChatScreenHost()
        try await host.waitForScene()
    }

    override func tearDown() async throws {
        host.tearDown()
        host = nil
    }

    private func descendants<T: UIView>(_ root: UIView, of type: T.Type) -> [T] {
        (root as? T).map { [$0] } ?? root.subviews.flatMap { descendants($0, of: type) }
    }

    /// `PastableTextView` forwards a caller-supplied identifier to its text
    /// view (`office.draft.prompt` relies on it); without one it sets none.
    func testComposerFieldForwardsTheCallerIdentifier() throws {
        let window = host.host(VStack {
            PastableTextView(text: .constant("x"), isFocused: .constant(false), hasSelection: .constant(false),
                             isScrollable: .constant(false), isAtScrollBottom: .constant(true), placeholder: "p",
                             onPasteImage: { _ in }, onPasteFile: { _ in }, accessibilityIdentifier: "office.draft.prompt")
            PastableTextView(text: .constant("y"), isFocused: .constant(false), hasSelection: .constant(false),
                             isScrollable: .constant(false), isAtScrollBottom: .constant(true), placeholder: "p",
                             onPasteImage: { _ in }, onPasteFile: { _ in })
        })
        let fields = descendants(window, of: PastableUITextView.self)
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(fields.map { $0.accessibilityIdentifier ?? "" }.sorted(), ["", "office.draft.prompt"])
    }

    func testFailedChipRemoveLabel() {
        let failed = InputAttachment(fileName: "x.png", cacheURL: URL(fileURLWithPath: "/dev/null"), kind: .image, loadState: .failed)
        let window = host.host(InputAttachmentGridView(attachments: [failed], onRemove: { _ in }))
        XCTAssertNotNil(host.node("Remove", in: window))
    }

    func testToolStopButtonLabel() {
        let block = AssistantBlock(kind: .shellTool(command: "sleep 9"), content: "Executing...", toolStatus: .running, toolUseId: "t")
        block.toolStartTime = Date()
        let message = ChatMessage(role: .assistant, content: "", blocks: [block])
        let window = host.host(AssistantBlockView(block: block, message: message, isActiveMessage: true,
                                                  onStop: {},
                                                  detailBlock: .constant(nil)).padding()
            .environmentObject(AIChatViewModel()))
        XCTAssertNotNil(host.node("Stop", in: window), "\(host.nodes(in: window).map(\.label))")
    }

    /// The permission prompt is reachable as `permission.allow` (and
    /// `permission.deny`) without scrolling, even for a long command.
    func testPermissionPromptIdentifiers() async throws {
        let manager = OffloadPermissionManager.shared
        let sid = UUID().uuidString
        let previous = manager.permissionLevel(for: "senko-images")
        manager.setPermissionLevel(.askOnce, for: "senko-images")
        OffloadPermissionWindow.shared.install()
        defer {
            manager.setPermissionLevel(previous, for: "senko-images")
            manager.resetSessionGrants(for: sid)
        }
        let args = (1...30).map { "--arg\($0) value\($0)" }.joined(separator: " ")
        let request = Task { await manager.checkPermission(for: "senko-images", sessionId: sid,
                                                           fullCommand: "senko-images \(args)", timeout: 10) }
        let deadline = Date().addingTimeInterval(5)
        var allow: ChatScreenHost.Node?, deny: ChatScreenHost.Node?
        while Date() < deadline, allow == nil || deny == nil {
            try await Task.sleep(for: .milliseconds(100))
            let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            for w in windows where !w.isHidden {
                allow = allow ?? host.node(id: "permission.allow", in: w)
                deny = deny ?? host.node(id: "permission.deny", in: w)
            }
        }
        let visible = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
        let seen = visible.flatMap { host.nodes(in: $0).map { "\($0.label)#\($0.identifier)" } }
        let allowNode = try XCTUnwrap(allow, "permission.allow; showing=\(OffloadPermissionWindow.shared.isShowing) pending=\(manager.pendingRequest != nil) nodes=\(seen.suffix(30))")
        XCTAssertNotNil(deny, "permission.deny")
        let screen = UIScreen.main.bounds
        XCTAssertTrue(screen.contains(CGPoint(x: allowNode.frame.midX, y: allowNode.frame.midY)),
                      "hittable without scrolling: \(allowNode.frame)")
        _ = allowNode.object.accessibilityActivate()
        let result = await request.value
        guard case .allowed = result else { return XCTFail("Allow did not grant: \(result)") }
    }
}
