import SwiftUI
import XCTest
@testable import Senko

/// The layer row's disclosure target widens toward the thumbnail, on its trailing side, in both directions.
@MainActor
final class ImagesHitAreaDirectionTests: XCTestCase {
    private let width: CGFloat = 100

    /// `widenedHitArea` is padding around a `Rectangle` content shape; filling the same area shows where it lands.
    func testWidenedAreaGrowsTowardTheTrailingSide() throws {
        func area(_ direction: LayoutDirection) throws -> ClosedRange<Int>? {
            try redExtent(HStack(spacing: 0) {
                Color.clear.frame(width: 10, height: 10).widened(leading: 0, trailing: 24) { $0.background(Color.red) }
                Spacer(minLength: 0)
            }, direction: direction)
        }
        XCTAssertEqual(try area(.leftToRight), 0...33)
        XCTAssertEqual(try area(.rightToLeft), 66...99)
    }

    /// Layout is unchanged: the widened view still takes only its own width.
    func testWidenedAreaKeepsLayout() throws {
        let extent = try redExtent(HStack(spacing: 0) {
            Color.clear.frame(width: 10, height: 10).widened(leading: 0, trailing: 24) { $0 }
            Color.red.frame(width: 10, height: 10)
            Spacer(minLength: 0)
        }, direction: .leftToRight)
        XCTAssertEqual(extent, 10...19)
    }

    /// Evidence: a `Shape` drawing past its rect's maxX (the old ImagesWideHitShape) is *drawn* mirrored whole in
    /// right-to-left, as Paths are (ReadingOffsetRenderTests). Whether SwiftUI mirrors it as a hit-test shape can't be
    /// observed from a unit test (no public hit-testing API), so the row uses padding, which is layout and therefore
    /// semantic for drawing and hit testing alike.
    func testShapePastItsRectIsDrawnMirrored() throws {
        let extent = try redExtent(HStack(spacing: 0) {
            Color.clear.frame(width: 10, height: 10).background(WidePastMaxX(trailing: 24).fill(Color.red))
            Spacer(minLength: 0)
        }, direction: .rightToLeft)
        XCTAssertEqual(extent, 66...99)
    }

    private struct WidePastMaxX: Shape {
        let trailing: CGFloat
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width + trailing, height: rect.height))
        }
    }

    private func redExtent<V: View>(_ view: V, direction: LayoutDirection) throws -> ClosedRange<Int>? {
        let renderer = ImageRenderer(content: view.frame(width: width, height: 10).background(Color.white)
            .environment(\.layoutDirection, direction))
        renderer.scale = 1
        let pixels = try DirectionPixels(try XCTUnwrap(renderer.cgImage))
        let xs = (0..<pixels.width).filter { x in
            pixels.rgb(x: x, y: 5).map { $0.0 > 200 && $0.1 < 80 && $0.2 < 80 } ?? false
        }
        guard let first = xs.first, let last = xs.last else { return nil }
        return first...last
    }
}
