import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// TF2 renderer: the incremental document always equals a full render, links,
/// styles and grid snapping, the cursor overlay, and timing.
@MainActor
final class TerminalRendererTests: XCTestCase {

    /// What a full render of the active buffer must read.
    private func expectedText(_ emulator: TerminalEmulator) -> String {
        expectedLines(emulator).joined(separator: "\n")
    }

    private func expectedLines(_ emulator: TerminalEmulator) -> [String] {
        let buffer = emulator.activeBuffer
        return (buffer.scrollback + buffer.grid).map(TerminalTextStyler.text(of:))
    }

    /// What the storage must hold for `document`'s window.
    private func expectedText(_ emulator: TerminalEmulator, _ document: TerminalTextDocument) -> String {
        expectedLines(emulator)[document.window].joined(separator: "\n")
    }

    private func feed(_ emulator: TerminalEmulator, _ text: String) {
        emulator.feed(Data(text.utf8))
    }

    // MARK: Incremental document

    func testIncrementalDocumentMatchesFullRenderThroughEveryKindOfChange() {
        let emulator = TerminalEmulator(cols: 12, rows: 5)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        func check(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
            document.update(from: emulator.activeBuffer, storage: storage)
            XCTAssertEqual(storage.string, expectedText(emulator, document), step, file: file, line: line)
            XCTAssertEqual(document.window.upperBound, document.lineCount, step, file: file, line: line)
        }
        check("empty")
        XCTAssertEqual(storage.string, expectedText(emulator), "a short document is held whole")
        feed(emulator, "hello")
        check("one line")
        feed(emulator, "\r\nworld 中文\r\n")
        check("wide characters")
        for i in 0..<30 { feed(emulator, "line \(i)\r\n") }
        check("scrolling into scrollback")
        feed(emulator, "\u{1B}[2;3H\u{1B}[31mX\u{1B}[0m\u{1B}[K")
        check("edit in the middle of the grid")
        feed(emulator, "\u{1B}[H\u{1B}[2J\u{1B}[3J")
        for i in 0..<40 { feed(emulator, "after clear \(i)\r\n") }
        check("scrollback cleared then refilled past its old length")
        emulator.feed(Data((0..<10).map { "burst \($0)\r\n" }.joined().utf8))
        check("several lines in one feed")
        feed(emulator, "\u{1B}[?1049h\u{1B}[Halt screen")
        check("alternate screen")
        feed(emulator, "\u{1B}[?1049l")
        check("back to primary")
        emulator.resize(cols: 6, rows: 3)
        check("smaller grid")
        emulator.resize(cols: 20, rows: 8)
        check("larger grid")
        feed(emulator, "\u{1B}c")
        check("full reset")
        feed(emulator, "after reset")
        check("output after reset")
        for i in 0..<(TerminalEmulator.scrollbackLimit + 30) { feed(emulator, "\(i)\r\n") }
        check("past the scrollback limit")
        feed(emulator, "tail")
        check("a small change after the limit")
    }

    func testFollowingWindowStaysBoundedWhileOutputGrows() {
        let emulator = TerminalEmulator(cols: 10, rows: 3)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        let bound = 3 + TerminalTextDocument.margin + TerminalTextDocument.growth
        var rewritten = 0
        for i in 0..<(TerminalEmulator.scrollbackLimit + 400) {
            feed(emulator, "\(i)\r\n")
            rewritten += document.update(from: emulator.activeBuffer, storage: storage)?.lineCount ?? 0
            XCTAssertLessThanOrEqual(document.window.count, bound)
        }
        XCTAssertEqual(storage.string, expectedText(emulator, document))
        XCTAssertLessThan(rewritten, 12 * (TerminalEmulator.scrollbackLimit + 400), "rewrites are amortized")
    }

    func testBurstBetweenRendersRewritesOnlyTheWindow() {
        let emulator = TerminalEmulator(cols: 10, rows: 3)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        document.update(from: emulator.activeBuffer, storage: storage)
        emulator.feed(Data((0..<20_000).map { "\($0)\r\n" }.joined().utf8))
        let update = document.update(from: emulator.activeBuffer, storage: storage)
        XCTAssertLessThanOrEqual(update?.lineCount ?? .max, 3 + TerminalTextDocument.margin)
        XCTAssertEqual(storage.string, expectedText(emulator, document))
        XCTAssertEqual(document.lineCount, TerminalEmulator.scrollbackLimit + 3)
    }

    func testWindowStaysOnTheSameTextWhenNotFollowing() {
        let emulator = TerminalEmulator(cols: 10, rows: 3)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        for i in 0..<(TerminalEmulator.scrollbackLimit + 50) { feed(emulator, "\(i)\r\n") }
        document.update(from: emulator.activeBuffer, storage: storage)
        document.moveWindow(covering: 500..<520, storage: storage)
        XCTAssertEqual(storage.string, expectedText(emulator, document))
        let before = storage.string
        let start = document.window.lowerBound
        for i in 0..<25 { feed(emulator, "more \(i)\r\n") }
        document.update(from: emulator.activeBuffer, storage: storage, follow: false)
        XCTAssertEqual(document.droppedLines, 25)
        XCTAssertEqual(document.window.lowerBound, start - 25, "lines moved up in the document")
        XCTAssertEqual(storage.string, before, "the text did not change")
    }

    func testExtendingKeepsTheTextAndReportsWhatWentBeforeIt() {
        let emulator = TerminalEmulator(cols: 10, rows: 3)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        for i in 0..<1000 { feed(emulator, "\(i)\r\n") }
        document.update(from: emulator.activeBuffer, storage: storage)
        document.moveWindow(covering: 400..<420, storage: storage)
        let before = storage.string
        let inserted = document.extendWindow(covering: 100..<120, storage: storage)
        XCTAssertEqual(storage.string, expectedText(emulator, document))
        XCTAssertEqual((storage.string as NSString).substring(from: inserted).hasPrefix(before), true)
        document.extendWindow(covering: 0..<document.lineCount, storage: storage)
        XCTAssertEqual(storage.string, expectedText(emulator), "the whole document")
        XCTAssertTrue(document.isOversized)
    }

    func testNoChangeRewritesNothing() {
        let emulator = TerminalEmulator(cols: 10, rows: 3)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        feed(emulator, "abc")
        document.update(from: emulator.activeBuffer, storage: storage)
        XCTAssertNil(document.update(from: emulator.activeBuffer, storage: storage))
    }

    // MARK: Links (R-4)

    private func links(in storage: NSAttributedString) -> [(String, URL)] {
        var out: [(String, URL)] = []
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let url = value as? URL { out.append(((storage.string as NSString).substring(with: range), url)) }
        }
        return out
    }

    func testURLWrappedAcrossRowsIsOneLink() {
        let emulator = TerminalEmulator(cols: 20, rows: 4)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        feed(emulator, "go https://example.com/a/very/long/path ok")
        document.update(from: emulator.activeBuffer, storage: storage)
        let found = links(in: storage)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.1.absoluteString, "https://example.com/a/very/long/path")
        XCTAssertTrue(found.first?.0.contains("\n") ?? false, "the link spans the row break")
    }

    func testURLCompletedByLaterOutputIsRelinkedWhole() {
        let emulator = TerminalEmulator(cols: 10, rows: 4)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        feed(emulator, "http://a.b")
        document.update(from: emulator.activeBuffer, storage: storage)
        feed(emulator, "c/d/e")
        document.update(from: emulator.activeBuffer, storage: storage)
        XCTAssertEqual(links(in: storage).map(\.1.absoluteString), ["http://a.bc/d/e"])
    }

    func testOnlyWebLinksWithAScheme() {
        let detected = TerminalLinkDetector.links(in: "README.md main.rs ftp://x.org mailto:a@b.co www.x.com http://ok.test/p")
        XCTAssertEqual(detected.map(\.url.absoluteString), ["http://ok.test/p"])
        XCTAssertEqual(TerminalLinkDetector.links(in: "plain text"), [])
    }

    // Extending the window links what it loads, and a later render that
    // finds the cells unchanged leaves those links in place.
    func testExtendingTheWindowLinksTheLinesItLoads() {
        let emulator = TerminalEmulator(cols: 40, rows: 3)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSMutableAttributedString()
        feed(emulator, "see https://old.test/before\r\n")
        for i in 0..<400 { feed(emulator, "\(i)\r\n") }
        feed(emulator, "see https://new.test/after\r\n")
        document.update(from: emulator.activeBuffer, storage: storage)
        document.moveWindow(covering: 200..<210, storage: storage)
        XCTAssertEqual(links(in: storage).count, 0)

        document.extendWindow(covering: 0..<10, storage: storage)
        XCTAssertEqual(links(in: storage).map(\.1.absoluteString), ["https://old.test/before"], "above the window")
        document.extendWindow(covering: 395..<document.lineCount, storage: storage)
        XCTAssertEqual(links(in: storage).map(\.1.absoluteString),
                       ["https://old.test/before", "https://new.test/after"], "and below it")
        XCTAssertNil(document.update(from: emulator.activeBuffer, storage: storage, follow: false))
        XCTAssertEqual(links(in: storage).count, 2, "still linked after a render that changed nothing")
    }

    func testExtendingLinksAURLCrossingTheOldWindowEdge() {
        // Document rows 100…102 hold the URL, wrapped at ten columns.
        let url = "https://a.test/0123456789"
        let margin = TerminalTextDocument.margin
        func links(from first: Range<Int>, to second: Range<Int>) -> [String] {
            let emulator = TerminalEmulator(cols: 10, rows: 3)
            let document = TerminalTextDocument(styler: TerminalTextStyler())
            let storage = NSMutableAttributedString()
            for i in 0..<100 { feed(emulator, "\(i)\r\n") }
            feed(emulator, url + "\r\n")
            for i in 0..<300 { feed(emulator, "\(i)\r\n") }
            document.update(from: emulator.activeBuffer, storage: storage)
            document.moveWindow(covering: first, storage: storage)
            document.extendWindow(covering: second, storage: storage)
            return self.links(in: storage).map(\.1.absoluteString)
        }
        // The window starts on the URL's second row, then grows upward.
        XCTAssertEqual(links(from: (101 + margin)..<(102 + margin), to: (95 + margin)..<(96 + margin)), [url])
        // The window ends on the URL's second row, then grows downward.
        XCTAssertEqual(links(from: (101 - margin)..<(102 - margin), to: (110 - margin)..<(111 - margin)), [url])
    }

    func testRowBreakAfterABlankIsNotASoftWrap() {
        let detected = TerminalLinkDetector.links(in: "https://a.test/x \nmore")
        XCTAssertEqual(detected.map(\.url.absoluteString), ["https://a.test/x"])
    }

    // MARK: Styles (§6.2) and grid snapping (§6.1)

    private func attributes(_ text: String, cols: Int = 20) -> [NSAttributedString.Key: Any] {
        let emulator = TerminalEmulator(cols: cols, rows: 2)
        feed(emulator, text)
        let out = NSMutableAttributedString()
        TerminalTextStyler().append([emulator.activeBuffer.grid[0]], leadingNewline: false, to: out)
        return out.attributes(at: 0, effectiveRange: nil)
    }

    private func rgba(_ value: Any?) -> [Int] {
        guard let color = value as? UIColor else { return [] }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { Int(($0 * 255).rounded()) }
    }

    func testColorResolution() {
        XCTAssertEqual(rgba(attributes("\u{1B}[1;31mX")[.foregroundColor]), [255, 0, 0, 255], "bold brightens to palette 9")
        XCTAssertNil(attributes("X")[.backgroundColor], "default background is not painted")
        XCTAssertEqual(rgba(attributes("\u{1B}[44mX")[.backgroundColor]), [0, 0, 238, 255])
        let inverse = attributes("\u{1B}[7mX")
        XCTAssertEqual(rgba(inverse[.foregroundColor]), [0x20, 0x1E, 0x1A, 255])
        XCTAssertEqual(rgba(inverse[.backgroundColor]), [0xF2, 0xEA, 0xDF, 255])
        let hidden = attributes("\u{1B}[8;41mX")
        XCTAssertEqual(rgba(hidden[.foregroundColor]), rgba(hidden[.backgroundColor]))
        XCTAssertEqual(rgba(attributes("\u{1B}[2mX")[.foregroundColor]).last, 128, "dim halves the alpha")
        let decorated = attributes("\u{1B}[4;9mX")
        XCTAssertNotNil(decorated[.underlineStyle])
        XCTAssertNotNil(decorated[.strikethroughStyle])
        let bold = attributes("\u{1B}[1;3mX")[.font] as? UIFont
        XCTAssertEqual(bold, TerminalCellMetrics.shared.boldItalic)
    }

    func testStyleCacheIsBoundedAndEvictionKeepsColorsRight() {
        let styler = TerminalTextStyler()
        var peak = 0
        for i in 0..<(TerminalTextStyler.cacheLimit + 1500) {
            let emulator = TerminalEmulator(cols: 4, rows: 1)
            let (r, g, b) = (i & 0xFF, (i >> 8) & 0xFF, 7)
            feed(emulator, "\u{1B}[38;2;\(r);\(g);\(b)mX")
            let out = NSMutableAttributedString()
            styler.append([emulator.activeBuffer.grid[0]], leadingNewline: false, to: out)
            peak = max(peak, styler.cachedStyleCount)
            if i.isMultiple(of: 997) {
                XCTAssertEqual(Array(rgba(out.attribute(.foregroundColor, at: 0, effectiveRange: nil)).prefix(3)), [r, g, b])
            }
        }
        XCTAssertLessThanOrEqual(peak, TerminalTextStyler.cacheLimit)
    }

    func testGlyphsAreSnappedToTheGrid() {
        let metrics = TerminalCellMetrics.shared
        for (text, cells) in [("abcdef", 6), ("中文", 4), ("😀x", 3), ("한é", 3)] {
            let emulator = TerminalEmulator(cols: 10, rows: 1)
            feed(emulator, text)
            let line = Array(emulator.activeBuffer.grid[0].prefix(cells))
            let out = NSMutableAttributedString()
            TerminalTextStyler().append([line], leadingNewline: false, to: out)
            XCTAssertEqual(out.size().width, CGFloat(cells) * metrics.cellWidth, accuracy: 0.5, text)
        }
    }

    // MARK: Hosted canvas

    private func hostCanvas(_ emulator: TerminalEmulator, _ host: ChatScreenHost,
                            height: CGFloat = 600) -> (UIWindow, TerminalCanvasHostView)? {
        let window = host.host(TerminalCanvasView(emulator: emulator), width: 390, height: height)
        guard let canvas = TerminalKeyInputCharacterizationTests.find(TerminalCanvasHostView.self, in: window) else { return nil }
        return (window, canvas)
    }

    func testCursorOverlayFollowsTheGridAndHides() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 20, rows: 5)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host))
        let cursor = try XCTUnwrap(TerminalKeyInputCharacterizationTests.find(TerminalCursorView.self, in: canvas))
        let m = TerminalCellMetrics.shared
        feed(emulator, "\u{1B}[3;5H")
        host.settle(window, 0.2)
        XCTAssertEqual(cursor.frame, CGRect(x: 16 + 4 * m.cellWidth, y: 16 + 2 * m.cellHeight,
                                            width: m.cellWidth, height: m.cellHeight))
        XCTAssertFalse(cursor.isHidden)
        feed(emulator, "\u{1B}[5 q")
        host.settle(window, 0.2)
        XCTAssertEqual(cursor.shape, .bar)
        feed(emulator, "\u{1B}[?25l")
        host.settle(window, 0.2)
        XCTAssertTrue(cursor.isHidden, "DECTCEM off hides the cursor")
    }

    /// A fresh shell's prompt sits on the grid's first row. With the keyboard
    /// up, following must keep that row in view rather than scroll the empty
    /// rows under it to the top (iPhone Duo opened on a blank screen).
    func testPromptOnAShortScreenStaysVisibleWithTheKeyboardUp() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 30, rows: 16)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 300))
        let m = TerminalCellMetrics.shared
        let scroll = canvas.scrollView
        canvas.bottomObstruction = 160
        feed(emulator, "root@senko:~# ")
        host.settle(window, 0.3)
        let promptBottom = 16 + m.cellHeight
        XCTAssertLessThanOrEqual(promptBottom - scroll.contentOffset.y, 300 - 160, "prompt is above the keyboard")
        XCTAssertGreaterThanOrEqual(16 - scroll.contentOffset.y, 0, "prompt is not scrolled off the top")
        XCTAssertTrue(canvas.isAtBottom, "still following")
        XCTAssertEqual(emulator.scrollOffset, 0)
        let cursor = try XCTUnwrap(TerminalKeyInputCharacterizationTests.find(TerminalCursorView.self, in: canvas))
        XCTAssertFalse(cursor.isHidden)

        // Output that reaches the grid's last row follows to the real bottom.
        for i in 0..<40 { feed(emulator, "row \(i)\r\n") }
        host.settle(window, 0.3)
        let maxY = scroll.contentSize.height + scroll.contentInset.bottom - scroll.bounds.height
        XCTAssertEqual(scroll.contentOffset.y, maxY, accuracy: 1)
        XCTAssertEqual(emulator.scrollOffset, 0)
    }

    func testFollowsOutputAtTheBottomAndContentHeightIsExact() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 30, rows: 10)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 300))
        let m = TerminalCellMetrics.shared
        for i in 0..<600 { feed(emulator, "row \(i)\r\n") }
        host.settle(window, 0.3)
        let text = canvas.textView
        let scroll = canvas.scrollView
        let lines = CGFloat(emulator.activeBuffer.scrollback.count + emulator.rows)
        XCTAssertLessThanOrEqual(text.textStorage.string.split(separator: "\n", omittingEmptySubsequences: false).count,
                                 emulator.rows + TerminalTextDocument.margin + TerminalTextDocument.growth,
                                 "the storage holds a window, not the document")
        XCTAssertEqual(scroll.contentSize.height, 16 + lines * m.cellHeight, accuracy: 1)
        XCTAssertTrue(canvas.isAtBottom)
        XCTAssertEqual(emulator.scrollOffset, 0)

        // Scrolled back, new output leaves the view where it is and hides the cursor.
        scroll.setContentOffset(CGPoint(x: 0, y: 0), animated: false)
        host.settle(window, 0.1)
        XCTAssertGreaterThan(emulator.scrollOffset, 0)
        feed(emulator, "more\r\n")
        host.settle(window, 0.3)
        XCTAssertEqual(scroll.contentOffset.y, 0)
        let cursor = try XCTUnwrap(TerminalKeyInputCharacterizationTests.find(TerminalCursorView.self, in: canvas))
        XCTAssertTrue(cursor.isHidden)

        // The keyboard covering the bottom adds room instead of resizing the grid.
        canvas.scrollToBottom()
        canvas.bottomObstruction = 120
        host.settle(window, 0.1)
        XCTAssertTrue(canvas.isAtBottom)
        XCTAssertEqual(scroll.contentInset.bottom, 120)
    }

    /// The first visible line, read through the text system: a line must be
    /// laid out where its document position says.
    private func lineAtTop(of canvas: TerminalCanvasHostView) -> String {
        let text = canvas.textView
        let point = canvas.scrollView.convert(CGPoint(x: 20, y: canvas.scrollView.contentOffset.y + 2), to: text)
        guard let position = text.closestPosition(to: point) else { return "" }
        let offset = text.offset(from: text.beginningOfDocument, to: position)
        let string = text.textStorage.string as NSString
        return string.substring(with: string.lineRange(for: NSRange(location: offset, length: 0)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func testScrollingBackMovesTheWindowAndKeepsLinesInPlace() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 30, rows: 10)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 300))
        for i in 0..<1500 { feed(emulator, "row \(i)\r\n") }
        host.settle(window, 0.2)
        let text = canvas.textView
        let m = TerminalCellMetrics.shared
        for row in [1000, 700, 3, 1200] {
            canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 16 + CGFloat(row) * m.cellHeight), animated: false)
            host.settle(window, 0.05)
            XCTAssertEqual(lineAtTop(of: canvas), "row \(row)")
        }
        // Back at the bottom it follows output again, with the window on the tail.
        canvas.scrollToBottom()
        host.settle(window, 0.05)
        feed(emulator, "newest\r\n")
        host.settle(window, 0.2)
        XCTAssertTrue(canvas.isAtBottom)
        XCTAssertTrue(text.textStorage.string.contains("newest"))
    }

    func testScrolledBackViewStaysOnItsTextWhileOldLinesAreDropped() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 30, rows: 10)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 300))
        for i in 0..<(TerminalEmulator.scrollbackLimit + 20) { feed(emulator, "row \(i)\r\n") }
        host.settle(window, 0.2)
        let m = TerminalCellMetrics.shared
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 16 + 900 * m.cellHeight), animated: false)
        host.settle(window, 0.05)
        let top = lineAtTop(of: canvas)
        XCTAssertEqual(top, "row 911", "11 lines were dropped: 2020 lines and the empty row after them, less 10 grid rows and 2000 kept")
        for i in 0..<100 { feed(emulator, "more \(i)\r\n") }
        host.settle(window, 0.2)
        XCTAssertEqual(lineAtTop(of: canvas), top)
        XCTAssertEqual(canvas.scrollView.contentOffset.y, 16 + 800 * m.cellHeight, accuracy: 1)
    }

    func testSelectAllLoadsAndCopiesTheWholeDocument() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 12, rows: 4)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host))
        for i in 0..<1000 { feed(emulator, "line \(i)\r\n") }
        host.settle(window, 0.2)
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        canvas.textView.selectAll(nil)
        canvas.textView.copy(nil)
        XCTAssertEqual(UIPasteboard.general.string, expectedText(emulator))
        // Clearing the selection cuts the window back.
        canvas.textView.selectedRange = NSRange(location: 0, length: 0)
        canvas.scrollToBottom()
        host.settle(window, 0.2)
        XCTAssertLessThan(canvas.textView.textStorage.string.count, expectedText(emulator).count / 4)
        XCTAssertTrue(canvas.isAtBottom)
    }

    func testDraggingASelectionPastTheWindowKeepsItsText() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 30, rows: 10)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 300))
        for i in 0..<1500 { feed(emulator, "row \(i)\r\n") }
        host.settle(window, 0.2)
        let text = canvas.textView
        let string = text.textStorage.string as NSString
        let anchor = string.range(of: "row 1490")
        text.selectedRange = anchor
        let m = TerminalCellMetrics.shared
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 16 + 200 * m.cellHeight), animated: false)
        host.settle(window, 0.05)
        XCTAssertEqual((text.textStorage.string as NSString).substring(with: text.selectedRange), "row 1490")
        XCTAssertEqual(lineAtTop(of: canvas), "row 200")
        feed(emulator, "while frozen\r\n")
        host.settle(window, 0.1)
        XCTAssertFalse(text.textStorage.string.contains("while frozen"), "still frozen")
    }

    // Behaviour change: clearing the selection draws the latest state at once.
    func testClearingTheSelectionRendersWithoutNewOutput() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 8, rows: 2)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host))
        feed(emulator, "first")
        host.settle(window, 0.2)
        canvas.textView.selectedRange = NSRange(location: 0, length: 2)
        feed(emulator, "\r\nsecond")
        host.settle(window, 0.2)
        XCTAssertEqual(canvas.textView.text, "first   \n        ")
        canvas.textView.selectedRange = NSRange(location: 0, length: 0)
        host.settle(window, 0.2)
        XCTAssertEqual(canvas.textView.text, "first   \nsecond  ")
    }

    func testRemovedScreenReportsNoSize() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let window = host.host(TerminalCanvasView(emulator: TerminalEmulator(cols: 20, rows: 4)), width: 390, height: 600)
        let canvas = TerminalCanvasHostView(emulator: TerminalEmulator(cols: 20, rows: 4))
        var reports = 0
        canvas.onResize = { _, _ in reports += 1 }
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        window.addSubview(canvas)
        canvas.layoutIfNeeded()
        canvas.removeFromSuperview()
        host.settle(window, TerminalCanvasHostView.resizeDebounce + 0.2)
        XCTAssertEqual(reports, 0, "a closed screen must not resize a newer shell")
        window.addSubview(canvas)
        host.settle(window, TerminalCanvasHostView.resizeDebounce + 0.2)
        XCTAssertEqual(reports, 1, "coming back reports the size it missed")
    }

    /// iOS lays a backgrounded window out at other sizes for the app switcher, and ends an app that is slow then.
    func testHoldsStillInTheBackgroundAndCatchesUpOnReturn() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let window = host.host(Color.clear, width: 390, height: 600)
        let app = NotificationCenter()
        let emulator = TerminalEmulator(cols: 20, rows: 10)
        let canvas = TerminalCanvasHostView(emulator: emulator, notifications: app, isInBackground: false)
        var reports: [Int] = []
        canvas.onResize = { cols, _ in reports.append(cols) }
        canvas.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        window.addSubview(canvas)
        for i in 0..<200 { feed(emulator, "row \(i)\r\n") }
        let settled = TerminalCanvasHostView.resizeDebounce + 0.2
        host.settle(window, settled)
        XCTAssertTrue(canvas.isAtBottom)
        XCTAssertEqual(reports.count, 1)
        let renders = canvas.renderCount, offset = canvas.scrollView.contentOffset, height = canvas.scrollView.contentSize.height

        app.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        for size in [CGSize(width: 380, height: 200), CGSize(width: 250, height: 500)] {
            canvas.frame.size = size
            for i in 0..<50 { feed(emulator, "hidden \(i)\r\n") }
            host.settle(window, settled)
        }
        XCTAssertEqual(canvas.renderCount, renders, "nothing is drawn")
        // UIKit itself moves a scroll view back when a taller frame would show past its end.
        XCTAssertLessThanOrEqual(canvas.scrollView.contentOffset.y, offset.y, "the output isn't followed")
        XCTAssertEqual(canvas.scrollView.contentSize.height, height)
        XCTAssertEqual(reports.count, 1, "the shell isn't resized to a switcher snapshot")

        // Back at another size than it left with: the output is followed again.
        app.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        canvas.frame.size = CGSize(width: 350, height: 260)
        host.settle(window, settled)
        app.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        XCTAssertGreaterThan(canvas.renderCount, renders)
        XCTAssertTrue(canvas.isAtBottom)
        XCTAssertTrue(canvas.textView.textStorage.string.contains("hidden 49"))
        XCTAssertEqual(reports.count, 2)

        // Scrolled back when the app left: it stays there.
        canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 100), animated: false)
        host.settle(window, 0.1)
        app.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        feed(emulator, "more\r\n")
        app.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        host.settle(window, 0.3)
        XCTAssertEqual(canvas.scrollView.contentOffset.y, 100)
    }

    func testCopyPutsPlainRenderedText() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 6, rows: 2)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host))
        feed(emulator, "\u{1B}[31mab\u{1B}[0m中\r\nx")
        host.settle(window, 0.2)
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        canvas.textView.selectedRange = NSRange(location: 0, length: canvas.textView.textStorage.length)
        canvas.textView.copy(nil)
        XCTAssertEqual(UIPasteboard.general.string, "ab中  \nx     ")
    }

    // MARK: Timing (P-1 and output bursts)

    /// P-1: 2,000 lines, then 200 single-line updates; each render is timed.
    func testRenderCostDoesNotGrowWithScrollback() {
        let emulator = TerminalEmulator(cols: 80, rows: 24)
        let document = TerminalTextDocument(styler: TerminalTextStyler())
        let storage = NSTextStorage()
        for i in 0..<2000 { feed(emulator, "line \(i) " + String(repeating: "x", count: 60) + "\r\n") }
        let first = Date()
        document.update(from: emulator.activeBuffer, storage: storage)
        let initial = Date().timeIntervalSince(first)
        var times: [TimeInterval] = []
        for i in 0..<200 {
            feed(emulator, "update \(i)\r\n")
            let start = Date()
            document.update(from: emulator.activeBuffer, storage: storage)
            times.append(Date().timeIntervalSince(start))
        }
        XCTAssertEqual(storage.string, expectedText(emulator, document))
        times.sort()
        let median = times[times.count / 2], worst = times.last ?? 0
        print(String(format: "P-1 renderer: initial %.1f ms, median %.2f ms, worst %.2f ms per update",
                     initial * 1000, median * 1000, worst * 1000))
        XCTAssertLessThan(median, 0.008, "an update renders well inside a frame")
        // Not the worst case: a busy test host can stall any single update.
        XCTAssertLessThan(times[times.count * 95 / 100], 0.050)
    }

    /// P-1 through the container view, with the text system's layout forced
    /// inside the timing.
    func testHostedRenderCostWithFullScrollback() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 80, rows: 40)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 700))
        for i in 0..<2100 { feed(emulator, "line \(i) " + String(repeating: "x", count: 60) + "\r\n") }
        let text = canvas.textView
        func render() {
            canvas.renderNow()
            text.layoutManager.ensureLayout(for: text.textContainer)
            text.layoutIfNeeded()
        }
        let first = Date()
        render()
        let initial = Date().timeIntervalSince(first)
        var times: [TimeInterval] = []
        for i in 0..<200 {
            feed(emulator, "update \(i)\r\n")
            let start = Date()
            render()
            times.append(Date().timeIntervalSince(start))
        }
        host.settle(window, 0.1)
        XCTAssertTrue(canvas.isAtBottom)
        let m = TerminalCellMetrics.shared
        let lines = CGFloat(emulator.activeBuffer.scrollback.count + emulator.rows)
        XCTAssertEqual(canvas.scrollView.contentSize.height, 16 + lines * m.cellHeight, accuracy: 1, "exact height")
        times.sort()
        let median = times[times.count / 2], worst = times.last ?? 0
        print(String(format: "P-1 hosted: initial %.1f ms, median %.2f ms, worst %.2f ms per update",
                     initial * 1000, median * 1000, worst * 1000))
        XCTAssertLessThan(median, 0.008, "an update renders well inside a frame")
        // Not the worst case: a busy test host can stall any single update.
        XCTAssertLessThan(times[times.count * 95 / 100], 0.050)
    }

    /// Nonisolated: the relay calls `active` on the worker that appends.
    private nonisolated static func makeRelay(feeding emulator: TerminalEmulator) -> RuntimeTerminalOutput {
        nonisolated(unsafe) let target = emulator
        return RuntimeTerminalOutput(active: { true }, receive: { data in
            MainActor.assumeIsolated { target.feed(data) }
        })
    }

    private func feedOncePerTurn(_ emulator: TerminalEmulator, for duration: TimeInterval) -> Int {
        let end = Date().addingTimeInterval(duration)
        var feeds = 0
        while Date() < end {
            feed(emulator, "turn \(feeds)\r\n")
            feeds += 1
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.0005))
        }
        return feeds
    }

    // §6.4: output that arrives faster than frames does not render per feed.
    func testRenderingIsCoalescedAndThrottled() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 40, rows: 10)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host))
        host.settle(window, 0.1)
        var before = canvas.renderCount
        for i in 0..<500 { feed(emulator, "same turn \(i)\r\n") }
        XCTAssertEqual(canvas.renderCount, before, "nothing renders inside the turn")
        host.settle(window, 0.1)
        XCTAssertEqual(canvas.renderCount, before + 1, "500 feeds in one turn render once")
        XCTAssertTrue(canvas.textView.textStorage.string.contains("same turn 499"))

        // One feed per run-loop turn for 0.2 s: at most one render per frame.
        before = canvas.renderCount
        let feeds = feedOncePerTurn(emulator, for: 0.2)
        host.settle(window, 0.1)
        XCTAssertGreaterThan(feeds, 10, "the output kept coming")
        XCTAssertLessThanOrEqual(canvas.renderCount - before, Int(0.35 / TerminalCanvasHostView.minRenderInterval) + 2)
        XCTAssertTrue(canvas.textView.textStorage.string.contains("turn \(feeds - 1)"), "the end state is drawn")
    }

    func testLargeOutputBurstKeepsTheMainThreadResponsive() async throws {
        try await runBurst(scrolledBack: false)
    }

    func testLargeOutputBurstWhileScrolledBackKeepsTheMainThreadResponsive() async throws {
        try await runBurst(scrolledBack: true)
    }

    /// A 4 MiB burst through the real relay into a hosted canvas: the main
    /// thread keeps turning (heartbeat gaps are measured) and the end state
    /// is fully rendered.
    private func runBurst(scrolledBack: Bool) async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 80, rows: 40)
        let (window, canvas) = try XCTUnwrap(hostCanvas(emulator, host, height: 700))
        if scrolledBack {
            for i in 0..<500 { feed(emulator, "before \(i)\r\n") }
            host.settle(window, 0.2)
            canvas.scrollView.setContentOffset(CGPoint(x: 0, y: 1000), animated: false)
            host.settle(window, 0.05)
            XCTAssertFalse(canvas.isAtBottom)
        }

        let line = String(repeating: "0123456789", count: 7) + "\r\n"
        let chunk = Data(String(repeating: line, count: 900).utf8) // ~64 KiB
        let chunks = 64
        let relay = Self.makeRelay(feeding: emulator)
        final class Gaps: @unchecked Sendable { var all: [TimeInterval] = []; var last = Date() }
        let gaps = Gaps()
        let heartbeat = Timer.scheduledTimer(withTimeInterval: 0.005, repeats: true) { _ in
            let now = Date()
            gaps.all.append(now.timeIntervalSince(gaps.last))
            gaps.last = now
        }
        defer { heartbeat.invalidate() }
        let started = Date()
        let producer = Thread {
            for _ in 0..<chunks { relay.append(chunk) }
            relay.append(Data("done\r\n".utf8))
        }
        producer.start()
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            // Yield to the main queue: the relay delivers there.
            try await Task.sleep(for: .milliseconds(5))
            if producer.isFinished,
               emulator.activeBuffer.grid.contains(where: { TerminalTextStyler.text(of: $0).hasPrefix("done") }) {
                break
            }
        }
        heartbeat.invalidate()
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 55, "the burst finished")
        host.settle(window, 0.2)
        XCTAssertLessThanOrEqual(canvas.textView.textStorage.string.split(separator: "\n").count,
                                 emulator.rows + TerminalTextDocument.margin + TerminalTextDocument.growth)
        if scrolledBack {
            XCTAssertFalse(canvas.isAtBottom, "the view stays scrolled back")
            canvas.scrollToBottom()
            host.settle(window, 0.2)
        }
        XCTAssertTrue(canvas.textView.textStorage.string.hasSuffix(expectedText(emulator).suffix(2000)))
        XCTAssertTrue(canvas.isAtBottom)
        let sorted = gaps.all.sorted()
        let typical = sorted[sorted.count / 2], worst = sorted.last ?? 0
        print(String(format: "Burst (scrolled back: %d): %d KiB in %.2f s, main-thread gap median %.1f ms, worst %.1f ms",
                     scrolledBack ? 1 : 0, chunks * chunk.count / 1024, elapsed, typical * 1000, worst * 1000))
        // A busy test host can add a one-off stall; a hang would be seconds.
        XCTAssertLessThan(typical, 0.15, "the main thread keeps turning through the burst")
        XCTAssertLessThan(worst, 1, "the main thread never hangs")
    }
}
