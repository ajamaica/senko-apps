import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Review round 1 of the iOS RTL tour (Task 7a): the bubble's long-press preview, the video timecode island and the
/// History drawer's rail inset.
@MainActor
final class TourFixRoundTests: XCTestCase {
    private static let arabic = "مرحبا"

    private func pixels<V: View>(_ view: V, _ direction: LayoutDirection) throws -> DirectionPixels {
        let renderer = ImageRenderer(content: view.background(Color.white).environment(\.layoutDirection, direction))
        renderer.scale = 1
        return try DirectionPixels(XCTUnwrap(renderer.cgImage))
    }

    private func darkColumns(_ p: DirectionPixels, rows: Range<Int>) -> ClosedRange<Int>? {
        var xs: [Int] = []
        for y in rows { for x in 0..<p.width where (p.rgb(x: x, y: y)?.0 ?? 255) < 140 { xs.append(x) } }
        guard let lo = xs.min(), let hi = xs.max() else { return nil }
        return lo...hi
    }

    /// The long-press preview shows the bubble's paragraphs as the bubble does, and is as tall as `cardSize` says.
    func testPreviewCardEnglishParagraphAfterArabicStartsOnTheLeft() throws {
        let long = "\(Self.arabic) \(Self.arabic) \(Self.arabic) \(Self.arabic)"
        for separator in ["\n", "\n\n"] {
            let text = long + separator + "Hi there."
            let card = MessageContextMenuPreview.cardSize(text: text, fontSize: 20, windowHeight: 2000)
            let width = card.width - 32
            let view = MessageContextMenuPreview.content(text, fontSize: 20).frame(width: width).fixedSize(horizontal: false, vertical: true)
            let image = try pixels(view, .rightToLeft)
            let third = image.height / 3
            let top = try XCTUnwrap(darkColumns(image, rows: 0..<third))
            let bottom = try XCTUnwrap(darkColumns(image, rows: image.height - third..<image.height))
            XCTAssertLessThan(bottom.lowerBound, top.lowerBound + 5, "English should start on the left, \(separator.debugDescription)")
            XCTAssertLessThan(bottom.upperBound, top.upperBound - 40, "English should not sit on the right")
            XCTAssertEqual(Double(image.height), Double(card.height - 32), accuracy: 4, "cardSize and the content agree")
        }
    }

    /// The timecode readout is an island: identical in both directions ("playhead / total", left to right).
    func testVideoTimecodeReadsTheSameInBothDirections() throws {
        let view = VideoTimeline.timecodeText("00:00:12", total: "00:06:00", stacked: false).frame(width: 200)
        let ltr = try pixels(view, .leftToRight), rtl = try pixels(view, .rightToLeft)
        XCTAssertEqual(ltr.width, rtl.width)
        var differing = 0
        for y in 0..<ltr.height { for x in 0..<ltr.width where ltr.rgb(x: x, y: y)! != rtl.rgb(x: x, y: y)! { differing += 1 } }
        XCTAssertEqual(differing, 0, "the readout mirrored")
        // Not symmetric enough to pass by accident: the readout starts with the playhead on the left.
        XCTAssertNotEqual(ltr.raw, ltr.mirrored())
    }

    // MARK: History drawer

    /// Columns (points) of the drawer handle's grabber: the darker pixels in its band, clear of the rounded corners.
    private func grabberColumns(_ image: UIImage) throws -> ClosedRange<Int>? {
        let p = try DirectionPixels(XCTUnwrap(image.cgImage))
        let scale = max(1, Int(image.scale.rounded()))
        var xs: [Int] = []
        for y in (6 * scale)..<(18 * scale) {  // open on a screen-shaped phone the drawer starts at the top: grabber at 10–14
            for x in (30 * scale)..<(370 * scale) {
                guard let (r, g, b) = p.rgb(x: x, y: y) else { continue }
                if Int(r) < 215, abs(Int(r) - Int(g)) < 30, abs(Int(g) - Int(b)) < 30 { xs.append(x / scale) }
            }
        }
        guard let lo = xs.min(), let hi = xs.max() else { return nil }
        return lo...hi
    }

    /// A window whose right edge is iPhone Duo's side rail.
    private final class RailWindow: UIWindow {
        override var safeAreaInsets: UIEdgeInsets { UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 80) }
    }

    /// The drawer's content and handle stay off the rail (physical right) in both directions; before the fix, RTL
    /// reserved the rail on the left as well.
    func testHistoryDrawerKeepsTheRailOnTheRight() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            var content: CGRect = .zero
            let drawer = SenkoHistoryDrawer(isExpanded: .constant(true), fullBleed: true, onCollapsed: {}) {
                GeometryReader { proxy in
                    Color.red.onAppear { content = proxy.frame(in: .global) }
                }
            }
            let host = UIHostingController(rootView: drawer.environment(\.layoutDirection, direction))
            let window = RailWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer { window.isHidden = true; window.resignKey() }
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            XCTAssertEqual(Double(content.minX), 0, accuracy: 1, "\(direction): content starts at the left edge")
            XCTAssertEqual(Double(content.maxX), 320, accuracy: 1, "\(direction): content stops at the rail")
            // The handle's grabber is centred over the same 0...320 (before the fix, RTL centred it over 80...320).
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let grabber = try XCTUnwrap(grabberColumns(image), "\(direction): no grabber")
            XCTAssertEqual(Double(grabber.lowerBound + grabber.upperBound) / 2, 160, accuracy: 3,
                           "\(direction): handle centred off the rail, got \(grabber)")
        }
    }
}
