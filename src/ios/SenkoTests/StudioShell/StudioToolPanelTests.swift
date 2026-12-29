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

    /// The labels are never cut: where the two don't fit side by side at a large text size, both are icons alone, so the
    /// buttons get narrower as the text gets bigger.
    func testCancelAndApplyAreNeverCut() throws {
        let labelled = host(panel(kind: command).dynamicTypeSize(.large), width: 382)
        let icons = host(panel(kind: command).dynamicTypeSize(.accessibility5), width: 382)
        for (id, label) in [("studio.panel.cancel", AppLocalized("Cancel")), ("studio.panel.apply", AppLocalized("Apply"))] {
            let icon = try element(id, in: icons)
            XCTAssertEqual(icon.accessibilityLabel, label)
            XCTAssertGreaterThanOrEqual(icon.accessibilityFrame.width, SenkoControl.hitArea - 0.5, id)
            XCTAssertLessThan(icon.accessibilityFrame.width, try element(id, in: labelled).accessibilityFrame.width, id)
        }
    }

    /// A long title beside Cancel and Apply: Cancel gives up its word, then Apply, before the header takes a second row.
    func testALongTitleKeepsOneRow() throws {
        let plain = host(panel(kind: command), width: 382)
        let labelled = try ["cancel", "apply"].map { try element("studio.panel.\($0)", in: plain).accessibilityFrame.width }
        for (title, words) in [("Hue and saturation", [false, true]), ("Brightness and contrast", [false, false])] {
            let window = host(panel(title: title, kind: command), width: 382)
            let text = try self.title(title, in: window)
            for (index, id) in ["studio.panel.cancel", "studio.panel.apply"].enumerated() {
                let button = try element(id, in: window)
                XCTAssertEqual(button.accessibilityFrame.midY, text.midY, accuracy: 1, "\(title), \(id): one row")
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.minX, text.maxX, "\(title), \(id)")
                XCTAssertLessThanOrEqual(button.accessibilityFrame.maxX, 382 - SenkoSpace.s16 + 0.5, "\(title), \(id)")
                XCTAssertEqual(button.accessibilityFrame.width >= labelled[index] - 0.5, words[index], "\(title), \(id)")
                XCTAssertEqual(button.accessibilityLabel, index == 0 ? AppLocalized("Cancel") : AppLocalized("Apply"))
            }
        }
        let long = "A command with a name that is longer than the row"
        let stacked = host(panel(title: long, kind: command), width: 382)
        XCTAssertGreaterThanOrEqual(try title(long, in: stacked).minY,
                                    try element("studio.panel.apply", in: stacked).accessibilityFrame.maxY - 0.5, "only then two rows")
    }

    func testBodyScrollsInsideTheHeight() throws {
        let view = panel()
        XCTAssertEqual(UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 390, height: 1000)).height, 240,
                       accuracy: 0.5)
        // The layout frame: the accessibility container's also takes in the scroll view's foot margin.
        var laidOut = CGRect.zero
        let window = host(view.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { laidOut = $0 })
        XCTAssertEqual(laidOut.height, 240, accuracy: 0.5)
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
        let title = try title(in: window)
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

    func testAStackedHeaderStartsTheTitleAtTheReadingStart() throws {
        // Too wide beside Cancel and Apply, narrow enough to share the title's row under them.
        let window = host(panel(kind: command, accessory: 220), width: 382)
        let title = try title(in: window), accessory = try element("accessory", in: window).accessibilityFrame
        XCTAssertGreaterThanOrEqual(title.minY, try element("studio.panel.apply", in: window).accessibilityFrame.maxY - 0.5, "stacked")
        XCTAssertEqual(accessory.midY, title.midY, accuracy: 1, "one row")
        XCTAssertEqual(title.minX, SenkoSpace.s16, accuracy: 0.5)
    }

    /// A header that would leave less body than a control row keeps only its buttons; the title and the accessory lead
    /// the scrolling content, and come back when there is room. The content is not made again.
    func testAShortPanelScrollsTheTitleAndAccessoryWithTheContent() throws {
        let state = PanelState()
        state.height = 120
        let window = host(Changing(state: state, kind: command), width: 382)
        var scroll = try scrollView(in: window)
        var body = scroll.convert(scroll.bounds, to: window)
        for id in ["studio.panel.cancel", "studio.panel.apply"] {
            let button = try element(id, in: window).accessibilityFrame
            XCTAssertEqual(button.height, SenkoControl.hitArea, accuracy: 0.5, id)
            XCTAssertGreaterThanOrEqual(button.minY, 0, id)
            XCTAssertLessThanOrEqual(button.maxY, body.minY + 0.5, "\(id) is pinned")
        }
        XCTAssertGreaterThanOrEqual(body.height, SenkoControl.hitArea - 0.5)
        XCTAssertEqual(body.maxY, 120, accuracy: 0.5)
        var heading = try title(in: window), accessory = try element("accessory", in: window).accessibilityFrame
        XCTAssertGreaterThanOrEqual(heading.minY, body.minY - 0.5, "the title scrolls")
        XCTAssertEqual(heading.minX, SenkoSpace.s16, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(accessory.minY, heading.maxY - 0.5, "after the title")
        XCTAssertGreaterThan(scroll.contentSize.height, 600 + accessory.height + heading.height, "both are in the scroll view")

        scrollToEnd(scroll, in: window)
        let last = try element("last", in: window).accessibilityFrame
        XCTAssertGreaterThanOrEqual(last.minY, body.minY - 0.5)
        XCTAssertLessThanOrEqual(last.maxY, 120, "the last row is reached")

        state.height = 240
        hosting.settle(window)
        scroll = try scrollView(in: window)
        body = scroll.convert(scroll.bounds, to: window)
        heading = try title(in: window)
        accessory = try element("accessory", in: window).accessibilityFrame
        XCTAssertLessThanOrEqual(heading.maxY, body.minY + 0.5, "back in the header")
        XCTAssertLessThanOrEqual(accessory.maxY, body.minY + 0.5)
        state.height = 120
        hosting.settle(window)
        XCTAssertEqual(state.appearances, 1, "the content keeps its identity")
    }

    /// The height it asks for is the one at which nothing scrolls, whatever height it has.
    func testThePanelSaysWhatItNeeds() throws {
        for height in [120, 240] as [CGFloat] {
            var fit: CGFloat = 0
            _ = host(panel(height: height, onFit: { fit = $0 }))
            XCTAssertGreaterThan(fit, 600, "the content's 600 and the header")
            let fitted = host(panel(height: fit), height: 700)
            let scroll = try scrollView(in: fitted)
            XCTAssertEqual(scroll.bounds.height, 600 + SenkoSpace.s8, accuracy: 0.5, "\(height)")
        }
    }

    func testAnotherToolStartsAtTheTop() throws {
        let state = PanelState()
        let window = host(Changing(state: state, kind: .tool), width: 382)
        scrollToEnd(try scrollView(in: window), in: window)
        XCTAssertGreaterThan(try scrollView(in: window).contentOffset.y, 100)
        state.id = "other"
        hosting.settle(window)
        let scroll = try scrollView(in: window)
        XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 0.5)
    }

    /// A Form or a List has no height in a scroll view: content that scrolls itself gets all the room under the header, and
    /// the panel asks for as much as it can have.
    func testContentThatScrollsItselfHasTheRoomUnderTheHeader() throws {
        var fit: CGFloat = 0
        let window = host(listPanel(onFit: { fit = $0 }), width: 382)
        let list = try scrollView(in: window), frame = list.convert(list.bounds, to: window)
        XCTAssertTrue(list is UICollectionView, "no scroll view around the list")
        XCTAssertEqual(frame.minY, try element("studio.panel.close", in: window).accessibilityFrame.maxY + SenkoSpace.s8, accuracy: 0.5)
        XCTAssertEqual(frame.maxY, 240, accuracy: 0.5)
        XCTAssertLessThanOrEqual(try title(in: window).maxY, frame.minY + 0.5, "the title stays")
        // Twice: a lazy list knows its height once its last rows are there.
        for _ in 0..<2 { scrollToEnd(list, in: window) }
        XCTAssertLessThanOrEqual(try element("last", in: window).accessibilityFrame.maxY, 240.5, "the last row is reached")
        XCTAssertEqual(fit, .infinity)
    }

    /// The title can't scroll away with a list's rows: where it would leave them less than a control row it isn't drawn, and
    /// VoiceOver still has it as the panel's name.
    func testAShortPanelOverAListKeepsItsButtonsAndARow() throws {
        let long = "A command with a name that is longer than the row"
        let window = host(listPanel(title: long, kind: command, height: 120), width: 382)
        let list = try scrollView(in: window), frame = list.convert(list.bounds, to: window)
        XCTAssertGreaterThanOrEqual(frame.height, SenkoControl.hitArea - 0.5)
        XCTAssertEqual(frame.maxY, 120, accuracy: 0.5)
        for id in ["studio.panel.cancel", "studio.panel.apply"] {
            XCTAssertLessThanOrEqual(try element(id, in: window).accessibilityFrame.maxY, frame.minY + 0.5, id)
        }
        XCTAssertFalse(isTitled(long, in: window))
        XCTAssertEqual(try element("panel", in: window).accessibilityLabel, long)
        // A title beside the buttons takes no height of its own: hiding it would gain nothing.
        XCTAssertTrue(isTitled("Format", in: host(listPanel(height: 120), width: 382)))
        XCTAssertTrue(isTitled("Format", in: host(listPanel(kind: command, height: 96), width: 382)))
        let tall = host(listPanel(title: long, kind: command), width: 382)
        XCTAssertTrue(isTitled(long, in: tall))
        XCTAssertNil(try element("panel", in: tall).accessibilityLabel)
    }

    /// A page the tool opened: Back at the reading start, before its title, and Close still closes the tool.
    func testBackIsBeforeTheTitle() throws {
        XCTAssertNil(hosting.element("studio.panel.back", in: host(listPanel(), width: 382)))
        for kind in [.tool, command] {
            var back = 0, closed = 0
            let window = host(listPanel(kind: kind, back: { back += 1 }, close: { closed += 1 }), width: 382)
            let button = try element("studio.panel.back", in: window), title = try title(in: window)
            XCTAssertEqual(button.accessibilityLabel, AppLocalized("Back"))
            XCTAssertGreaterThanOrEqual(button.accessibilityFrame.minX, 0)
            XCTAssertGreaterThanOrEqual(min(button.accessibilityFrame.width, button.accessibilityFrame.height), SenkoControl.hitArea - 0.5)
            XCTAssertLessThanOrEqual(button.accessibilityFrame.maxX, title.minX + 0.5)
            XCTAssertEqual(button.accessibilityFrame.midY, title.midY, accuracy: 1, "one row")
            XCTAssertTrue(button.accessibilityActivate())
            XCTAssertEqual([back, closed], [1, 0])
            XCTAssertTrue(try element("panel", in: window).accessibilityPerformEscape())
            XCTAssertEqual([back, closed], [1, 1])
        }
    }

    /// Lower than its own buttons, the panel still draws nothing past its bottom edge.
    func testNothingIsDrawnBelowThePanel() throws {
        let window = host(panel(kind: command, height: 30), width: 382)
        XCTAssertGreaterThan(try element("studio.panel.apply", in: window).accessibilityFrame.maxY, 40, "taller than the panel")
        let below = try pixels(in: window, CGRect(x: 0, y: 31, width: 382, height: 40))
        XCTAssertEqual(Set(below).count, 1)
    }

    // MARK: Helpers

    private var command: StudioPanel.Kind { .command(canApply: true, apply: {}) }

    /// A panel over 600 points of content, its accessory `accessory` wide.
    private func panel(title: String = "Format", kind: StudioPanel.Kind = .tool, close: @escaping () -> Void = {}, accessory: CGFloat? = nil,
                       height: CGFloat = 240, onFit: @escaping (CGFloat) -> Void = { _ in }) -> some View {
        StudioToolPanel(panel: StudioPanel(id: "panel", title: LocalizedStringKey(title), kind: kind, room: .replacesWorkspace, close: close),
                        height: height, onFit: onFit) {
            if let accessory {
                Color.clear.frame(width: accessory, height: 32)
                    .accessibilityElement().accessibilityIdentifier("accessory")
            }
        } content: {
            Color.clear.frame(height: 600)
        }
    }

    /// A panel over a list taller than it.
    private func listPanel(title: String = "Format", kind: StudioPanel.Kind = .tool, height: CGFloat = 240, back: (() -> Void)? = nil,
                           close: @escaping () -> Void = {}, onFit: @escaping (CGFloat) -> Void = { _ in }) -> some View {
        StudioToolPanel(panel: StudioPanel(id: "panel", title: LocalizedStringKey(title), kind: kind, room: .replacesWorkspace,
                                           contentScrolls: true, back: back, close: close), height: height, onFit: onFit) {
            EmptyView()
        } content: {
            List(0..<20) { row in
                Color.clear.frame(height: 32).accessibilityElement().accessibilityIdentifier(row == 19 ? "last" : "row \(row)")
            }
        }
    }

    /// `view` at the top of a window, edge to edge.
    private func host<V: View>(_ view: V, width: CGFloat = 390, height: CGFloat = 500) -> UIWindow {
        hosting.host(VStack(spacing: 0) { view; Spacer(minLength: 0) }, width: width, height: height, safeArea: false)
    }

    private func title(_ title: String = "Format", in window: UIWindow) throws -> CGRect {
        try XCTUnwrap(hosting.elements(in: window).first {
            $0.isAccessibilityElement && $0.accessibilityLabel == String(localized: String.LocalizationValue(title))
        }).accessibilityFrame
    }

    private func isTitled(_ title: String, in window: UIWindow) -> Bool {
        hosting.elements(in: window).contains { $0.isAccessibilityElement && $0.accessibilityLabel == title }
    }

    private func scrollToEnd(_ scroll: UIScrollView, in window: UIWindow) {
        scroll.contentOffset.y = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        hosting.settle(window)
    }

    /// The window's pixels inside `rect` (in points).
    private func pixels(in window: UIWindow, _ rect: CGRect) throws -> [UInt32] {
        let scale = window.traitCollection.displayScale
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let part = try XCTUnwrap(image.cgImage?.cropping(to: rect.applying(CGAffineTransform(scaleX: scale, y: scale)).integral))
        var data = [UInt32](repeating: 0, count: part.width * part.height)
        data.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8,
                      bytesPerRow: part.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        }
        return data
    }

    @Observable final class PanelState {
        var id = "panel"
        var height: CGFloat = 240
        var appearances = 0
    }

    /// A panel whose id and height change, over content ending in a row of its own.
    private struct Changing: View {
        let state: PanelState
        let kind: StudioPanel.Kind

        var body: some View {
            StudioToolPanel(panel: StudioPanel(id: state.id, title: "Format", kind: kind, room: .replacesWorkspace, close: {}),
                            height: state.height) {
                Color.clear.frame(width: 340, height: 32)
                    .accessibilityElement().accessibilityIdentifier("accessory")
            } content: {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 568)
                    Color.clear.frame(height: 32).accessibilityElement().accessibilityIdentifier("last")
                }
                .onAppear { state.appearances += 1 }
            }
        }
    }

    private func element(_ id: String, in window: UIWindow) throws -> NSObject {
        try XCTUnwrap(hosting.element(id, in: window), id)
    }

    private func scrollView(in window: UIWindow) throws -> UIScrollView {
        try XCTUnwrap(hosting.elements(in: window).lazy.compactMap { $0 as? UIScrollView }.first)
    }
}
