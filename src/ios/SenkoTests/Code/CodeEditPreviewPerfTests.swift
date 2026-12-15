import XCTest
import SwiftUI
import UIKit
@testable import Senko

/// iOS-C fix round 1 (I1): the largest preview the engine lists (2,000 changes, 4 MiB of their text) opens and scrolls
/// without holding the main thread: the display text is prepared once, off the main thread, and the list is drawn lazily.
/// Figures are local (`Senko Code Tests` simulator, debug build), canvas layout times, not frame times.
@MainActor
final class CodeEditPreviewPerfTests: XCTestCase {
    /// 2,000 changes over 20 files, each side's new text ~2 KiB on 40 lines (4 MiB in all), every 50th change with a
    /// bidi override to escape.
    nonisolated static func worstCase() -> CodeEditPreview {
        let line = String(repeating: "x", count: 51)
        var files: [CodeEditPreview.File] = []
        for f in 0..<20 {
            var changes: [CodeEditPreview.Change] = []
            for c in 0..<100 {
                var text = (0..<40).map { _ in line }.joined(separator: "\n")
                if c % 50 == 0 { text += "\u{202E}" }
                changes.append(CodeEditPreview.Change(start: CodePos(line: UInt32(c), col: 0), end: CodePos(line: UInt32(c), col: 3),
                                                      old: "old", new: text))
            }
            files.append(CodeEditPreview.File(path: "pkg/file\(f).py", open: f == 0, changes: changes))
        }
        return CodeEditPreview(preview: "p", files: files)
    }

    func testWorstCasePreviewOpensAndScrollsWithoutHoldingTheMainThread() async throws {
        let preview = Self.worstCase()
        XCTAssertEqual(preview.editCount, 2_000)
        XCTAssertGreaterThan(preview.files.flatMap(\.changes).reduce(0) { $0 + $1.new.utf8.count }, 4_000_000)
        let gate = CodeEditPreviewGate()
        // Prepared off the main thread (escaping and splitting 4 MiB), then shown.
        let started = ContinuousClock.now
        let display = try await CodeLanguageService.offMain { CodeEditPreviewDisplay(Self.worstCase()) }.get()
        let prepare = ContinuousClock.now - started
        gate.show(preview, display: display)
        // On the main thread: the sheet's first layout.
        let shown = ContinuousClock.now
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: CodeEditPerfHost.sheet(gate: gate))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        let open = ContinuousClock.now - shown
        let scroll = try XCTUnwrap(Self.scrollView(in: host.view), "the sheet's scroll view")
        // Each step: a screen and a half further, then the main thread's whole turn (SwiftUI makes the rows that came
        // into view, lays them out and draws them).
        let steps = Self.scrollSteps(scroll, host: host.view)
        let sorted = steps.sorted()
        let p95 = sorted[Int(Double(sorted.count) * 0.95) - 1], worst = sorted.last!
        print("PERF preview prepare(off main) \(prepare) open(main) \(open) scroll p95 \(p95) max \(worst) rows \(display.items.count)")
        XCTAssertLessThan(open, .milliseconds(500), "the main thread's first layout")
        XCTAssertLessThan(p95, .milliseconds(50), "scroll step p95")
        window.isHidden = true
    }

    /// Each step: a screen and a half further, then the main thread's whole turn (SwiftUI makes the rows that came into
    /// view, lays them out and draws them).
    static func scrollSteps(_ scroll: UIScrollView, host: UIView) -> [Duration] {
        var steps: [Duration] = []
        for step in 1...80 {
            let begin = ContinuousClock.now
            scroll.contentOffset = CGPoint(x: 0, y: CGFloat(step) * 1_200)
            host.setNeedsLayout()
            host.layoutIfNeeded()
            CATransaction.flush()
            RunLoop.current.run(until: Date())
            steps.append(ContinuousClock.now - begin)
        }
        return steps
    }

    /// One change whose new text is a single 1 MB line: drawn in pieces cut by length as well as by lines, so no piece
    /// is one enormous text row; joined, the pieces are exactly the escaped text.
    func testOneMegabyteSingleLineIsCutAndOpensQuickly() async throws {
        let line = String(repeating: "abcdefgh", count: 131_072) + "\u{202E}"
        let preview = CodeEditPreview(preview: "p", files: [CodeEditPreview.File(path: "big.py", open: true, changes: [
            CodeEditPreview.Change(start: CodePos(line: 0, col: 0), end: CodePos(line: 0, col: 1), old: "x", new: line)])])
        let started = ContinuousClock.now
        let display = try await CodeLanguageService.offMain { CodeEditPreviewDisplay(preview) }.get()
        let prepare = ContinuousClock.now - started
        let pieces = display.items.compactMap { if case .text(_, _, false, _, let shown) = $0.row { return shown } else { return nil } }
        XCTAssertGreaterThan(pieces.count, 100, "cut by length too")
        XCTAssertLessThanOrEqual(pieces.map(\.count).max() ?? 0, CodeEditPreviewDisplay.chunkCharacters + 16, "no piece far over the cut")
        XCTAssertEqual(pieces.joined(), CodeVisibleText.plain(line), "joined, exactly the escaped text")
        let gate = CodeEditPreviewGate()
        gate.show(preview, display: display)
        let shown = ContinuousClock.now
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIHostingController(rootView: CodeEditPerfHost.sheet(gate: gate))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        let open = ContinuousClock.now - shown
        let scroll = try XCTUnwrap(Self.scrollView(in: host.view))
        let steps = Self.scrollSteps(scroll, host: host.view).sorted()
        print("PERF single 1 MB line: prepare(off main) \(prepare) open(main) \(open) scroll p95 \(steps[Int(Double(steps.count) * 0.95) - 1]) max \(steps.last!) pieces \(pieces.count)")
        XCTAssertLessThan(open, .milliseconds(500))
        window.isHidden = true
    }

    /// The read gate's end marker inside the edit sheets' scaffold: under the pinned footer it is NOT on screen for the
    /// person, so it must not count as seen; above it, it must.
    func testEndMarkerUnderTheFooterIsNotSeen() async throws {
        final class Box { var visible: Bool? }
        func marker(at height: CGFloat) async throws -> Bool? {
            let box = Box()
            let sheet = SenkoSheetScaffold(title: "Rename symbol", closeID: "x", close: {}) {
                Color.clear.frame(height: height)
                CodeEditEndMarker { box.visible = $0 }
            } footer: {
                Color.gray.frame(height: 320)
            }
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            let host = UIHostingController(rootView: sheet)
            window.rootViewController = host
            window.makeKeyAndVisible()
            for _ in 0..<10 {
                host.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
            }
            window.isHidden = true
            return box.visible
        }
        let above = try await marker(at: 150)
        XCTAssertEqual(above, true, "above the footer: seen")
        let under = try await marker(at: 600)
        XCTAssertNotEqual(under, true, "under the footer: not seen")
    }

    static func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > 2_000 { return scroll }
        for sub in view.subviews { if let found = scrollView(in: sub) { return found } }
        return nil
    }
}

/// The preview sheet as the rename sheet lays it out (the scaffold's scroll view and stack).
@MainActor
enum CodeEditPerfHost {
    static func show(_ preview: CodeEditPreview, in gate: CodeEditPreviewGate) async {
        await gate.show(preview)
    }

    static func sheet(gate: CodeEditPreviewGate) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let preview = gate.preview { CodeEditPreviewView(gate: gate, preview: preview) }
            }
            .padding(.horizontal, 20)
        }
    }
}
