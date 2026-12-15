import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Ruling R8: how SwiftUI's coordinate spaces read under a right-to-left layout direction. `DragGesture` reports
/// `location`, `startLocation` and `translation` in its `coordinateSpace` (`.local` by default), so the direction of
/// that space's x axis is the direction of `translation.width`. Touches can't be synthesized in a unit test; the
/// coordinate spaces can be measured directly.
///
/// A 10 pt child sits at the leading edge of a 200 pt row hosted in a real window. Its frame is read in the row's own
/// (named) space and in the window's (global) space. That `DragGesture`'s `.local` space behaves as these named and
/// global spaces do is an inference (all are `CoordinateSpace`s resolved by the same geometry), to confirm on device in
/// the Task 7 tour.
@MainActor
final class DragGestureDirectionTests: XCTestCase {
    private let width: CGFloat = 200
    private let child: CGFloat = 10

    func testLeftToRightNamedAndGlobalAgree() throws {
        let frames = try measure(.leftToRight)
        XCTAssertEqual(frames.named.minX, 0)
        XCTAssertEqual(frames.global.minX, 0)
    }

    /// The row's own (named) space is NOT mirrored: the leading child is drawn at the right edge and reads x 190 there
    /// too. SwiftUI geometry — `GeometryProxy` frames and the spaces `DragGesture` reports `location`/`translation`
    /// in — stays physical (+x = rightward) under right-to-left, while `.offset(x:)` IS mirrored
    /// (ReadingOffsetRenderTests). So a drag that drives an `.offset` must convert: `readingDelta(translation.width,
    /// in: direction)`; and an `.offset` placed from a `GeometryReader`/drag x must sit in a `keepsLeftToRight()`
    /// island.
    func testRightToLeftNamedSpaceIsPhysical() throws {
        let frames = try measure(.rightToLeft)
        XCTAssertEqual(frames.named.minX, width - child)
    }

    /// The window's space is physical as well: the same child reads x 190.
    func testRightToLeftGlobalSpaceIsPhysical() throws {
        let frames = try measure(.rightToLeft)
        XCTAssertEqual(frames.global.minX, width - child)
    }

    /// Inside a `keepsLeftToRight()` island, an RTL app's geometry and offsets agree again: leading is the left edge.
    func testLeftToRightIslandInRightToLeft() throws {
        let frames = try measure(.rightToLeft, island: true)
        XCTAssertEqual(frames.named.minX, 0)
    }

    /// `.position(x:)` mirrors like `.offset` does: x 5 under right-to-left centres the child 5 pt from the right edge.
    /// So a `.position` fed a drag's (physical) location needs a `keepsLeftToRight()` island or `readingX`.
    func testPositionIsMirroredInRightToLeft() throws {
        let probe = FrameProbe()
        let view = Color.red.frame(width: child, height: child)
            .background(GeometryReader { proxy in
                Color.clear.onAppear { probe.global = proxy.frame(in: .global) }
            })
            .position(x: child / 2, y: child / 2)
            .frame(width: width, height: child)
            .environment(\.layoutDirection, .rightToLeft)
        try host(view)
        XCTAssertEqual(try XCTUnwrap(probe.global).minX, width - child)
    }

    /// An offset child reports its moved frame physically: +20 under right-to-left reads 20 pt further left.
    func testOffsetFrameReadsPhysicallyInRightToLeft() throws {
        let probe = FrameProbe()
        let row = HStack(spacing: 0) {
            Color.red.frame(width: child, height: child)
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { probe.global = proxy.frame(in: .global) }
                })
                .offset(x: 20)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: child)
        .environment(\.layoutDirection, .rightToLeft)
        try host(row)
        XCTAssertEqual(try XCTUnwrap(probe.global).minX, width - child - 20)
    }

    private func measure(_ direction: LayoutDirection, island: Bool = false) throws -> (named: CGRect, global: CGRect) {
        let probe = FrameProbe()
        let row = HStack(spacing: 0) {
            Color.red
                .frame(width: child, height: child)
                .background(GeometryReader { proxy in
                    Color.clear.onAppear {
                        probe.named = proxy.frame(in: .named("row"))
                        probe.global = proxy.frame(in: .global)
                    }
                })
            Spacer(minLength: 0)
        }
        .frame(width: width, height: child)
        .coordinateSpace(.named("row"))
        .environment(\.layoutDirection, island ? .leftToRight : direction)
        .environment(\.layoutDirection, direction)

        try host(row)
        return (try XCTUnwrap(probe.named), try XCTUnwrap(probe.global))
    }

    private func host<V: View>(_ view: V) throws {
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: child))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
}

@MainActor
private final class FrameProbe {
    var named: CGRect?
    var global: CGRect?
}
