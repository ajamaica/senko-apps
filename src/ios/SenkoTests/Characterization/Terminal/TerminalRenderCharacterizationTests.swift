import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// TF0 §6 / §15.3 "Renderer": metrics, palette, the rendered document and the
/// selection freeze, through the hosted canvas.
@MainActor
final class TerminalRenderCharacterizationTests: XCTestCase {

    // R-1. The cell size itself is device-dependent (font metrics); only its
    // integrality and the font choice are pinned.
    func testCellMetricsAreIntegralAndPositive() {
        let m = TerminalCellMetrics.shared
        XCTAssertGreaterThan(m.cellWidth, 0)
        XCTAssertGreaterThan(m.cellHeight, 0)
        XCTAssertEqual(m.cellWidth, m.cellWidth.rounded())
        XCTAssertEqual(m.cellHeight, m.cellHeight.rounded())
        XCTAssertEqual(TerminalCellMetrics.fontName, "Menlo")
        XCTAssertEqual(TerminalCellMetrics.fontSize, 12)
    }

    // §6.2
    func testPaletteValues() {
        func rgb(_ c: UIColor) -> [Int] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b].map { Int(($0 * 255).rounded()) }
        }
        let p = TerminalPalette.colors
        XCTAssertEqual(p.count, 256)
        let base: [[Int]] = [[0, 0, 0], [205, 0, 0], [0, 205, 0], [205, 205, 0], [0, 0, 238], [205, 0, 205],
                             [0, 205, 205], [229, 229, 229], [127, 127, 127], [255, 0, 0], [0, 255, 0],
                             [255, 255, 0], [92, 92, 255], [255, 0, 255], [0, 255, 255], [255, 255, 255]]
        XCTAssertEqual((0..<16).map { rgb(p[$0]) }, base)
        XCTAssertEqual(rgb(p[16]), [0, 0, 0])
        XCTAssertEqual(rgb(p[17]), [0, 0, 95])
        XCTAssertEqual(rgb(p[196]), [255, 0, 0])
        XCTAssertEqual(rgb(p[231]), [255, 255, 255])
        XCTAssertEqual(rgb(p[232]), [8, 8, 8])
        XCTAssertEqual(rgb(p[255]), [238, 238, 238])
        XCTAssertEqual(rgb(TerminalPalette.defaultForeground), [0xF2, 0xEA, 0xDF])
        XCTAssertEqual(rgb(TerminalPalette.defaultBackground), [0x20, 0x1E, 0x1A])
        // Bold brightens palette 0–7 foregrounds only.
        XCTAssertEqual(rgb(TerminalPalette.resolve(.indexed(1), isForeground: true, bold: true)), [255, 0, 0])
        XCTAssertEqual(rgb(TerminalPalette.resolve(.indexed(9), isForeground: true, bold: true)), [255, 0, 0])
        XCTAssertEqual(rgb(TerminalPalette.resolve(.indexed(1), isForeground: false, bold: true)), [205, 0, 0])
        XCTAssertEqual(rgb(TerminalPalette.resolve(.rgb(1, 2, 3), isForeground: true)), [1, 2, 3])
    }

    private func hostCanvas(_ emulator: TerminalEmulator, _ host: ChatScreenHost) -> (UIWindow, TerminalTextView)? {
        let window = host.host(TerminalCanvasView(emulator: emulator), width: 390, height: 600)
        guard let text = TerminalKeyInputCharacterizationTests.find(TerminalTextView.self, in: window) else { return nil }
        return (window, text)
    }

    /// The text view is brought up to date on demand, as a touch does it.
    private static func canvas(of text: TerminalTextView) -> TerminalCanvasHostView? {
        text.superview?.superview as? TerminalCanvasHostView
    }

    // R-2 / §6.3: scrollback then grid rows, trailers skipped, blanks as
    // spaces, no final newline. (Text only; glyph geometry is device-dependent.)
    func testRenderedDocumentSkipsTrailers() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 3, rows: 2)
        let (window, text) = try XCTUnwrap(hostCanvas(emulator, host))
        emulator.feed(Data("old\r\n中x\r\nab".utf8))
        host.settle(window, 0.4)
        Self.canvas(of: text)?.syncGhost()
        XCTAssertEqual(text.text, "old\n中x\nab ")
    }

    // R-3 / §6.4: a non-empty selection blocks re-render.
    func testSelectionFreezesRendering() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 8, rows: 2)
        let (window, text) = try XCTUnwrap(hostCanvas(emulator, host))
        emulator.feed(Data("first".utf8))
        host.settle(window, 0.4)
        Self.canvas(of: text)?.syncGhost()
        XCTAssertEqual(text.text, "first   \n        ")
        text.selectedRange = NSRange(location: 0, length: 3)
        emulator.feed(Data("\r\nsecond".utf8))
        host.settle(window, 0.4)
        Self.canvas(of: text)?.syncGhost()
        XCTAssertEqual(text.text, "first   \n        ", "frozen while selecting")
        text.selectedRange = NSRange(location: 0, length: 0)
        emulator.feed(Data("!".utf8))
        host.settle(window, 0.4)
        Self.canvas(of: text)?.syncGhost()
        XCTAssertEqual(text.text, "first   \nsecond! ")
    }

    // §6.6: the edit menu offers Copy, Select All and (with text) Paste only.
    func testEditMenuActions() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator(cols: 20, rows: 3)
        let (_, text) = try XCTUnwrap(hostCanvas(emulator, host))
        let saved = UIPasteboard.general.string
        defer { UIPasteboard.general.string = saved ?? "" }
        UIPasteboard.general.string = "x"
        XCTAssertTrue(text.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        XCTAssertFalse(text.canPerformAction(#selector(UIResponderStandardEditActions.cut(_:)), withSender: nil))
        XCTAssertFalse(text.canPerformAction(#selector(UIResponderStandardEditActions.delete(_:)), withSender: nil))
        XCTAssertFalse(text.canPerformAction(NSSelectorFromString("_share:"), withSender: nil))
    }

    private static func burst(_ window: UIWindow) {
        for i in 0..<10 {
            window.frame = CGRect(x: 0, y: 0, width: 300 + CGFloat(i) * 7, height: 500)
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    // R-5 / §6.8: a burst of bounds changes reports one size after 0.4 s.
    func testResizeReportIsDebounced() async throws {
        let host = ChatScreenHost()
        try await host.waitForScene()
        defer { host.tearDown() }
        let emulator = TerminalEmulator()
        var reports: [[Int]] = []
        let window = host.host(TerminalCanvasView(emulator: emulator, onResize: { reports.append([$0, $1]) }),
                               width: 390, height: 600, settleFor: 1.0)
        let initial = reports.count
        XCTAssertLessThanOrEqual(initial, 1)
        let m = TerminalCellMetrics.shared
        Self.burst(window)
        XCTAssertEqual(reports.count, initial, "nothing reported during the burst")
        host.settle(window, 0.8)
        XCTAssertEqual(reports.count, initial + 1)
        let last = try XCTUnwrap(reports.last)
        // The values depend on the device's font metrics; the canvas only reports,
        // resizing the emulator is the host's job.
        XCTAssertTrue(last.allSatisfy { $0 >= 1 })
        XCTAssertEqual([emulator.cols, emulator.rows], [80, 24], "the canvas does not resize the emulator itself")
        XCTAssertGreaterThan(m.cellWidth, 0)
    }
}
