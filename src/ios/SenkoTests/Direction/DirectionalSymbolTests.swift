import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The forward/backward SF Symbols the right-to-left pass switched to: each must exist, and each must draw differently
/// under a right-to-left layout direction (that is the point of choosing it over a left/right name).
@MainActor
final class DirectionalSymbolTests: XCTestCase {
    static let introduced = [
        "chevron.forward", "chevron.backward", "chevron.compact.forward",
        "arrow.forward", "arrow.backward", "arrow.forward.square",
        "arrow.up.forward", "arrow.up.forward.square", "arrow.up.forward.circle.fill",
        "arrow.up.backward", "arrow.up.backward.circle",
        "arrowshape.turn.up.backward", "arrowshape.turn.up.backward.fill", "arrowshape.turn.up.forward",
        "square.stack.3d.down.forward", "rectangle.portrait.and.arrow.forward",
        "bubble", "bubble.fill",
        SenkoIntroduction.skipSymbol, // onboarding Skip (RTL tour)
    ]

    func testEverySymbolExists() {
        for name in Self.introduced {
            XCTAssertNotNil(UIImage(systemName: name), name)
        }
    }

    func testEverySymbolMirrorsInRightToLeft() throws {
        for name in Self.introduced {
            let ltr = try pixels(name, .leftToRight)
            let rtl = try pixels(name, .rightToLeft)
            XCTAssertNotEqual(ltr, rtl, "\(name) draws the same in both directions")
        }
    }

    /// Control for the harness: transport stays put ("play" points right everywhere).
    func testPlayDoesNotMirror() throws {
        XCTAssertEqual(try pixels("play.fill", .leftToRight), try pixels("play.fill", .rightToLeft))
    }

    /// `mirroredInRightToLeft()` draws a one-sided glyph as-is in left-to-right and flipped in right-to-left.
    func testMirroredInRightToLeftFlipsOnlyInRightToLeft() throws {
        let plain = try bitmap(Image(systemName: "hand.point.up.left"), .leftToRight)
        let ltr = try bitmap(Image(systemName: "hand.point.up.left").mirroredInRightToLeft(), .leftToRight)
        let rtl = try bitmap(Image(systemName: "hand.point.up.left").mirroredInRightToLeft(), .rightToLeft)
        XCTAssertLessThan(difference(ltr.raw, plain.raw), 1, "changed in left-to-right")
        XCTAssertLessThan(difference(rtl.raw, plain.mirrored()), 1, "not mirrored in right-to-left")
        XCTAssertGreaterThan(difference(rtl.raw, plain.raw), 5, "glyph is too symmetric to prove anything")
    }

    /// Collapsed points to the end of the line (right in LTR, left in RTL); expanded points down in both.
    func testDisclosureChevron() throws {
        let collapsedLTR = try pointing(bitmap(disclosureChevron(expanded: false), .leftToRight))
        let collapsedRTL = try pointing(bitmap(disclosureChevron(expanded: false), .rightToLeft))
        let expandedLTR = try pointing(bitmap(disclosureChevron(expanded: true), .leftToRight))
        let expandedRTL = try pointing(bitmap(disclosureChevron(expanded: true), .rightToLeft))
        XCTAssertGreaterThan(collapsedLTR.x, 0.3, "collapsed LTR should point right, got \(collapsedLTR)")
        XCTAssertLessThan(collapsedRTL.x, -0.3, "collapsed RTL should point left, got \(collapsedRTL)")
        for (name, p) in [("LTR", expandedLTR), ("RTL", expandedRTL)] {
            XCTAssertGreaterThan(p.y, 0.3, "expanded \(name) should point down, got \(p)")
            XCTAssertLessThan(abs(p.x), 0.15, "expanded \(name) should not lean sideways, got \(p)")
        }
    }

    /// Home's own forward glyphs (the Ask Senko send arrow, "View all") are asset images, which the symbol check can't
    /// see: their catalog entries are marked left-to-right, so they point to the end of the line in both directions.
    func testHomeForwardAssetsPointToTheEndOfTheLine() throws {
        func glyph(_ name: String) -> some View {
            Image(name).renderingMode(.template).resizable().scaledToFit().frame(width: 40, height: 40)
        }
        // The chevron's tip is on its middle row; the arrow's head adds ink on the side it points to.
        let chevronLTR = try pointing(bitmap(glyph("HomeChevron"), .leftToRight)).x
        let chevronRTL = try pointing(bitmap(glyph("HomeChevron"), .rightToLeft)).x
        XCTAssertGreaterThan(chevronLTR, 0.3, "HomeChevron should point right in LTR, got \(chevronLTR)")
        XCTAssertLessThan(chevronRTL, -0.3, "HomeChevron should point left in RTL, got \(chevronRTL)")
        let arrowLTR = try inkLean(bitmap(glyph("HomeArrow"), .leftToRight))
        let arrowRTL = try inkLean(bitmap(glyph("HomeArrow"), .rightToLeft))
        XCTAssertGreaterThan(arrowLTR, 0.05, "HomeArrow should point right in LTR, got \(arrowLTR)")
        XCTAssertLessThan(arrowRTL, -0.05, "HomeArrow should point left in RTL, got \(arrowRTL)")
    }

    /// Onboarding Skip goes to the end of the line: its arrow points right in LTR and left in RTL.
    func testOnboardingSkipPointsToTheEndOfTheLine() throws {
        let glyph = Image(systemName: SenkoIntroduction.skipSymbol)
        XCTAssertGreaterThan(try inkLean(bitmap(glyph, .leftToRight)), 0.05)
        XCTAssertLessThan(try inkLean(bitmap(glyph, .rightToLeft)), -0.05)
    }

    /// The mean x of all ink, from -1 (left edge of its ink box) to 1 (right edge).
    private func inkLean(_ pixels: DirectionPixels) throws -> Double {
        var xs: [Int] = []
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where (pixels.rgb(x: x, y: y)?.0 ?? 255) < 128 { xs.append(x) }
        }
        let minX = try XCTUnwrap(xs.min()), maxX = try XCTUnwrap(xs.max())
        let mid = Double(minX + maxX) / 2
        return (Double(xs.reduce(0, +)) / Double(xs.count) - mid) / max(Double(maxX - minX) / 2, 1)
    }

    /// Where a chevron's tip is, from -1 to 1 on each axis of its ink box (+x right, +y down). The tip is the ink on
    /// the middle row (for x) or middle column (for y); a chevron's two arms average out on the other axis.
    private func pointing(_ pixels: DirectionPixels) throws -> (x: Double, y: Double) {
        var ink: [(Int, Int)] = []
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where (pixels.rgb(x: x, y: y)?.0 ?? 255) < 128 { ink.append((x, y)) }
        }
        let xs = ink.map(\.0), ys = ink.map(\.1)
        let minX = try XCTUnwrap(xs.min()), maxX = try XCTUnwrap(xs.max())
        let minY = try XCTUnwrap(ys.min()), maxY = try XCTUnwrap(ys.max())
        let midX = Double(minX + maxX) / 2, midY = Double(minY + maxY) / 2
        func lean(_ values: [Int], around mid: Double, half: Double) -> Double {
            values.isEmpty ? 0 : (Double(values.reduce(0, +)) / Double(values.count) - mid) / max(half, 1)
        }
        let rowInk = ink.filter { abs(Double($0.1) - midY) <= 1 }.map(\.0)
        let columnInk = ink.filter { abs(Double($0.0) - midX) <= 1 }.map(\.1)
        return (lean(rowInk, around: midX, half: Double(maxX - minX) / 2),
                lean(columnInk, around: midY, half: Double(maxY - minY) / 2))
    }

    private func bitmap<V: View>(_ view: V, _ direction: LayoutDirection) throws -> DirectionPixels {
        let renderer = ImageRenderer(content: view
            .font(.system(size: 40))
            .frame(width: 60, height: 60)
            .background(Color.white)
            .environment(\.layoutDirection, direction))
        renderer.scale = 1
        return try DirectionPixels(XCTUnwrap(renderer.cgImage))
    }

    /// Mean absolute difference per byte, 0...255.
    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        return Double(zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }) / Double(a.count)
    }

    private func pixels(_ name: String, _ direction: LayoutDirection) throws -> Data {
        let renderer = ImageRenderer(content: Image(systemName: name)
            .font(.system(size: 40))
            .frame(width: 60, height: 60)
            .background(Color.white)
            .environment(\.layoutDirection, direction))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage)
        return try XCTUnwrap(image.pngData())
    }
}
