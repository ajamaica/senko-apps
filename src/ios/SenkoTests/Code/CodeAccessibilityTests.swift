import XCTest
import UIKit
@testable import Senko

/// The editor for VoiceOver, Dynamic Type and right-to-left interfaces (Phase 2 Task 12): a text view whose value is the
/// caret's line with a Lines rotor, a font between 12 and 28 pt that a pinch sets and keeps per device without ever
/// sending marked text, and code laid out left to right in every interface direction. Android twin: androidTest
/// code/CodeNativeTest.kt and test code/CodeAccessibilityTest.kt.
@MainActor
final class CodeAccessibilityTests: XCTestCase {
    nonisolated(unsafe) private var base: URL!
    nonisolated(unsafe) private var store: CodeStore!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CodeAccessibilityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        store = CodeStore(library: base.appendingPathComponent("Library", isDirectory: true),
                          appData: base.appendingPathComponent("AppData", isDirectory: true),
                          trash: base.appendingPathComponent("Trash", isDirectory: true))
        UserDefaults.standard.removeObject(forKey: CodeEditorFont.zoomKey)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removeObject(forKey: CodeEditorFont.zoomKey)
        try? FileManager.default.removeItem(at: base)
    }

    private func workspace(_ text: String) async throws -> (CodeWorkspaceModel, CodeTextView) {
        let coordinator = CodeCoordinator(store: store)
        addTeardownBlock { await coordinator.closeAll() }
        let recent = try await coordinator.create(name: "demo")
        try Data(text.utf8).write(to: store.library.appendingPathComponent("demo").appendingPathComponent("a.swift"))
        let model = CodeWorkspaceModel(project: recent, coordinator: coordinator)
        addTeardownBlock { await model.close() }
        await model.load()
        await model.open("a.swift")
        let view = CodeTextView(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        model.connect(view)
        view.layoutIfNeeded()
        return (model, view)
    }

    private func engineText(_ model: CodeWorkspaceModel) throws -> String {
        let session = try XCTUnwrap(model.session)
        let tab = try XCTUnwrap(model.active)
        let info = try session.info(buffer: tab.buffer)
        return try session.lines(buffer: tab.buffer, first: 0, count: info.lineCount).lines.map(\.text).joined(separator: "\n")
    }

    private func caret(_ view: CodeTextView, line: UInt32, col: UInt32) {
        view.selectedTextRange = view.textRange(from: CodeTextPosition(line: line, col: col), to: CodeTextPosition(line: line, col: col))
    }

    func testVoiceOverReadsTheCaretLineAndMovesByLine() async throws {
        let (_, view) = try await workspace("let a = 1\nlet b = 2\nlet c = 3")
        XCTAssertEqual(view.accessibilityLabel, "a.swift", "the file's name")
        XCTAssertFalse(view.accessibilityTraits.contains(.allowsDirectInteraction), "a text view, not a direct-touch surface")
        XCTAssertEqual(view.accessibilityValue, "let a = 1", "the value is the caret's line")
        caret(view, line: 1, col: 4)
        XCTAssertEqual(view.accessibilityValue, "let b = 2")

        let rotor = try XCTUnwrap(view.accessibilityCustomRotors?.first)
        XCTAssertEqual(rotor.name, AppLocalized("Lines (of text)"))
        let next = try XCTUnwrap(view.rotorLine(forward: true))
        XCTAssertTrue(next.targetElement === view)
        XCTAssertEqual(view.selections, [CodeSel(caret: CodePos(line: 2, col: 0))])
        XCTAssertEqual(view.text(in: try XCTUnwrap(next.targetRange)), "let c = 3", "the rotor's range is the whole line")
        XCTAssertNil(view.rotorLine(forward: true), "nothing past the last line")
        _ = view.rotorLine(forward: false)
        XCTAssertEqual(view.accessibilityValue, "let b = 2")

        // Marked text is dropped by a rotor move, never sent.
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))
        XCTAssertEqual(view.accessibilityValue, "にほlet b = 2", "the value is the line as drawn, marked text included")
        _ = view.rotorLine(forward: false)
        XCTAssertNil(view.markedTextRange)
    }

    func testPinchAndDynamicTypeKeepMarkedTextAndStayBetween12And28() async throws {
        let (model, view) = try await workspace("abc")
        caret(view, line: 0, col: 3)
        view.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0))

        // A pinch: the font follows, the zoom is kept for this device, and the composition stays marked.
        view.setFontSize(20, save: true)
        XCTAssertEqual(view.font.pointSize, 20, accuracy: 0.01)
        XCTAssertNotNil(view.markedTextRange, "a pinch leaves the composition alone")
        XCTAssertEqual(try engineText(model), "abc", "marked text never reaches the engine")
        XCTAssertEqual(CodeEditorFont.savedZoom(), view.fontZoom, accuracy: 0.0001)
        XCTAssertNotEqual(CodeEditorFont.savedZoom(), 1)
        let fresh = CodeTextView(frame: .zero)
        XCTAssertEqual(fresh.font.pointSize, 20, accuracy: 0.5, "a new editor opens at the saved size")

        view.setFontSize(100, save: false)
        XCTAssertEqual(view.font.pointSize, 28, "never above 28 pt")
        view.setFontSize(2, save: false)
        XCTAssertEqual(view.font.pointSize, 12, "never below 12 pt")

        // Dynamic Type at its largest: the editor grows, capped at 28 pt, and the composition is still marked.
        view.setFontSize(13, save: false)
        view.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        view.updateTraitsIfNeeded()
        view.layoutIfNeeded()
        XCTAssertEqual(view.font.pointSize, 28, accuracy: 0.01)
        XCTAssertNotNil(view.markedTextRange)
        view.unmarkText()
        XCTAssertEqual(try engineText(model), "abcにほ", "the composition commits once, whole")

        XCTAssertEqual(CodeEditorFont.pointSize(scaledBase: 13, zoom: 1), 13)
        XCTAssertEqual(CodeEditorFont.pointSize(scaledBase: 53, zoom: 1), 28)
        XCTAssertEqual(CodeEditorFont.pointSize(scaledBase: 11, zoom: 0.5), 12)
        XCTAssertEqual(CodeEditorFont.zoom(for: 40, scaledBase: 20), 28.0 / 20.0, accuracy: 0.0001)
    }

    func testCodeStaysLeftToRightInARightToLeftInterface() async throws {
        let (_, view) = try await workspace("(1 + 2)\nمرحبا = 1")
        view.traitOverrides.layoutDirection = .rightToLeft
        view.updateTraitsIfNeeded()
        view.layoutIfNeeded()
        XCTAssertEqual(view.semanticContentAttribute, .forceLeftToRight)
        XCTAssertEqual(view.baseWritingDirection(for: view.beginningOfDocument, in: .forward), .leftToRight)
        // A line with no letters reads left to right: its first column is left of its fourth, next to the gutter.
        let first = view.caretRect(for: CodeTextPosition(line: 0, col: 0))
        let fourth = view.caretRect(for: CodeTextPosition(line: 0, col: 3))
        XCTAssertLessThan(first.minX, fourth.minX)
        XCTAssertEqual(first.minX, view.textLeft - 1, accuracy: 2, "column 0 is just right of the gutter")
        // A line that starts in Arabic is laid out from the left edge too (the paragraph is left to right; the Arabic run
        // inside it reads right to left, as Unicode orders it).
        let xs = (0...9).map { view.caretRect(for: CodeTextPosition(line: 1, col: UInt32($0))).minX }
        // (Within a character of the gutter: TextKit puts the run's edge caret one glyph in.)
        XCTAssertLessThan(xs.min() ?? .infinity, view.textLeft + 20, "the line starts at the gutter, not at the right edge")
        XCTAssertLessThan(xs.max() ?? .infinity, view.bounds.width / 2, "nine characters stay near the left, not right-aligned")
    }
}
