import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Studio shell's Style components (docs/design/senko-style.md, "Studio chrome (iOS)"): the tool strip in its three
/// axes and the stage bar in its two forms.
@MainActor
final class SenkoToolStripTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    // MARK: The strip

    func testSlot() {
        XCTAssertEqual(SenkoToolStrip.slot(available: 380, natural: 64, count: 5), 64)
        XCTAssertEqual(SenkoToolStrip.slot(available: 380, natural: 64, count: 11), 76, "five whole tiles")
        XCTAssertEqual(SenkoToolStrip.slot(available: 0, natural: 64, count: 3), 64)
    }

    func testStripHeightAndSelection() throws {
        let window = host(SenkoToolStrip(items: [item("a"), item("b", selected: true), item("c", enabled: false, hint: "Undo")],
                                         label: "Tools", id: "strip"), width: 380)
        let strip = try element("strip", in: window)
        XCTAssertEqual(strip.accessibilityFrame.height, 64, accuracy: 0.5)
        XCTAssertEqual(try element("a", in: window).accessibilityFrame.minX, SenkoSpace.s8, accuracy: 0.5)
        XCTAssertEqual(try element("c", in: window).accessibilityFrame.maxX, 380 - SenkoSpace.s8, accuracy: 0.5, "they share the width")
        XCTAssertEqual(strip.accessibilityLabel, AppLocalized("Tools"))
        for id in ["a", "b", "c"] {
            let tile = try element(id, in: window)
            XCTAssertTrue(tile.accessibilityTraits.contains(.button), id)
            XCTAssertEqual(tile.accessibilityLabel, AppLocalized("Format"), id)
            XCTAssertEqual(tile.accessibilityTraits.contains(.selected), id == "b", id)
            XCTAssertEqual(tile.accessibilityTraits.contains(.notEnabled), id == "c", id)
        }
        XCTAssertEqual(try element("c", in: window).accessibilityHint, AppLocalized("Undo"))
    }

    func testColumnAndRail() throws {
        let long: LocalizedStringKey = "Large adjustments"
        func strip(_ axis: SenkoToolStrip.Axis) -> some View {
            HStack(spacing: 0) {
                SenkoToolStrip(items: [item("a"), item("long", title: long)], axis: axis, label: "Tools", id: "strip")
                Color.clear
            }
        }
        let column = host(strip(.column), width: 380)
        XCTAssertEqual(try element("strip", in: column).accessibilityFrame.width, 60, accuracy: 0.5)
        let tile = try element("a", in: column).accessibilityFrame
        XCTAssertEqual(tile.width, 52, accuracy: 0.5)
        XCTAssertEqual(tile.height, 52, accuracy: 0.5)
        XCTAssertEqual(tile.midX, 30, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(try element("long", in: column).accessibilityFrame.minY, tile.maxY, "one under the other")

        let rail = host(strip(.rail), width: 380)
        XCTAssertEqual(try element("strip", in: rail).accessibilityFrame.width, 80, accuracy: 0.5)
        // One line leaves room in the 52-point tile; only a second one makes it taller.
        XCTAssertGreaterThan(try element("long", in: rail).accessibilityFrame.height,
                             try element("a", in: rail).accessibilityFrame.height + 2, "two lines")

        let across = host(strip(.strip), width: 380)
        XCTAssertEqual(try element("long", in: across).accessibilityFrame.height,
                       try element("a", in: across).accessibilityFrame.height, accuracy: 0.5, "one line")
    }

    func testStopsGrowingAtXXXLarge() throws {
        func sizes(_ typeSize: DynamicTypeSize) throws -> (strip: CGFloat, tile: CGSize) {
            let window = host(SenkoToolStrip(items: Self.many.map { item($0) }, label: "Tools", id: "strip"), width: 380, typeSize: typeSize)
            return (try element("strip", in: window).accessibilityFrame.height, try element("0", in: window).accessibilityFrame.size)
        }
        let standard = try sizes(.large), largest = try sizes(.xxxLarge), accessibility = try sizes(.accessibility5)
        XCTAssertEqual(accessibility.strip, largest.strip, accuracy: 0.5)
        XCTAssertEqual(accessibility.tile.width, largest.tile.width, accuracy: 0.5)
        XCTAssertGreaterThan(largest.tile.width, standard.tile.width, "until then the tiles grow with the text")
    }

    func testMirrors() throws {
        for ids in [["a", "b", "c", "d"], Self.many] {
            let strip = SenkoToolStrip(items: ids.map { item($0) }, label: "Tools", id: "strip")
            let window = host(strip.environment(\.layoutDirection, .rightToLeft), width: 380)
            let first = try element(ids[0], in: window).accessibilityFrame, second = try element(ids[1], in: window).accessibilityFrame
            XCTAssertEqual(first.maxX, 380 - SenkoSpace.s8, accuracy: 1, "\(ids.count) items")
            XCTAssertLessThanOrEqual(second.maxX, first.minX + 0.5, "\(ids.count) items")
        }
    }

    /// The selected item is in view when the strip first shows and after the selection changes, also while the strip still
    /// scrolls to the one before.
    func testScrollsTheSelectedItemIntoView() async throws {
        let selection = Selection()
        selection.id = "10"
        let window = host(Selecting(ids: Self.many, selection: selection), width: 380)
        for id in ["10", "0", "7"] {
            selection.id = id
            let deadline = Date().addingTimeInterval(5)
            func isInView() throws -> Bool {
                let frame = try element(id, in: window).accessibilityFrame
                return frame.minX >= -0.5 && frame.maxX <= 380.5
            }
            while try !isInView(), Date() < deadline { hosting.settle(window, turns: 1) }
            let frame = try element(id, in: window).accessibilityFrame
            XCTAssertTrue(try isInView(), "\(id): \(frame)")
        }
    }

    /// The action is after every item, with its rows as VoiceOver's actions.
    func testTheActionIsLast() throws {
        var ran = 0
        let action = ShellAction(id: "run", title: "Format", symbol: "play", action: {},
                                 menu: [ShellMenuRow(id: "rename", title: "Rename", symbol: "pencil") { ran += 1 }])
        let window = host(SenkoToolStrip(items: [item("a"), item("b")], action: action, label: "Tools", id: "strip"), width: 380)
        let run = try element("run", in: window)
        XCTAssertGreaterThanOrEqual(run.accessibilityFrame.minX, try element("b", in: window).accessibilityFrame.maxX - 0.5)
        let rename = try XCTUnwrap(run.accessibilityCustomActions?.first { $0.name == AppLocalized("Rename") })
        XCTAssertEqual(rename.actionHandler?(rename), true)
        XCTAssertEqual(ran, 1)
    }

    // MARK: The stage bar

    func testStageBarHeights() throws {
        func check<Content: View>(_ bar: SenkoStageBar<Content>, height: CGFloat, line: VerticalEdge, _ name: String) throws {
            let window = host(bar.accessibilityElement(children: .contain).accessibilityIdentifier("bar"), width: 380)
            let frame = try element("bar", in: window).accessibilityFrame
            XCTAssertEqual(frame.height, height, accuracy: 0.5, name)
            XCTAssertEqual(frame.width, 380, accuracy: 0.5, name)
            // Down the bar, clear of its content and of the window's round corners: `surface`, but for one point of `line`.
            let scale = window.traitCollection.displayScale
            let rows = pixels(in: window, x: 300, height: height)
            XCTAssertEqual(rows.count, Int(height * scale), name)
            let surface = rows[rows.count / 2], point = Int(scale)
            XCTAssertEqual(rows.indices.filter { rows[$0] != surface },
                           Array(line == .top ? 0..<point : rows.count - point..<rows.count), name)
            let content = try element("content", in: window).accessibilityFrame
            XCTAssertEqual(content.midY, frame.midY, accuracy: 1, name)
        }
        let text = Text(verbatim: "00:12").senkoType(.caption).padding(.leading, SenkoSpace.s16).accessibilityIdentifier("content")
        try check(SenkoStageBar { text }, height: 48, line: .top, "bar")
        try check(SenkoStageBar(line: .bottom) { text }, height: 48, line: .bottom, "bar, line under it")
        try check(SenkoStageBar(.status) { text }, height: 30, line: .top, "status")
        try check(SenkoStageBar(.status, line: .bottom) { text }, height: 30, line: .bottom, "status, line under it")
    }

    // MARK: Helpers

    private static let many = (0..<11).map(String.init)

    private func item(_ id: String, title: LocalizedStringKey = "Format", selected: Bool = false, enabled: Bool = true,
                      hint: LocalizedStringKey? = nil) -> SenkoToolStrip.Item {
        .init(id: id, title: title, symbol: "textformat", selected: selected, enabled: enabled, hint: hint) {}
    }

    @Observable final class Selection { var id = "" }

    private struct Selecting: View {
        let ids: [String]
        let selection: Selection

        var body: some View {
            SenkoToolStrip(items: ids.map { id in
                .init(id: id, title: "Format", symbol: "textformat", selected: id == selection.id) {}
            }, label: "Tools", id: "strip")
        }
    }

    /// `view` at the top of a window, edge to edge.
    private func host<V: View>(_ view: V, width: CGFloat, typeSize: DynamicTypeSize = .large) -> UIWindow {
        hosting.host(VStack(spacing: 0) { view; Spacer(minLength: 0) }, width: width, height: 400, typeSize: typeSize, safeArea: false)
    }

    private func element(_ id: String, in window: UIWindow) throws -> NSObject {
        try XCTUnwrap(hosting.element(id, in: window), id)
    }

    /// The colours down one column of the window's pixels, from its top.
    private func pixels(in window: UIWindow, x: CGFloat, height: CGFloat) -> [UInt32] {
        let scale = window.traitCollection.displayScale
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return (0..<Int(height * scale)).compactMap { y in
            var pixel: UInt32 = 0
            guard let point = image.cgImage?.cropping(to: CGRect(x: x * scale, y: CGFloat(y), width: 1, height: 1)) else { return nil }
            withUnsafeMutableBytes(of: &pixel) { bytes in
                CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(point, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return pixel
        }
    }
}
