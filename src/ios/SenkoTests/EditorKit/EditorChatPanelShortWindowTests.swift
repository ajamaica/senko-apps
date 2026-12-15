import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The phone sheet in a short window (a landscape iPhone, Videos' 400-point landscape arrangement): the header never
/// overlaps the transcript, the transcript starts below it, and full gives the transcript clearly more room than half,
/// at the default and the largest accessibility text size.
@MainActor
final class EditorChatPanelShortWindowTests: XCTestCase {
    private static let prefix = "videos.ask"
    private let ref = DocumentRef(kind: "videos", id: "V1", name: "Transport fixture")
    private var h: AgentLoopHarness!
    private var screen: ChatScreenHost?

    override func setUp() async throws {
        h = AgentLoopHarness()
        await h.start()
        h.vm.kernelStatus = .booted
    }

    override func tearDown() async throws {
        screen?.tearDown()
        screen = nil
        h.vm.detach()
        await h.stop()
        h = nil
    }

    private func id(_ part: EditorChatPanelID) -> String { part.id(Self.prefix) }

    private struct Frames {
        let panel: CGRect, header: CGRect, transcript: CGRect?, composer: CGRect, updated: CGRect?
        /// The transcript's own height; 0 when the sheet leaves it out (less than a line of room).
        var transcriptHeight: CGFloat { transcript?.height ?? 0 }
    }

    /// The panel after one message (Updated by Senko, Undo) with Videos' context line, in a `width` × `height` window.
    private func host(width: CGFloat, height: CGFloat, rail: Bool,
                      typeSize: DynamicTypeSize = .large) async throws -> (UIWindow, ChatScreenHost) {
        let fake = FakeEditorHost(documentRef: ref)
        let vm = h.vm!
        let session = EditorChatSession(ref: ref, host: fake, loadVM: { _ in vm })
        await session.open()
        vm.messages.append(ChatMessage(role: .user, content: "Add a fade"))
        vm.messages.append(ChatMessage(role: .assistant, content: "I added a fade at the start."))
        let state = EditorPanelState(contextLine: "Transport fixture · Whole sequence · 00:00:00:12", undo: .available)
        let screen = ChatScreenHost()
        try await screen.waitForScene()
        self.screen = screen
        let window = screen.host(EditorChatPanel(session: session, state: state, idPrefix: Self.prefix, sideRail: rail,
                                                 onClose: {})
                                    .dynamicTypeSize(typeSize),
                                 width: width, height: height, settleFor: 1.2)
        return (window, screen)
    }

    private func frames(_ window: UIWindow, _ screen: ChatScreenHost, _ when: String) throws -> Frames {
        Frames(panel: try XCTUnwrap(screen.node(id: id(.panel), in: window), when).frame,
               header: try XCTUnwrap(screen.node(id: id(.header), in: window), "\(when): the header row").frame,
               transcript: screen.node(id: id(.transcript), in: window)?.frame,
               composer: try XCTUnwrap(screen.node(id: id(.composer), in: window), "\(when): composer").frame,
               updated: screen.node(id: id(.updated), in: window)?.frame)
    }

    /// Every part of the header is inside the header's frame (no text drawn below it into the transcript), and the
    /// transcript, when shown, sits between the header and the composer.
    private func assertStacked(_ window: UIWindow, _ screen: ChatScreenHost, _ f: Frames, _ when: String) {
        for part in [id(.context), id(.expand), id(.collapse)] {
            guard let node = screen.node(id: part, in: window) else { continue }
            XCTAssertLessThanOrEqual(node.frame.maxY, f.header.maxY + 1, "\(when): \(part) inside the header: \(node.frame) \(f.header)")
        }
        if let transcript = f.transcript {
            XCTAssertLessThanOrEqual(f.header.maxY, transcript.minY + 0.5, "\(when): the transcript starts below the header")
            XCTAssertLessThanOrEqual(transcript.maxY, f.composer.minY + 0.5, "\(when): and ends above the composer")
            if let updated = f.updated { XCTAssertFalse(updated.intersects(transcript), "\(when): Updated clear of the transcript") }
        }
    }

    private func walk(width: CGFloat, height: CGFloat, rail: Bool, typeSize: DynamicTypeSize = .large,
                      halfLines: CGFloat?) async throws {
        let (window, screen) = try await host(width: width, height: height, rail: rail, typeSize: typeSize)
        let tag = "\(Int(width))×\(Int(height)) \(typeSize)"
        let half = try frames(window, screen, "\(tag) half")
        XCTAssertNotNil(screen.node(id: id(.expand), in: window), "\(tag): half can still grow")
        assertStacked(window, screen, half, "\(tag) half")
        if let lines = halfLines {
            XCTAssertGreaterThanOrEqual(half.transcriptHeight, lines, "\(tag) half: room for the transcript")
        }

        XCTAssertTrue(try XCTUnwrap(screen.node(id: id(.expand), in: window)).object.accessibilityActivate())
        screen.settle(window, 1.0)
        let full = try frames(window, screen, "\(tag) full")
        XCTAssertNotNil(screen.node(id: id(.collapse), in: window), "\(tag): at full")
        assertStacked(window, screen, full, "\(tag) full")
        XCTAssertGreaterThan(full.panel.height, half.panel.height + 40, "\(tag): full is clearly taller than half")
        XCTAssertGreaterThan(full.transcriptHeight, half.transcriptHeight + 40, "\(tag): full gives the transcript more room")
    }

    /// A landscape iPhone: 844 × 390.
    func testLandscapePhone() async throws {
        try await walk(width: 844, height: 390, rail: false, halfLines: 50)
    }

    /// Videos' landscape arrangement on the Duo's outer display: 466 × 400 with the side rail.
    func testShortDuoWindow() async throws {
        try await walk(width: 466, height: 400, rail: true, halfLines: 50)
    }

    /// Videos' landscape arrangement as the app lays it out (the sheet's container is what the 400-point window leaves
    /// under the editor's bar: about 264 points).
    func testVideosLandscapeRoom() async throws {
        try await walk(width: 466, height: 264, rail: true, halfLines: 20)
    }

    /// The same room at the largest text size: the fixed parts leave the transcript less than two lines even at full,
    /// so half is full with no Expand (nothing to grow to), and a transcript is either a whole line or left out.
    func testVideosLandscapeRoomAccessibilityXXXL() async throws {
        let (window, screen) = try await host(width: 466, height: 264, rail: true, typeSize: .accessibility5)
        let f = try frames(window, screen, "466×264 accessibility5 half")
        assertStacked(window, screen, f, "466×264 accessibility5 half")
        XCTAssertNil(screen.node(id: id(.expand), in: window), "no Expand where half already is full")
        XCTAssertNil(screen.node(id: id(.collapse), in: window), "nor Collapse")
        XCTAssertEqual(f.panel.height, 264, accuracy: 1, "half is full")
        if let transcript = f.transcript {
            XCTAssertGreaterThanOrEqual(transcript.height, 60, "a transcript shows at least a whole line: \(transcript)")
        }
    }

    func testLandscapePhoneAccessibilityXXXL() async throws {
        try await walk(width: 844, height: 390, rail: false, typeSize: .accessibility5, halfLines: nil)
    }

    func testShortDuoWindowAccessibilityXXXL() async throws {
        try await walk(width: 466, height: 400, rail: true, typeSize: .accessibility5, halfLines: nil)
    }

    /// Taller windows keep their layout: the phone portrait and the Duo's outer display, half and full, at the default
    /// size, with the full header (the frames measured before the short-window rule).
    func testTallWindowsKeepTheFullHeader() async throws {
        let baseline: [(width: CGFloat, height: CGFloat, rail: Bool, header: CGFloat, half: CGFloat, full: CGFloat)] = [
            (390, 844, false, 137.67, 160, 513.33),
            (466, 678, true, 61, 116, 424),
        ]
        for b in baseline {
            let tag = "\(Int(b.width))×\(Int(b.height))"
            let (window, screen) = try await host(width: b.width, height: b.height, rail: b.rail)
            let half = try frames(window, screen, "\(tag) half")
            XCTAssertNotNil(screen.node(id: id(.context), in: window), "\(tag): the context line shows")
            XCTAssertEqual(half.header.height, b.header, accuracy: 1, "\(tag): the header")
            XCTAssertEqual(half.transcriptHeight, b.half, accuracy: 1, "\(tag): half's transcript")
            assertStacked(window, screen, half, "\(tag) half")
            XCTAssertTrue(try XCTUnwrap(screen.node(id: id(.expand), in: window)).object.accessibilityActivate())
            screen.settle(window, 1.0)
            let full = try frames(window, screen, "\(tag) full")
            // The baseline holds where the window fits the screen. An 844-pt window on the folded Duo's 678-pt screen takes
            // its overflow as a bottom inset, so there full only has to show more than half.
            if let screenHeight = window.windowScene?.screen.bounds.height, b.height > screenHeight + 1 {
                XCTAssertGreaterThan(full.transcriptHeight, half.transcriptHeight, "\(tag): full shows more than half")
            } else {
                XCTAssertEqual(full.transcriptHeight, b.full, accuracy: 1, "\(tag): full's transcript")
            }
            screen.tearDown()
            h.vm.detach()
        }
    }

    /// The rule: a window with less than 480 points of room is short; its half is the fixed parts plus about three
    /// transcript lines, or a third of what full leaves the transcript when that is less, so full always shows more.
    /// Taller windows keep half as it was (reaching full on a small phone at large text).
    func testShortWindowHalfRule() {
        XCTAssertTrue(EditorChatSheetMetrics.isShort(container: 400, topInset: 0))
        XCTAssertTrue(EditorChatSheetMetrics.isShort(container: 390, topInset: 0))
        XCTAssertFalse(EditorChatSheetMetrics.isShort(container: 678, topInset: 0))
        XCTAssertFalse(EditorChatSheetMetrics.isShort(container: 568, topInset: 20))
        XCTAssertEqual(EditorChatSheetMetrics.shortHalf(full: 400, fixed: 185, line: 22), 251)
        XCTAssertEqual(EditorChatSheetMetrics.shortHalf(full: 264, fixed: 185, line: 22), 185 + 79 / 3, accuracy: 0.01)
        XCTAssertEqual(EditorChatSheetMetrics.shortHalf(full: 264, fixed: 185, line: 30), 215, "at least one line")
        XCTAssertEqual(EditorChatSheetMetrics.shortHalf(full: 264, fixed: 229, line: 22), 264,
                       "less than two lines at full: half is full")
        XCTAssertEqual(EditorChatSheetMetrics.shortHalf(full: 180, fixed: 185, line: 22), 180, "never above full")
        func h(_ d: EditorChatDetent, _ container: CGFloat, floor: CGFloat) -> CGFloat {
            EditorChatSheetMetrics.height(d, container: container, topInset: 0, collapsedHeight: 190, halfFloor: floor)
        }
        XCTAssertEqual(h(.half, 400, floor: 251), 251)
        XCTAssertEqual(h(.full, 400, floor: 251), 400)
        XCTAssertEqual(h(.half, 400, floor: 0), 200, "before the parts are measured: 50%")
        XCTAssertEqual(h(.half, 678, floor: 900), 678, "a tall window's half still reaches full")
        XCTAssertEqual(h(.half, 678, floor: 300), 339)
    }
}
