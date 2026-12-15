import UIKit
import XCTest
@testable import Senko

/// Chat spec part C (§C.6.2–C.6.3, test gaps C.12 11–15): the SwiftMath
/// renderer, its Unicode fallback and the batched render scheduler.
@MainActor
final class ChatMathCharacterizationTests: XCTestCase {

    // MARK: - Pixel helpers (observation only)

    /// RGBA bytes of an image drawn into an sRGB bitmap.
    private func rgba(_ image: UIImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (bytes, w, h)
    }

    /// Mean un-premultiplied brightness (0…1) of clearly opaque pixels.
    private func inkBrightness(_ image: UIImage) -> Double? {
        guard let px = rgba(image) else { return nil }
        var sum = 0.0, n = 0.0
        for i in stride(from: 0, to: px.bytes.count, by: 4) where px.bytes[i + 3] > 200 {
            let a = Double(px.bytes[i + 3])
            sum += (Double(px.bytes[i]) + Double(px.bytes[i + 1]) + Double(px.bytes[i + 2])) / (3 * a)
            n += 1
        }
        return n > 0 ? sum / n : nil
    }

    private func samePixels(_ a: UIImage?, _ b: UIImage?, file: StaticString = #filePath, line: UInt = #line) {
        guard let a, let b, let pa = rgba(a), let pb = rgba(b) else {
            return XCTFail("missing image", file: file, line: line)
        }
        XCTAssertEqual(pa.width, pb.width, "width", file: file, line: line)
        XCTAssertEqual(pa.height, pb.height, "height", file: file, line: line)
        XCTAssertTrue(pa.bytes == pb.bytes, "pixels differ", file: file, line: line)
    }

    private var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    // MARK: - render / renderFallback

    func testCJKIsDeclinedByRenderAndHandledByTheBoundedFallback() throws {
        XCTAssertNil(SwiftMathRenderer.render(latex: "\\text{中文}", displayMode: false, fontSize: 17))
        let fallback = try XCTUnwrap(SwiftMathRenderer.renderFallback(latex: "\\text{中文}", displayMode: false, fontSize: 17))
        XCTAssertLessThanOrEqual(fallback.image.size.height, 202)
        XCTAssertEqual(fallback.baselineFromBottom, 0, "fallback reports an unknown baseline")
        XCTAssertEqual(fallback.size, fallback.image.size)
    }

    func testInlineRenderReportsABaselineAndAMinimumHeight() throws {
        let result = try XCTUnwrap(SwiftMathRenderer.render(latex: "x", displayMode: false, fontSize: 17))
        XCTAssertGreaterThan(result.baselineFromBottom, 0)
        XCTAssertGreaterThanOrEqual(result.image.size.height, 9)
        XCTAssertEqual(result.size, result.image.size)
        XCTAssertEqual(result.size.height, result.size.height.rounded(.up), "bitmap height is a whole number of points")
    }

    func testUnparseableLatexReturnsNil() {
        XCTAssertNil(SwiftMathRenderer.render(latex: "\\frac{", displayMode: true, fontSize: 17))
        XCTAssertNil(SwiftMathRenderer.renderFallback(latex: "   ", displayMode: false, fontSize: 17),
                     "an empty conversion has no fallback")
    }

    func testFallbackUnicodeConversionGoldens() {
        func fb(_ latex: String) -> UIImage? {
            SwiftMathRenderer.renderFallback(latex: latex, displayMode: false, fontSize: 17)?.image
        }
        // `x^2` draws exactly as the literal `x²`.
        samePixels(fb("x^2"), fb("x²"))
        // A trailing caret is dropped.
        samePixels(fb("a^"), fb("a"))
        // `\circ` is a degree sign; scripted, it is no wider than an unscripted `H°`
        // (a literal caret would make it wider).
        samePixels(fb("H^\\circ"), fb("H^{°}"))
        if let scripted = fb("H^\\circ"), let plain = fb("H°") {
            XCTAssertLessThanOrEqual(scripted.size.width, plain.size.width)
        } else {
            XCTFail("fallback images missing")
        }
        // Commands become glyphs and wrappers are unwrapped.
        samePixels(fb("\\alpha \\leq \\beta"), fb("α ≤ β"))
        samePixels(fb("\\frac{a}{b}"), fb("a/b"))
        samePixels(fb("\\sqrt{x}"), fb("√(x)"))
        samePixels(fb("\\text{abc}"), fb("abc"))
    }

    func testDarkAndLightRendersAreCachedSeparatelyAndInkFollowsTheTheme() throws {
        let window = try XCTUnwrap(keyWindow, "the hosted test app has a key window")
        let saved = window.overrideUserInterfaceStyle
        defer { window.overrideUserInterfaceStyle = saved }
        let latex = "y = mx + b_{\(UUID().uuidString.prefix(4).filter(\.isLetter))}"

        window.overrideUserInterfaceStyle = .light
        let light = try XCTUnwrap(SwiftMathRenderer.render(latex: latex, displayMode: true, fontSize: 17))
        window.overrideUserInterfaceStyle = .dark
        let dark = try XCTUnwrap(SwiftMathRenderer.render(latex: latex, displayMode: true, fontSize: 17))
        XCTAssertFalse(light === dark, "a theme flip must not serve the other theme's cache entry")

        let darkInk = try XCTUnwrap(inkBrightness(dark.image))
        let lightInk = try XCTUnwrap(inkBrightness(light.image))
        XCTAssertGreaterThan(darkInk, 0.5, "glyphs on dark are light, not black")
        XCTAssertLessThan(lightInk, 0.5)

        // Same style again → the cached result.
        let darkAgain = try XCTUnwrap(SwiftMathRenderer.render(latex: latex, displayMode: true, fontSize: 17))
        XCTAssertTrue(darkAgain === dark)
    }

    // MARK: - MathRenderScheduler

    func testSchedulerDrainsInBatchesOfFourOnMainAndSkipsDeallocated() {
        var turns: [Int] = []   // renders per main-queue turn
        var turnOpen = false
        var allOnMain = true
        let done = expectation(description: "nine renders")
        done.expectedFulfillmentCount = 9

        let attachments: [MathAttachment] = (0..<9).map { i in
            MathAttachment(latex: "x_{\(i)}", isBlock: false, theme: SelectableMarkdownTheme())
        }
        for a in attachments {
            a.onLoad = {
                allOnMain = allOnMain && Thread.isMainThread
                if !turnOpen {
                    turnOpen = true
                    turns.append(0)
                    DispatchQueue.main.async { turnOpen = false }
                }
                turns[turns.count - 1] += 1
                done.fulfill()
            }
        }
        // Enqueue from a background thread; the main queue is blocked meanwhile,
        // so every hop is queued before the first drain. The first item is
        // released before any drain runs: it must be skipped.
        let sendable = UncheckedBox(attachments)
        DispatchQueue.global().sync {
            MathRenderScheduler.shared.enqueue(MathAttachment(latex: "ghost", isBlock: false, theme: SelectableMarkdownTheme()))
            for a in sendable.value { MathRenderScheduler.shared.enqueue(a) }
        }

        wait(for: [done], timeout: 10)
        XCTAssertTrue(allOnMain)
        XCTAssertEqual(turns, [4, 4, 1])
        XCTAssertEqual(attachments.filter { $0.renderedImage != nil }.count, 9)
    }
}

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
