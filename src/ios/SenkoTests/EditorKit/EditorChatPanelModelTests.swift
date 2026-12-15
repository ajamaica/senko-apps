import UIKit
import XCTest
@testable import Senko

final class EditorChatPanelModelTests: XCTestCase {
    func testIdsMatchSharedJSON() throws {
        let fixture = try JSONDecoder().decode(IDFixture.self, from: Data(contentsOf: Self.repoFile("src/shared/editor/chat-panel-ids.json")))
        XCTAssertEqual(fixture.ids.count, 24)
        XCTAssertEqual(EditorChatPanelID.allCases.map(\.rawValue), fixture.ids)
        XCTAssertEqual(EditorChatPanelID.panel.id("slides.ask"), "slides.ask.panel")
        XCTAssertEqual(EditorChatPanelID.chipRemove.id("slides.ask"), "slides.ask.chip.remove")
        XCTAssertEqual(EditorChatPanelID.settings.id("slides.ask"), "slides.ask.settings")
    }

    /// Fix round 1 (phase 3 Task 3, I2): short of room, the header becomes the one-line row, then the row goes, then
    /// Updated (Senko's Undo) and the chip; the composer always stays.
    func testShortRoomKeepsTheComposer() {
        func level(_ height: CGFloat) -> EditorChatShortRoom {
            EditorChatShortRoom.resolve(height: height, grabber: 20, header: 140, compactRow: 60, extras: 50, composer: 150,
                                        composerPadding: 8, bottom: 0)
        }
        XCTAssertEqual(level(400), .full)
        XCTAssertEqual(level(368), .full, "exactly enough")
        XCTAssertEqual(level(367), .compact)
        XCTAssertEqual(level(288), .compact)
        XCTAssertEqual(level(287), .extrasOnly)
        XCTAssertEqual(level(228), .extrasOnly)
        XCTAssertEqual(level(227), .composerOnly)
        XCTAssertTrue(EditorChatShortRoom.extrasOnly.showsExtras)
        XCTAssertFalse(EditorChatShortRoom.extrasOnly.showsCompactRow)
        XCTAssertFalse(EditorChatShortRoom.composerOnly.showsExtras)
    }

    /// Phase 3 Task 6 (screenshot pass): Senko's edit collapses the sheet; the keyboard goes with it so the edit shows,
    /// unless a follow-up is being typed. Short of room it always goes.
    func testSenkosEditPutsTheKeyboardAwayUnlessAFollowUpIsTyped() {
        XCTAssertTrue(EditorChatEditKeyboard.dismissesOnEdit(shortOfRoom: false, draft: ""))
        XCTAssertTrue(EditorChatEditKeyboard.dismissesOnEdit(shortOfRoom: false, draft: "  \n"))
        XCTAssertFalse(EditorChatEditKeyboard.dismissesOnEdit(shortOfRoom: false, draft: "and make it bo"))
        XCTAssertTrue(EditorChatEditKeyboard.dismissesOnEdit(shortOfRoom: true, draft: "and make it bo"))
    }

    func testDetentHeights() {
        func h(_ d: EditorChatDetent) -> CGFloat { EditorChatSheetMetrics.height(d, container: 800, topInset: 50, collapsedHeight: 120) }
        XCTAssertEqual(h(.collapsed), 120)
        XCTAssertEqual(h(.half), 400)
        XCTAssertEqual(h(.full), 750)
    }

    /// Half is 50% of the container, or more when the sheet's fixed parts plus a readable transcript need it (a small
    /// phone, large text), never above full.
    func testHalfFloor() {
        func h(_ d: EditorChatDetent, floor: CGFloat) -> CGFloat {
            EditorChatSheetMetrics.height(d, container: 678, topInset: 5, collapsedHeight: 190, halfFloor: floor)
        }
        XCTAssertEqual(h(.half, floor: 0), 339)
        XCTAssertEqual(h(.half, floor: 300), 339)
        XCTAssertEqual(h(.half, floor: 460), 460)
        XCTAssertEqual(h(.half, floor: 900), 673)
        XCTAssertEqual(h(.collapsed, floor: 460), 190)
        XCTAssertEqual(h(.full, floor: 460), 673)
        // The floor moves where a drag snaps to half and what shows above the keyboard.
        XCTAssertEqual(EditorChatSheetMetrics.snap(offsetHeight: 450, velocity: 0, container: 678, topInset: 5,
                                                   collapsedHeight: 190, halfFloor: 460), .half)
        XCTAssertEqual(EditorChatSheetMetrics.snap(offsetHeight: 600, velocity: 0, container: 678, topInset: 5,
                                                   collapsedHeight: 190, halfFloor: 460), .full)
        XCTAssertEqual(EditorChatSheetMetrics.visibleHeight(.half, container: 678, topInset: 5, collapsedHeight: 190,
                                                            keyboard: 0, halfFloor: 460), 460)
        XCTAssertEqual(EditorChatSheetMetrics.visibleHeight(.half, container: 678, topInset: 5, collapsedHeight: 190,
                                                            keyboard: 300, halfFloor: 460), 373)
    }

    func testSnap() {
        func snap(_ offset: CGFloat, _ v: CGFloat) -> EditorChatDetent {
            EditorChatSheetMetrics.snap(offsetHeight: offset, velocity: v, container: 800, topInset: 50, collapsedHeight: 120)
        }
        XCTAssertEqual(snap(380, 0), .half)
        XCTAssertEqual(snap(380, 200), .half)
        XCTAssertEqual(snap(380, -1500), .full)
        XCTAssertEqual(snap(380, 1500), .collapsed)
        XCTAssertEqual(snap(150, 0), .collapsed)
        XCTAssertEqual(snap(700, 0), .full)
        // A fling past the ends stays on the end.
        XCTAssertEqual(snap(740, -1500), .full)
        XCTAssertEqual(snap(130, 1500), .collapsed)
    }

    func testKeyboardKeepsComposerVisible() {
        func visible(_ d: EditorChatDetent, _ kb: CGFloat) -> CGFloat {
            EditorChatSheetMetrics.visibleHeight(d, container: 800, topInset: 50, collapsedHeight: 120, keyboard: kb)
        }
        XCTAssertEqual(visible(.collapsed, 0), 120)
        XCTAssertEqual(visible(.collapsed, 300), 120)
        // The sheet's top = container - keyboard - visible: never above topInset, composer above the keyboard.
        for d in EditorChatDetent.allCases {
            for kb in stride(from: CGFloat(0), through: 700, by: 50) {
                let v = visible(d, kb)
                XCTAssertGreaterThanOrEqual(800 - kb - v, 50, "\(d) kb \(kb): top above topInset")
                XCTAssertLessThanOrEqual(v, EditorChatSheetMetrics.height(d, container: 800, topInset: 50, collapsedHeight: 120))
                if kb <= 630 { XCTAssertGreaterThanOrEqual(v, 120, "\(d) kb \(kb): collapsed part cut") }
            }
        }
        XCTAssertLessThanOrEqual(visible(.full, 300), 750 - 300 + 120)
        XCTAssertEqual(visible(.full, 300), 450)
        XCTAssertEqual(visible(.half, 300), 400)
    }

    func testReplyLineTakesTheFirstTextBlock() {
        // A turn's text parts around a tool call: content runs them together ("Working on it.Done.").
        let reply = ChatMessage(role: .assistant, content: "Working on it.Done.", blocks: [
            AssistantBlock(kind: .text, content: "\n  \nWorking on it."),
            AssistantBlock(kind: .shellTool(command: "ls"), content: ""),
            AssistantBlock(kind: .text, content: "Done."),
        ])
        XCTAssertEqual(EditorChatReplyLine.line(messages: [ChatMessage(role: .user, content: "hi"), reply]), "Working on it.")
        // The first visible text block: an empty one before it is skipped.
        let second = ChatMessage(role: .assistant, content: "Done.\nMore", blocks: [
            AssistantBlock(kind: .text, content: "  "), AssistantBlock(kind: .text, content: "Done.\nMore"),
        ])
        XCTAssertEqual(EditorChatReplyLine.line(messages: [second]), "Done.")
        // No blocks: the content.
        XCTAssertEqual(EditorChatReplyLine.line(messages: [ChatMessage(role: .assistant, content: "\nPlain\nreply")]), "Plain")
        // The internal bridge row is never the reply; nothing at all gives nil (the panel shows its title).
        let bridge = ChatMessage(role: .assistant, content: RawMessage.internalBridgeText)
        XCTAssertEqual(EditorChatReplyLine.line(messages: [ChatMessage(role: .assistant, content: "Plain"), bridge]), "Plain")
        XCTAssertNil(EditorChatReplyLine.line(messages: [ChatMessage(role: .user, content: "hi")]))
        XCTAssertNil(EditorChatReplyLine.line(messages: [ChatMessage(role: .assistant, content: "",
                                                                    blocks: [AssistantBlock(kind: .shellTool(command: "ls"), content: "")])]))
    }

    /// The panel's Expand has its own key: Office Draft's "Expand" (elaborate the text) keeps its wording.
    func testExpandPanelKeyIsASizeAction() throws {
        func value(_ key: String, _ locale: String) throws -> String {
            let path = try XCTUnwrap(Bundle.main.path(forResource: locale, ofType: "lproj"), locale)
            return try XCTUnwrap(Bundle(path: path)).localizedString(forKey: key, value: nil, table: nil)
        }
        XCTAssertEqual(try value("Expand panel", "en"), "Expand")
        let panel = ["ru": "Развернуть", "ja": "展開", "th": "ขยาย", "zh-Hans": "展开", "zh-Hant": "展開", "ko": "펼치기"]
        for (locale, expected) in panel { XCTAssertEqual(try value("Expand panel", locale), expected, locale) }
        // Draft's chip is untouched.
        XCTAssertEqual(try value("Expand", "ru"), "Расширить")
        XCTAssertEqual(try value("Expand", "ja"), "詳しくする")
    }

    @MainActor
    func testPlacement() {
        func place(_ w: CGFloat, _ h: CGFloat, _ idiom: UIUserInterfaceIdiom, rail: Bool = false) -> EditorChatPanelPlacement {
            EditorChatPanelPlacement.resolve(windowSize: CGSize(width: w, height: h), idiom: idiom, hasSideRail: rail)
        }
        XCTAssertEqual(place(393, 852, .phone), .sheet)
        // 30% of the width, kept to 360…420 (the plan's "1024 → 400" contradicts its own rule; Ruling R4).
        XCTAssertEqual(place(1024, 1366, .pad), .side(width: 360))
        XCTAssertEqual(place(1366, 1024, .pad), .side(width: 1366 * 0.3))
        XCTAssertEqual(place(1600, 1200, .pad), .side(width: 420))
        // Duo's outer display is a phone: the sheet (R13); unfolded, its inner display gets the side panel.
        XCTAssertEqual(place(466, 678, .phone, rail: true), .sheet)
        XCTAssertEqual(place(669, 951, .phone), .side(width: 360))
        XCTAssertEqual(place(700, 800, .phone), .side(width: 360))
    }

    private struct IDFixture: Decodable { let ids: [String] }

    private static func repoFile(_ path: String, file: StaticString = #filePath) throws -> URL {
        var dir = URL(fileURLWithPath: "\(file)").deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            dir = dir.deletingLastPathComponent()
        }
        throw NSError(domain: "EditorChatPanelModelTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(path) not found above \(file)"])
    }
}
