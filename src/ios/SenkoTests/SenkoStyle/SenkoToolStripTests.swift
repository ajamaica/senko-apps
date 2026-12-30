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
        XCTAssertEqual(strip.accessibilityFrame.minX, 0, accuracy: 0.5)
        XCTAssertEqual(strip.accessibilityFrame.width, 380, accuracy: 0.5, "its own width, without the margins its tiles scroll in")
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

    /// Videos' six tools on the folded Duo and on common phones: all in view, none to scroll to.
    func testSixItemsFitAPhone() throws {
        let ids = ["a", "b", "c", "d", "e", "f"]
        for width: CGFloat in [382, 390] {
            let window = host(SenkoToolStrip(items: ids.map { item($0) }, label: "Tools", id: "strip"), width: width)
            let frames = try ids.map { try element($0, in: window).accessibilityFrame }
            XCTAssertEqual(frames[0].minX, SenkoSpace.s8, accuracy: 0.5, "\(width)")
            XCTAssertEqual(frames[5].maxX, width - SenkoSpace.s8, accuracy: 0.5, "\(width)")
            for frame in frames { XCTAssertGreaterThanOrEqual(frame.width, StudioShellMetrics.stripTileMin, "\(width)") }
        }
    }

    /// Where the items fit, a label has its whole share: a long one is drawn as wide as the same text on its own.
    func testALongLabelIsWholeWhereTheItemsFit() throws {
        let title: LocalizedStringKey = "Инструменты"
        let alone = host(Text(title).senkoType(.caption).foregroundStyle(SenkoColor.ink).frame(width: 200, height: 40)
            .background(SenkoColor.surface), width: 380)
        let whole = try drawnWidth(in: alone, CGRect(x: 95, y: 2, width: 190, height: 36))
        XCTAssertGreaterThan(whole, 70, "wider than a 64-point tile has room for")
        // The label is what the same strip without it doesn't have, whatever the screen draws behind both; down the window,
        // clear of a phone's status bar.
        func tile(_ title: LocalizedStringKey) throws -> [[UInt32]] {
            let items = ["a", "b", "c", "d"].map { item($0, title: $0 == "b" ? title : "Format") }
            let window = host(SenkoToolStrip(items: items, label: "Tools", id: "strip").padding(.top, 100), width: 380)
            let tile = try element("b", in: window).accessibilityFrame
            // Under the glyph: 22 and 4 above the label, all of it centred in the strip's 64.
            return try pixels(in: window, CGRect(x: tile.minX, y: 100 + 36, width: tile.width, height: 24))
        }
        let labelled = try tile(title), blank = try tile(" ")
        let columns = labelled[0].indices.filter { x in zip(labelled, blank).contains { $0[x] != $1[x] } }
        let first = try XCTUnwrap(columns.first), last = try XCTUnwrap(columns.last)
        XCTAssertEqual(CGFloat(last - first + 1) / alone.traitCollection.displayScale, whole, accuracy: 1)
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

    /// Right to left the column is at the right, its tiles in its middle and its hairline on its left, toward the stage.
    func testTheColumnMirrors() throws {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let mirrored = direction == .rightToLeft
            let view = HStack(spacing: 0) {
                SenkoToolStrip(items: [item("a"), item("b")], axis: .column, label: "Tools", id: "strip")
                Color.clear
            }
            let window = host(view.environment(\.layoutDirection, direction), width: 380)
            for id in ["a", "b"] {
                XCTAssertEqual(try element(id, in: window).accessibilityFrame.midX, mirrored ? 350 : 30, accuracy: 0.5, "\(direction)")
            }
            // Across the column, under its tiles: `surface`, but for one point of `line`.
            let row = try pixels(in: window, CGRect(x: mirrored ? 320 : 0, y: 250, width: 60, height: 1))[0]
            let point = Int(window.traitCollection.displayScale), surface = row[row.count / 2]
            XCTAssertEqual(row.indices.filter { row[$0] != surface },
                           Array(mirrored ? 0..<point : row.count - point..<row.count), "\(direction)")
        }
    }

    /// A column that gets less room brings its selected tile back into view.
    func testAShorterColumnKeepsTheSelectedItemInView() throws {
        let room = Room()
        let window = host(Resizing(ids: Array(Self.many.prefix(6)), room: room), width: 380)
        XCTAssertLessThanOrEqual(try element("5", in: window).accessibilityFrame.maxY, 380)
        room.height = 200
        let deadline = Date().addingTimeInterval(5)
        while try element("5", in: window).accessibilityFrame.maxY > 200.5, Date() < deadline { hosting.settle(window, turns: 1) }
        let frame = try element("5", in: window).accessibilityFrame
        XCTAssertLessThanOrEqual(frame.maxY, 200.5)
        XCTAssertGreaterThanOrEqual(frame.minY, -0.5)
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

    /// An unavailable action has no menu: its rows are not VoiceOver's actions either.
    func testADisabledActionHasNoMenu() throws {
        let action = ShellAction(id: "run", title: "Format", symbol: "play", enabled: false, action: {},
                                 menu: [ShellMenuRow(id: "rename", title: "Rename", symbol: "pencil") {}])
        let run = try element("run", in: host(SenkoToolStrip(items: [item("a")], action: action, label: "Tools", id: "strip"), width: 380))
        XCTAssertTrue(run.accessibilityTraits.contains(.notEnabled))
        XCTAssertFalse((run.accessibilityCustomActions ?? []).contains { $0.name == AppLocalized("Rename") })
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
            let rows = try pixels(in: window, CGRect(x: 300, y: 0, width: 1, height: height)).map { $0[0] }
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

    @Observable final class Room { var height: CGFloat = 380 }

    /// A column in a room of a changing height, its last item selected.
    private struct Resizing: View {
        let ids: [String]
        let room: Room

        var body: some View {
            SenkoToolStrip(items: ids.map { id in
                .init(id: id, title: "Format", symbol: "textformat", selected: id == ids.last) {}
            }, axis: .column, label: "Tools", id: "strip")
                .frame(height: room.height)
        }
    }

    /// `view` at the top of a window, edge to edge.
    private func host<V: View>(_ view: V, width: CGFloat, typeSize: DynamicTypeSize = .large) -> UIWindow {
        hosting.host(VStack(spacing: 0) { view; Spacer(minLength: 0) }, width: width, height: 400, typeSize: typeSize, safeArea: false)
    }

    private func element(_ id: String, in window: UIWindow) throws -> NSObject {
        try XCTUnwrap(hosting.element(id, in: window), id)
    }

    /// The window's pixels inside `rect` (in points), row by row.
    private func pixels(in window: UIWindow, _ rect: CGRect) throws -> [[UInt32]] {
        let scale = window.traitCollection.displayScale
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let area = rect.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let part = try XCTUnwrap(image.cgImage?.cropping(to: area))
        var data = [UInt32](repeating: 0, count: part.width * part.height)
        data.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: part.width, height: part.height, bitsPerComponent: 8,
                      bytesPerRow: part.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        }
        return (0..<part.height).map { Array(data[$0 * part.width..<($0 + 1) * part.width]) }
    }

    /// How wide what is drawn inside `rect` is, in points, on a plain background.
    private func drawnWidth(in window: UIWindow, _ rect: CGRect) throws -> CGFloat {
        let rows = try pixels(in: window, rect)
        let plain = try XCTUnwrap(rows.first?.first)
        let columns = rows[0].indices.filter { x in rows.contains { $0[x] != plain } }
        guard let first = columns.first, let last = columns.last else { return 0 }
        return CGFloat(last - first + 1) / window.traitCollection.displayScale
    }
}
