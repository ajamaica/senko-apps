import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Renders real pixels to prove the binding contract: `readingOffset(x:)` with a positive x moves content toward the
/// end of a line — +x points on screen in left-to-right, −x points in right-to-left.
///
/// Both squares sit centered on a wide canvas and are measured by their centers, so a regression of any sign or size
/// reads as a shift (e.g. "+10 is not -10") instead of a square falling off the canvas.
@MainActor
final class ReadingOffsetRenderTests: XCTestCase {
    private let width: CGFloat = 200
    private let square: CGFloat = 10

    func testLeftToRightMovesTowardTheRight() throws {
        XCTAssertEqual(try renderedShift(direction: .leftToRight) { $0.readingOffset(x: 10) }, 10)
    }

    func testRightToLeftMovesTowardTheLeft() throws {
        XCTAssertEqual(try renderedShift(direction: .rightToLeft) { $0.readingOffset(x: 10) }, -10)
    }

    /// Same contract with the view hosted in a real window (UIHostingController), not only ImageRenderer. A window
    /// snapshot antialiases square edges, so allow a point either way; the sign is what the contract is about.
    func testHostedInWindowMatchesContract() throws {
        XCTAssertEqual(try renderedShift(direction: .leftToRight, hosted: true) { $0.readingOffset(x: 10) }, 10, accuracy: 1)
        XCTAssertEqual(try renderedShift(direction: .rightToLeft, hosted: true) { $0.readingOffset(x: 10) }, -10, accuracy: 1)
    }

    func testZeroOffsetStaysPut() throws {
        XCTAssertEqual(try renderedShift(direction: .rightToLeft) { $0.readingOffset(x: 0) }, 0)
    }

    /// Evidence for the implementation: SwiftUI's own `.offset(x:)` is mirrored in right-to-left, so
    /// `readingOffset` must not negate it again.
    func testSwiftUIOffsetIsMirroredInRightToLeft() throws {
        XCTAssertEqual(try renderedShift(direction: .rightToLeft) { $0.offset(x: 10) }, -10)
    }

    /// A composite flipped by `mirroredInRightToLeft()` whose parts are placed with `.offset` (ToolSheetChrome's
    /// take-over glyph) must come out mirrored once: the flip must not stack on the offset's own mirroring.
    func testOffsetInsideMirroredInRightToLeftIsMirroredOnce() throws {
        let shift = try renderedShift(direction: .rightToLeft) { square in
            ZStack { square.offset(x: 10) }.frame(width: width).mirroredInRightToLeft()
        }
        XCTAssertEqual(shift, -10)
    }

    /// A `Path` is drawn mirrored under right-to-left, as offsets and `.position` are (while geometry readings and drag
    /// locations stay physical; DragGestureDirectionTests): a left-half fill lands on the right. So a one-sided custom
    /// shape placed by alignment and offset (the voice bubble's tail) already mirrors whole, and must not be flipped again.
    func testPathsMirrorInRightToLeft() throws {
        let shape = Path { path in path.addRect(CGRect(x: 0, y: 0, width: 50, height: Double(square))) }
            .fill(Color.red)
            .frame(width: width, height: square)
        XCTAssertEqual(try centerX(in: render(shape, direction: .rightToLeft), row: 5, isTarget: Self.isRed), 175)
    }

    /// Guards the harness: if right-to-left were not applied, the shift tests above would prove nothing.
    func testHarnessAppliesRightToLeft() throws {
        let row = HStack(spacing: 0) {
            Color.red.frame(width: square, height: square)
            Spacer(minLength: 0)
        }
        let half = Double(square) / 2
        XCTAssertEqual(try centerX(in: render(row, direction: .leftToRight), row: 5, isTarget: Self.isRed), half)
        XCTAssertEqual(try centerX(in: render(row, direction: .rightToLeft), row: 5, isTarget: Self.isRed),
                       Double(width) - half)
    }

    /// Horizontal distance, in points, between the centers of a modified red square and an untouched blue sibling.
    private func renderedShift<M: View>(direction: LayoutDirection, hosted: Bool = false,
                                        _ modify: (AnyView) -> M) throws -> Double {
        let view = VStack(spacing: 0) {
            modify(AnyView(Color.red.frame(width: square, height: square)))
                .frame(width: width, height: square)
            Color.blue.frame(width: square, height: square)
                .frame(width: width, height: square)
        }
        let image = try hosted ? renderInWindow(view, direction: direction) : render(view, direction: direction)
        let red = try centerX(in: image, row: Int(square) / 2, isTarget: Self.isRed)
        let blue = try centerX(in: image, row: Int(square) + Int(square) / 2, isTarget: Self.isBlue)
        return red - blue
    }

    private func render<V: View>(_ view: V, direction: LayoutDirection) throws -> CGImage {
        let renderer = ImageRenderer(content: view
            .frame(width: width)
            .background(Color.white)
            .environment(\.layoutDirection, direction))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage)
    }

    private func renderInWindow<V: View>(_ view: V, direction: LayoutDirection) throws -> CGImage {
        let size = CGSize(width: width, height: square * 2)
        let host = UIHostingController(rootView: view
            .frame(width: size.width, height: size.height)
            .background(Color.white)
            .environment(\.layoutDirection, direction))
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        return try XCTUnwrap(image.cgImage)
    }

    /// Center of the run of target pixels on `row`, in points from the left edge of the image.
    private func centerX(in image: CGImage, row: Int, isTarget: (UInt8, UInt8, UInt8) -> Bool) throws -> Double {
        let pixels = try DirectionPixels(image)
        let hits = (0..<pixels.width).filter { pixels.rgb(x: $0, y: row).map { isTarget($0.0, $0.1, $0.2) } ?? false }
        let first = try XCTUnwrap(hits.first, "no target pixel on row \(row)")
        let last = try XCTUnwrap(hits.last)
        return Double(first + last + 1) / 2
    }

    nonisolated private static func isRed(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { r > 200 && g < 80 && b < 80 }
    nonisolated private static func isBlue(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool { b > 200 && r < 80 && g < 140 }
}

/// RGBA bytes of a rendered image. A bitmap context's memory starts at the image's top row, so `y` counts from the top.
struct DirectionPixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        bytes = data
    }

    func rgb(x: Int, y: Int) -> (UInt8, UInt8, UInt8)? {
        guard (0..<width).contains(x), (0..<height).contains(y) else { return nil }
        let i = (y * width + x) * 4
        return (bytes[i], bytes[i + 1], bytes[i + 2])
    }

    /// The same pixels, left and right swapped.
    func mirrored() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: bytes.count)
        for y in 0..<height {
            for x in 0..<width {
                let from = (y * width + (width - 1 - x)) * 4, to = (y * width + x) * 4
                out[to..<to + 4] = bytes[from..<from + 4]
            }
        }
        return out
    }

    var raw: [UInt8] { bytes }
}
