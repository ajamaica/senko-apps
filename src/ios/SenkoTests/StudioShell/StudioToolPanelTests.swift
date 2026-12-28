import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Studio shell's tool panel (docs/design/senko-style.md, "Studio app shell"): its header for a tool and for a
/// command's settings, the accessory's place in it, and the body that scrolls inside the height the shell gives.
@MainActor
final class StudioToolPanelTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    func testToolHeaderHasCloseOnly() throws {
        var closed = 0
        let window = host(panel(close: { closed += 1 }))
        XCTAssertNil(hosting.element("studio.panel.apply", in: window))
        XCTAssertNil(hosting.element("studio.panel.cancel", in: window))
        let close = try element("studio.panel.close", in: window)
        XCTAssertEqual(close.accessibilityLabel, AppLocalized("Close"))
        XCTAssertTrue(close.accessibilityActivate())
        XCTAssertEqual(closed, 1)
        // VoiceOver's two-finger scrub closes too.
        XCTAssertTrue(try element("panel", in: window).accessibilityPerformEscape())
        XCTAssertEqual(closed, 2)
    }

    func testCommandHeaderHasCancelAndApply() throws {
        var closed = 0, applied = 0
        for canApply in [false, true] {
            let window = host(panel(kind: .command(canApply: canApply, apply: { applied += 1 }), close: { closed += 1 }))
            XCTAssertNil(hosting.element("studio.panel.close", in: window))
            let cancel = try element("studio.panel.cancel", in: window), apply = try element("studio.panel.apply", in: window)
            XCTAssertEqual(cancel.accessibilityLabel, AppLocalized("Cancel"))
            XCTAssertEqual(apply.accessibilityLabel, AppLocalized("Apply"))
            XCTAssertFalse(cancel.accessibilityTraits.contains(.notEnabled))
            XCTAssertEqual(apply.accessibilityTraits.contains(.notEnabled), !canApply)
            XCTAssertLessThanOrEqual(cancel.accessibilityFrame.maxX, apply.accessibilityFrame.minX, "Apply is last")
            (closed, applied) = (0, 0)
            _ = apply.accessibilityActivate()
            XCTAssertEqual(applied, canApply ? 1 : 0)
            XCTAssertEqual(closed, 0)
            XCTAssertTrue(cancel.accessibilityActivate())
            XCTAssertEqual(closed, 1)
            XCTAssertEqual(applied, canApply ? 1 : 0)
        }
    }

    func testBodyScrollsInsideTheHeight() throws {
        let view = panel()
        XCTAssertEqual(UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 390, height: 1000)).height, 240,
                       accuracy: 0.5)
        var drawn = CGRect.zero
        let window = host(view.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drawn = $0 })
        XCTAssertEqual(drawn.height, 240, accuracy: 0.5)
        let scroll = try scrollView(in: window)
        XCTAssertEqual(scroll.contentSize.height, 600, accuracy: 0.5, "the content is in the scroll view")
        let frame = scroll.convert(scroll.bounds, to: window)
        XCTAssertGreaterThan(frame.minY, 0, "under the header")
        XCTAssertEqual(frame.maxY, 240, accuracy: 0.5)
        XCTAssertEqual(scroll.adjustedContentInset.bottom, SenkoSpace.s8, accuracy: 0.5, "a margin at the foot")
    }

    func testAccessorySitsInTheHeader() throws {
        let window = host(panel(accessory: 80))
        let accessory = try element("accessory", in: window).accessibilityFrame
        let close = try element("studio.panel.close", in: window).accessibilityFrame
        let title = try XCTUnwrap(hosting.elements(in: window).first {
            $0.isAccessibilityElement && $0.accessibilityLabel == AppLocalized("Format")
        }).accessibilityFrame
        var scroll = try scrollView(in: window)
        XCTAssertLessThanOrEqual(accessory.maxY, scroll.convert(scroll.bounds, to: window).minY + 0.5, "not in the body")
        XCTAssertEqual(accessory.midY, close.midY, accuracy: 1, "one row")
        XCTAssertGreaterThanOrEqual(accessory.minX, title.maxX - 0.5, "after the title")
        XCTAssertLessThanOrEqual(accessory.maxX, close.minX + 0.5, "before the buttons")

        // Too wide for one row: the header stacks, and nothing is cut or moved into the body.
        let stacked = host(panel(accessory: 340))
        let wide = try element("accessory", in: stacked).accessibilityFrame
        scroll = try scrollView(in: stacked)
        XCTAssertEqual(wide.width, 340, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(wide.minY, try element("studio.panel.close", in: stacked).accessibilityFrame.maxY - 0.5)
        XCTAssertLessThanOrEqual(wide.maxY, scroll.convert(scroll.bounds, to: stacked).minY + 0.5)
    }

    // MARK: Helpers

    /// A 240-point panel over 600 points of content, its accessory `accessory` wide.
    private func panel(kind: StudioPanel.Kind = .tool, close: @escaping () -> Void = {}, accessory: CGFloat? = nil) -> some View {
        StudioToolPanel(panel: StudioPanel(id: "panel", title: "Format", kind: kind, room: .replacesWorkspace, close: close),
                        height: 240) {
            if let accessory {
                Color.clear.frame(width: accessory, height: 32)
                    .accessibilityElement().accessibilityIdentifier("accessory")
            }
        } content: {
            Color.clear.frame(height: 600)
        }
    }

    /// `view` at the top of a window, edge to edge.
    private func host<V: View>(_ view: V) -> UIWindow {
        hosting.host(VStack(spacing: 0) { view; Spacer(minLength: 0) }, width: 390, height: 500, safeArea: false)
    }

    private func element(_ id: String, in window: UIWindow) throws -> NSObject {
        try XCTUnwrap(hosting.element(id, in: window), id)
    }

    private func scrollView(in window: UIWindow) throws -> UIScrollView {
        try XCTUnwrap(hosting.elements(in: window).lazy.compactMap { $0 as? UIScrollView }.first)
    }
}
