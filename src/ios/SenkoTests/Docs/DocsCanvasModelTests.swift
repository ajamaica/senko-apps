import CoreGraphics
import XCTest
@testable import Senko

/// The canvas prototype's non-visual parts (D2b): positions, page geometry and hit mapping, tile
/// invalidation after an edit, marked text, the ribbon's WordCraft ids and selection rects.
/// Android: DocsCanvasModelTest.kt.
final class DocsCanvasModelTests: XCTestCase {
    // MARK: Positions

    func testPositionsReadAndWriteWordCraftJSON() throws {
        let body = try XCTUnwrap(DocsPos(json: ["story": "body", "path": [2, 0, 1, 0], "off": 5]))
        XCTAssertEqual(body, DocsPos(path: [2, 0, 1, 0], off: 5))
        XCTAssertEqual(body.json["story"] as? String, "body")
        XCTAssertEqual(body.json["path"] as? [Int], [2, 0, 1, 0])
        XCTAssertEqual(body.json["off"] as? Int, 5)
        let part = try XCTUnwrap(DocsPos(json: ["story": ["part": 3], "path": [0], "off": 0]))
        XCTAssertEqual(part.story, .part(3))
        XCTAssertEqual((part.json["story"] as? [String: Int])?["part"], 3)
        XCTAssertNil(DocsPos(json: ["path": "x"]))
        XCTAssertNil(DocsPos(json: nil))
    }

    func testPositionsCompareInDocumentOrder() {
        XCTAssertLessThan(DocsPos(path: [0], off: 9), DocsPos(path: [1], off: 0))
        XCTAssertLessThan(DocsPos(path: [1], off: 2), DocsPos(path: [1], off: 3))
        XCTAssertLessThan(DocsPos(path: [1], off: 0), DocsPos(path: [1, 0, 0, 0], off: 0))
        XCTAssertLessThan(DocsPos(path: [1, 0, 0, 0], off: 4), DocsPos(path: [1, 0, 1, 0], off: 0))
        XCTAssertLessThan(DocsPos(path: [9], off: 0), DocsPos(story: .part(0), path: [0], off: 0))
    }

    // MARK: Page geometry and hit mapping

    private let letter = CGSize(width: 612, height: 792)

    func testPagesFitTheWindowWidthWithGaps() {
        let geometry = DocsPageGeometry(pages: [letter, letter], width: 402)
        XCTAssertEqual(geometry.zoom, (402 - 2 * DocsPageGeometry.margin) / 612, accuracy: 0.0001)
        let first = geometry.frame(of: 0)
        let second = geometry.frame(of: 1)
        XCTAssertEqual(first.minX, DocsPageGeometry.margin, accuracy: 0.001)
        XCTAssertEqual(first.minY, DocsPageGeometry.gap, accuracy: 0.001)
        XCTAssertEqual(first.width, 402 - 2 * DocsPageGeometry.margin, accuracy: 0.001)
        XCTAssertEqual(second.minY, first.maxY + DocsPageGeometry.gap, accuracy: 0.001)
        XCTAssertEqual(geometry.contentHeight, second.maxY + DocsPageGeometry.gap, accuracy: 0.001)
    }

    func testWideWindowsCapTheZoomAndCenterThePage() {
        let geometry = DocsPageGeometry(pages: [letter], width: 1366)
        XCTAssertEqual(geometry.zoom, DocsPageGeometry.maxZoom, accuracy: 0.0001)
        let frame = geometry.frame(of: 0)
        XCTAssertEqual(frame.midX, 683, accuracy: 0.001)
    }

    /// Make Larger and Make Smaller: a user scale on top of the fit, past the window's width the
    /// page starts at the margin and the content grows sideways.
    func testMakeLargerScalesThePagesPastTheWindow() {
        let fit = DocsPageGeometry(pages: [letter], width: 402)
        let larger = DocsPageGeometry(pages: [letter], width: 402, userScale: 2)
        XCTAssertEqual(larger.zoom, fit.zoom * 2, accuracy: 0.0001)
        XCTAssertEqual(larger.frame(of: 0).minX, DocsPageGeometry.margin, accuracy: 0.001)
        XCTAssertEqual(larger.contentWidth, 612 * larger.zoom + 2 * DocsPageGeometry.margin, accuracy: 0.001)
        XCTAssertEqual(fit.contentWidth, 402, accuracy: 0.001)
        XCTAssertEqual(DocsPageGeometry.clampedScale(9), DocsPageGeometry.maxUserScale)
        XCTAssertEqual(DocsPageGeometry.clampedScale(0.1), DocsPageGeometry.minUserScale)
        // A larger page is hit at the same page points.
        let hit = larger.pagePoint(at: CGPoint(x: larger.frame(of: 0).minX + 100 * larger.zoom, y: larger.frame(of: 0).minY + 50 * larger.zoom))
        XCTAssertEqual(hit?.point.x ?? 0, 100, accuracy: 0.01)
    }

    /// VoiceOver's headings: a paragraph style's heading level (Title is 1, body text none).
    func testParagraphStylesGiveHeadingLevels() {
        XCTAssertEqual(DocsAccessibility.headingLevel(style: "Heading1"), 1)
        XCTAssertEqual(DocsAccessibility.headingLevel(style: "Heading 3"), 3)
        XCTAssertEqual(DocsAccessibility.headingLevel(style: "Title"), 1)
        XCTAssertNil(DocsAccessibility.headingLevel(style: "Normal"))
        XCTAssertNil(DocsAccessibility.headingLevel(style: "ListParagraph"))
        XCTAssertNil(DocsAccessibility.headingLevel(style: "Heading10"))
    }

    func testAViewPointMapsToItsPageAndPagePoints() throws {
        let geometry = DocsPageGeometry(pages: [letter, letter], width: 402)
        let second = geometry.frame(of: 1)
        let hit = try XCTUnwrap(geometry.pagePoint(at: CGPoint(x: second.minX + 61.2 * geometry.zoom, y: second.minY + 100 * geometry.zoom)))
        XCTAssertEqual(hit.page, 1)
        XCTAssertEqual(hit.point.x, 61.2, accuracy: 0.01)
        XCTAssertEqual(hit.point.y, 100, accuracy: 0.01)
        // In the gap below page 1, the nearest page; off the side, clamped to the page edge.
        let gap = try XCTUnwrap(geometry.pagePoint(at: CGPoint(x: 1, y: geometry.frame(of: 0).maxY + 2)))
        XCTAssertEqual(gap.page, 0)
        XCTAssertEqual(gap.point.x, 0, accuracy: 0.001)
        XCTAssertEqual(gap.point.y, 792, accuracy: 0.001)
        XCTAssertNil(DocsPageGeometry(pages: [], width: 402).pagePoint(at: .zero))
    }

    func testPageRectsMapBackToTheView() {
        let geometry = DocsPageGeometry(pages: [letter, letter], width: 402)
        let rect = geometry.viewRect(CGRect(x: 72, y: 72, width: 2, height: 14), page: 1)
        let frame = geometry.frame(of: 1)
        XCTAssertEqual(rect.minX, frame.minX + 72 * geometry.zoom, accuracy: 0.001)
        XCTAssertEqual(rect.minY, frame.minY + 72 * geometry.zoom, accuracy: 0.001)
        XCTAssertEqual(rect.height, 14 * geometry.zoom, accuracy: 0.001)
    }

    func testVisibleTilesCoverTheViewportOnly() {
        let geometry = DocsPageGeometry(pages: [letter, letter, letter], width: 402)
        let top = geometry.tiles(in: CGRect(x: 0, y: 0, width: 402, height: 300))
        XCTAssertFalse(top.isEmpty)
        XCTAssertTrue(top.allSatisfy { $0.page == 0 })
        XCTAssertEqual(top.first, DocsTileKey(page: 0, row: 0))
        let all = geometry.tiles(in: CGRect(x: 0, y: 0, width: 402, height: geometry.contentHeight))
        let rows = Int((792 / DocsPageGeometry.tileHeight).rounded(.up))
        XCTAssertEqual(all.count, 3 * rows)
        // The last row is cut at the page's bottom.
        let last = geometry.tileArea(DocsTileKey(page: 0, row: rows - 1))
        XCTAssertEqual(last.maxY, 792, accuracy: 0.001)
        XCTAssertEqual(last.width, 612, accuracy: 0.001)
    }

    // MARK: Tile invalidation

    func testAnEditRedrawsFromItsLineToTheEnd() {
        let rows = Int((792 / DocsPageGeometry.tileHeight).rounded(.up))
        let cached = Set((0..<3).flatMap { page in (0..<rows).map { DocsTileKey(page: page, row: $0) } })
        // An edit 300 pt down page 1: page 0 and page 1's rows above the edit stay.
        let dropped = DocsTileInvalidation.dropped(cached, editPage: 1, editTop: 300, pageCount: 3)
        XCTAssertFalse(dropped.contains { $0.page == 0 })
        let editRow = Int(300 / DocsPageGeometry.tileHeight)
        for row in 0..<rows {
            XCTAssertEqual(dropped.contains(DocsTileKey(page: 1, row: row)), row >= editRow, "row \(row)")
        }
        XCTAssertTrue((0..<rows).allSatisfy { dropped.contains(DocsTileKey(page: 2, row: $0)) })
    }

    func testAnEditNearAPagesTopAlsoRedrawsThePageBefore() {
        let cached: Set = [DocsTileKey(page: 0, row: 0), DocsTileKey(page: 0, row: 3), DocsTileKey(page: 1, row: 0)]
        let dropped = DocsTileInvalidation.dropped(cached, editPage: 1, editTop: 80, pageCount: 2)
        XCTAssertEqual(dropped, cached)
    }

    func testPagesThatNoLongerExistAreDropped() {
        let cached: Set = [DocsTileKey(page: 0, row: 0), DocsTileKey(page: 4, row: 0)]
        let dropped = DocsTileInvalidation.dropped(cached, editPage: 0, editTop: 700, pageCount: 2)
        XCTAssertEqual(dropped, [DocsTileKey(page: 4, row: 0)])
    }

    // MARK: Pinch to zoom

    func testPagePointsRoundTripThroughTheViewAtOneAndTwoTimesTheFit() throws {
        for scale: CGFloat in [1, 2] {
            let geometry = DocsPageGeometry(pages: [letter, letter], width: 402, userScale: scale)
            for (page, point) in [(0, CGPoint(x: 72, y: 72)), (1, CGPoint(x: 540, y: 700)), (1, CGPoint(x: 306, y: 396))] {
                let view = geometry.viewPoint(point, page: page)
                let back = try XCTUnwrap(geometry.location(at: view))
                XCTAssertEqual(back.page, page, "\(scale)x")
                XCTAssertEqual(back.point.x, point.x, accuracy: 0.001, "\(scale)x")
                XCTAssertEqual(back.point.y, point.y, accuracy: 0.001, "\(scale)x")
            }
        }
        // Twice the fit draws everything twice as large: the same page distance is twice the view distance.
        let fit = DocsPageGeometry(pages: [letter], width: 402)
        let double = DocsPageGeometry(pages: [letter], width: 402, userScale: 2)
        XCTAssertEqual(double.zoom, 2 * fit.zoom, accuracy: 0.0001)
        let a = double.viewPoint(CGPoint(x: 100, y: 100), page: 0), b = double.viewPoint(CGPoint(x: 200, y: 100), page: 0)
        XCTAssertEqual(b.x - a.x, 100 * double.zoom, accuracy: 0.001)
    }

    func testHitTestingFindsTheSameWordAtOneAndTwoTimesTheFit() throws {
        // A word's page point, tapped where each zoom draws it, is the same page point.
        let word = CGPoint(x: 300, y: 410)
        for scale: CGFloat in [1, 2] {
            let geometry = DocsPageGeometry(pages: [letter, letter], width: 402, userScale: scale)
            let tap = geometry.viewPoint(word, page: 1)
            let hit = try XCTUnwrap(geometry.pagePoint(at: tap))
            XCTAssertEqual(hit.page, 1)
            XCTAssertEqual(hit.point.x, word.x, accuracy: 0.001, "\(scale)x")
            XCTAssertEqual(hit.point.y, word.y, accuracy: 0.001, "\(scale)x")
        }
        // At 2x the page is wider than the window: it starts at the margin and the content scrolls sideways.
        let double = DocsPageGeometry(pages: [letter], width: 402, userScale: 2)
        XCTAssertEqual(double.frame(of: 0).minX, DocsPageGeometry.margin, accuracy: 0.001)
        XCTAssertGreaterThan(double.contentWidth, 402)
        // Scrolled 300 to the right, a tap 100 from the window's left edge is on the page's right half.
        let hit = try XCTUnwrap(double.pagePoint(at: CGPoint(x: 300 + 100, y: 200)))
        XCTAssertEqual(hit.point.x, (400 - DocsPageGeometry.margin) / double.zoom, accuracy: 0.001)
    }

    func testAPinchKeepsThePointUnderTheFingers() throws {
        let viewport = CGSize(width: 402, height: 700)
        let pages = [letter, letter, letter, letter]
        let fit = DocsPageGeometry(pages: pages, width: 402)
        // The fingers' centre 200 across and 300 down the window, the content scrolled 500 down.
        let screen = CGPoint(x: 200, y: 300)
        let anchor = try XCTUnwrap(fit.location(at: CGPoint(x: screen.x, y: 500 + screen.y)))
        for scale: CGFloat in [1.5, 2, 3] {
            let zoomed = DocsPageGeometry(pages: pages, width: 402, userScale: scale)
            let offset = DocsZoom.offset(keeping: anchor, at: screen, in: zoomed, viewport: viewport)
            let under = try XCTUnwrap(zoomed.location(at: CGPoint(x: offset.x + screen.x, y: offset.y + screen.y)))
            XCTAssertEqual(under.page, anchor.page, "\(scale)x")
            XCTAssertEqual(under.point.x, anchor.point.x, accuracy: 0.01, "\(scale)x")
            XCTAssertEqual(under.point.y, anchor.point.y, accuracy: 0.01, "\(scale)x")
        }
        // Back at the fit the content is the window's width: no sideways scroll is left.
        let back = DocsZoom.offset(keeping: anchor, at: screen, in: fit, viewport: viewport)
        XCTAssertEqual(back.x, 0, accuracy: 0.001)
    }

    func testAPinchNeverScrollsPastTheContentsEdges() {
        let viewport = CGSize(width: 402, height: 700)
        let zoomed = DocsPageGeometry(pages: [letter], width: 402, userScale: 3)
        let corner = DocsZoom.offset(keeping: (0, .zero), at: CGPoint(x: 390, y: 690), in: zoomed, viewport: viewport)
        XCTAssertEqual(corner, .zero, "the page's top left can't come further in than the content's top left")
        let end = DocsZoom.offset(keeping: (0, CGPoint(x: 612, y: 792)), at: .zero, in: zoomed, viewport: viewport)
        XCTAssertEqual(end.x, zoomed.contentWidth - viewport.width, accuracy: 0.001)
        XCTAssertEqual(end.y, zoomed.contentHeight - viewport.height, accuracy: 0.001)
        // Insets (the keyboard) extend how far the content can scroll.
        let inset = DocsZoom.offset(keeping: (0, CGPoint(x: 612, y: 792)), at: .zero, in: zoomed, viewport: viewport, bottom: 300)
        XCTAssertEqual(inset.y, zoomed.contentHeight - viewport.height + 300, accuracy: 0.001)
    }

    // MARK: Edge to edge: the bars over the canvas are content insets

    /// A phone's canvas (402 x 874) with 150 pt of chrome above the page and 100 pt below it.
    private let phone = DocsViewport(size: CGSize(width: 402, height: 874), top: 150, bottom: 100)

    func testTheScrollLimitsLeaveRoomForTheBars() {
        let g = DocsPageGeometry(pages: [letter, letter], width: phone.fitWidth)
        // At rest the first page starts below the top chrome.
        XCTAssertEqual(phone.minOffset, CGPoint(x: 0, y: -150))
        XCTAssertEqual(g.frame(of: 0).minY - phone.minOffset.y, 150 + DocsPageGeometry.gap, accuracy: 0.001)
        // At the end the last page's bottom is above the bottom chrome.
        let end = phone.maxOffset(g).y
        XCTAssertEqual(end, g.contentHeight - 874 + 100, accuracy: 0.001)
        XCTAssertEqual(g.frame(of: 1).maxY - end, 874 - 100 - DocsPageGeometry.gap, accuracy: 0.001)
        XCTAssertEqual(phone.clamp(CGPoint(x: 0, y: -1000), g).y, -150)
        XCTAssertEqual(phone.clamp(CGPoint(x: 0, y: 1e6), g).y, end, accuracy: 0.001)
        // At the fit nothing scrolls sideways, and a one-finger drag keeps to one axis; a short document stays at rest.
        XCTAssertEqual(phone.clamp(CGPoint(x: 50, y: -150), g).x, 0, accuracy: 0.01)
        XCTAssertFalse(phone.pansBothWays(g))
        var tall = phone
        tall.size.height = 20_000
        XCTAssertEqual(tall.maxOffset(g).y, -150)
    }

    func testZoomedInOneFingerPansBothWaysUnderTheBars() throws {
        let g = DocsPageGeometry(pages: [letter, letter, letter], width: phone.fitWidth, userScale: 2)
        XCTAssertTrue(phone.pansBothWays(g), "zoomed in: free panning, bouncing sideways")
        XCTAssertEqual(phone.clamp(CGPoint(x: 100, y: 300), g), CGPoint(x: 100, y: 300))
        XCTAssertEqual(phone.maxOffset(g).x, g.contentWidth - 402, accuracy: 0.001)
        // A pinch's anchor at the content's top can't come down past the top chrome.
        let anchor = try XCTUnwrap(g.location(at: CGPoint(x: 200, y: 0)))
        let offset = DocsZoom.offset(keeping: anchor, at: CGPoint(x: 200, y: 400), in: g, viewport: phone.size,
                                     top: phone.top, left: phone.left, bottom: phone.bottom, right: phone.right)
        XCTAssertEqual(offset.y, -150, accuracy: 0.001)
    }

    func testTheCaretIsKeptClearOfTheBars() {
        let g = DocsPageGeometry(pages: [letter, letter, letter], width: phone.fitWidth)
        let margin = CGSize(width: 4, height: 24)
        // A caret 100 pt into the content shows below the top chrome at rest: no scroll.
        let high = CGRect(x: 100, y: 100, width: 2, height: 20)
        XCTAssertEqual(phone.reveal(high, from: CGPoint(x: 0, y: -150), margin: margin, g), CGPoint(x: 0, y: -150))
        // Scrolled down 500, it is under the top chrome: brought to just below it.
        let up = phone.reveal(high, from: CGPoint(x: 0, y: 500), margin: margin, g)
        XCTAssertEqual(up.y, 100 - 24 - 150, accuracy: 0.001)
        XCTAssertTrue(phone.shows(high, at: up))
        // A caret at 900 is under the bottom chrome at rest: it scrolls up just above it.
        let low = CGRect(x: 100, y: 900, width: 2, height: 20)
        XCTAssertFalse(phone.shows(low, at: CGPoint(x: 0, y: -150)))
        let down = phone.reveal(low, from: CGPoint(x: 0, y: -150), margin: margin, g)
        XCTAssertEqual(down.y, 920 + 24 - (874 - 100), accuracy: 0.001)
        XCTAssertTrue(phone.shows(low, at: down))
        // The keyboard comes up (the bottom inset grows): the same caret needs more.
        var keyboard = phone
        keyboard.bottom = 400
        XCTAssertEqual(keyboard.reveal(low, from: CGPoint(x: 0, y: -150), margin: margin, g).y, 920 + 24 - (874 - 400), accuracy: 0.001)
    }

    func testTheBarsChangingKeepTheContentInPlace() {
        let g = DocsPageGeometry(pages: [letter, letter, letter], width: phone.fitWidth)
        // The title row hides (the top chrome 60 shorter): at rest stays at rest.
        var shorter = phone
        shorter.top = 90
        XCTAssertEqual(shorter.follow(phone, offset: CGPoint(x: 0, y: -150), g), CGPoint(x: 0, y: -90))
        // Scrolled, the content moves up with the chrome's edge, as it did when the canvas grew.
        XCTAssertEqual(shorter.follow(phone, offset: CGPoint(x: 0, y: 400), g), CGPoint(x: 0, y: 460))
    }

    func testOnAWideWindowThePagesFitTheColumnAndUseTheWindowZoomedIn() {
        let side: CGFloat = (1024 - 700) / 2
        let wide = DocsViewport(size: CGSize(width: 1024, height: 1366), top: 120, left: side, bottom: 60, right: side)
        XCTAssertEqual(wide.fitWidth, 700)
        let fit = DocsPageGeometry(pages: [letter], width: wide.fitWidth)
        // At rest the page sits in the column, the gutter beside it.
        XCTAssertEqual(wide.minOffset.x, -side)
        XCTAssertEqual(wide.maxOffset(fit).x, -side, accuracy: 0.01)
        // Zoomed in it pans over the gutter, to the window's edges.
        let zoomed = DocsPageGeometry(pages: [letter], width: wide.fitWidth, userScale: 2)
        XCTAssertEqual(wide.maxOffset(zoomed).x, zoomed.contentWidth - 1024 + side, accuracy: 0.001)
        XCTAssertTrue(wide.pansBothWays(zoomed))
    }

    func testThePinchRangeIsFitWidthToThreeTimesIt() {
        XCTAssertEqual(DocsZoom.pinched(0.4, from: 1), 1, "never below the fit")
        XCTAssertEqual(DocsZoom.pinched(2.2, from: 1), 2.2)
        XCTAssertEqual(DocsZoom.pinched(9, from: 2), DocsZoom.maxScale)
        XCTAssertEqual(DocsZoom.maxScale, 3)
        // Make Smaller went below the fit: a pinch starting there may stay there, not jump up to the fit.
        XCTAssertEqual(DocsZoom.pinched(0.6, from: 0.5), 0.6)
        XCTAssertEqual(DocsZoom.pinched(0.4, from: 0.5), 0.5)
    }

    func testTilesStayWithinTheRasterLimitAtEveryZoom() {
        // An iPhone (3 px per point) and an iPad (2 px per point), from the fit to 3x.
        for (width, screen) in [(CGFloat(402), CGFloat(3)), (1024, 2)] {
            for scale: CGFloat in [1, 2, 3] {
                let geometry = DocsPageGeometry(pages: [letter], width: width, userScale: scale)
                let grid = DocsTileGrid(pixelScale: geometry.zoom * screen)
                let keys = geometry.tiles(in: CGRect(x: 0, y: 0, width: geometry.contentWidth, height: geometry.contentHeight), grid: grid)
                var covered: CGFloat = 0
                for key in keys {
                    let area = geometry.tileArea(key, grid: grid)
                    XCTAssertLessThanOrEqual((area.width * grid.pixelScale).rounded(.up), DocsTileGrid.maxWidthPixels + 1)
                    XCTAssertLessThanOrEqual((area.height * grid.pixelScale).rounded(.up), DocsTileGrid.maxHeightPixels + 1)
                    covered += area.width * area.height
                }
                XCTAssertEqual(covered, 612 * 792, accuracy: 1, "the tiles cover the page once (\(width) at \(scale)x)")
                XCTAssertEqual(Set(keys).count, keys.count)
            }
        }
        // At the fit on a phone the tiles are today's: full-width strips 256 points tall.
        let phone = DocsTileGrid(pixelScale: DocsPageGeometry(pages: [letter], width: 402).zoom * 3)
        XCTAssertEqual(phone.tileHeight, DocsPageGeometry.tileHeight)
        XCTAssertEqual(phone.columns(pageWidth: 612), 1)
    }

    func testOnlyTheVisibleColumnsAreDrawnWhenZoomedIn() {
        let geometry = DocsPageGeometry(pages: [letter], width: 402, userScale: 3)
        let grid = DocsTileGrid(pixelScale: geometry.zoom * 3)
        XCTAssertGreaterThan(grid.columns(pageWidth: 612), 1)
        let left = geometry.tiles(in: CGRect(x: 0, y: 0, width: 402, height: 700), grid: grid)
        XCTAssertFalse(left.isEmpty)
        XCTAssertTrue(left.allSatisfy { $0.col < grid.columns(pageWidth: 612) - 1 }, "the page's right edge is off screen")
        XCTAssertTrue(left.allSatisfy { geometry.tileArea($0, grid: grid).minY < 700 / geometry.zoom })
    }

    func testAnEditRedrawsFromItsLineWithTheZoomedGridsRows() {
        let grid = DocsTileGrid(pixelScale: 9)
        let rows = Int((792 / grid.tileHeight).rounded(.up))
        let cached = Set((0..<rows).flatMap { row in (0..<2).map { DocsTileKey(page: 0, row: row, col: $0) } })
        let dropped = DocsTileInvalidation.dropped(cached, editPage: 0, editTop: 300, pageCount: 1, tileHeight: grid.tileHeight)
        let editRow = Int(300 / grid.tileHeight)
        for key in cached { XCTAssertEqual(dropped.contains(key), key.row >= editRow, "\(key)") }
    }

    func testTheTileCacheDropsTheFarthestTilesOverItsBudget() {
        let visible = CGRect(x: 0, y: 1050, width: 400, height: 700)
        let tiles: [(key: DocsTileKey, rect: CGRect, pixels: Int)] = (0..<10).map { row in
            (DocsTileKey(page: 0, row: row), CGRect(x: 0, y: CGFloat(row) * 300, width: 400, height: 300), 1000)
        }
        XCTAssertTrue(DocsTileCache.evicted(tiles, visible: visible, maxPixels: 10_000).isEmpty, "within the budget")
        let dropped = DocsTileCache.evicted(tiles, visible: visible, maxPixels: 6000)
        XCTAssertEqual(dropped.count, 4)
        // Rows 3 to 5 show; the farthest go first: row 9 (950 away), then 0 (750), 8 (650) and 1 (450).
        XCTAssertEqual(dropped, [DocsTileKey(page: 0, row: 9), DocsTileKey(page: 0, row: 0), DocsTileKey(page: 0, row: 8),
                                 DocsTileKey(page: 0, row: 1)])
        // Tiles that show stay even over the budget.
        let tight = DocsTileCache.evicted(tiles, visible: visible, maxPixels: 0)
        XCTAssertFalse(tight.contains(DocsTileKey(page: 0, row: 4)))
        XCTAssertEqual(tight.count, 10 - 3)
    }

    // MARK: Marked text

    func testMarkedTextStaysOnTheHostUntilCommitted() {
        var marked = DocsMarkedText()
        XCTAssertFalse(marked.isActive)
        marked.set("に", selected: NSRange(location: 1, length: 0))
        marked.set("にほ", selected: NSRange(location: 2, length: 0))
        XCTAssertTrue(marked.isActive)
        XCTAssertEqual(marked.text, "にほ")
        XCTAssertEqual(marked.selected, NSRange(location: 2, length: 0))
        // Committing hands back the one insert to run, and ends the composition.
        XCTAssertEqual(marked.commit(), "にほ")
        XCTAssertFalse(marked.isActive)
        XCTAssertNil(marked.commit())
    }

    func testInsertingWhileComposingReplacesTheMarkedText() {
        var marked = DocsMarkedText()
        marked.set("にほんご", selected: NSRange(location: 4, length: 0))
        XCTAssertEqual(marked.insert("日本語"), "日本語")
        XCTAssertFalse(marked.isActive)
        XCTAssertEqual(marked.insert("a"), "a")
    }

    func testBackspaceEditsTheMarkedTextFirst() {
        var marked = DocsMarkedText()
        XCTAssertFalse(marked.deleteBackward())
        marked.set("にほ", selected: NSRange(location: 2, length: 0))
        XCTAssertTrue(marked.deleteBackward())
        XCTAssertEqual(marked.text, "に")
        XCTAssertTrue(marked.deleteBackward())
        XCTAssertFalse(marked.isActive)
        // Setting empty marked text (the IME cancelling) ends the composition without an insert.
        marked.set("x", selected: NSRange(location: 1, length: 0))
        marked.set("", selected: NSRange(location: 0, length: 0))
        XCTAssertFalse(marked.isActive)
        XCTAssertNil(marked.commit())
    }

    // MARK: Text index (UITextInput's offsets over WordCraft's UTF-8 positions)

    private func index() -> DocsTextIndex {
        DocsTextIndex(blocks: [
            ["index": 0, "type": "paragraph", "text": "Héllo", "len": 6],
            ["index": 1, "type": "table", "cells": [["Shop", "Since"], ["Victrola", "a\nb"]]],
            ["index": 2, "type": "paragraph", "text": "日本", "len": 6],
        ])
    }

    func testOffsetsCountUTF16AcrossParagraphs() throws {
        let index = index()
        XCTAssertEqual(index.offset(of: DocsPos(path: [0], off: 0)), 0)
        // "Hé" is 3 UTF-8 bytes and 2 UTF-16 units.
        XCTAssertEqual(index.offset(of: DocsPos(path: [0], off: 3)), 2)
        // Each paragraph is followed by one separator; a table counts as one unit.
        XCTAssertEqual(index.offset(of: DocsPos(path: [1, 0, 0, 0], off: 2)), 6)
        XCTAssertEqual(index.offset(of: DocsPos(path: [2], off: 3)), 9)
        XCTAssertEqual(index.length, 10)
        XCTAssertEqual(index.position(at: 2), DocsPos(path: [0], off: 3))
        XCTAssertEqual(index.position(at: 9), DocsPos(path: [2], off: 3))
        XCTAssertEqual(index.position(at: 99), DocsPos(path: [2], off: 6))
        XCTAssertEqual(index.position(at: -3), DocsPos(path: [0], off: 0))
        XCTAssertEqual(index.text(from: DocsPos(path: [0], off: 1), to: DocsPos(path: [2], off: 3)), "éllo\n\u{FFFC}\n日")
        XCTAssertEqual(index.end, DocsPos(path: [2], off: 6))
        // The accessibility value reads the table's cells, a tab between cells and a row a line.
        XCTAssertEqual(index.spokenText, "Héllo\nShop\tSince\nVictrola\ta b\n日本")
    }

    // MARK: Ribbon commands

    func testEveryEditorCommandRunsAWordCraftCommand() {
        let ids: [OfficeCommand: String] = [
            .bold: "format.bold", .italic: "format.italic", .underline: "format.underline", .strikethrough: "format.strikethrough",
            .subscript: "format.subscript", .superscript: "format.superscript", .undo: "edit.undo", .redo: "edit.redo",
            .selectAll: "select.all", .alignLeft: "para.alignLeft", .alignCenter: "para.alignCenter", .alignRight: "para.alignRight",
            .justify: "para.justify", .bullets: "para.bullets", .numbering: "para.numbering", .indent: "para.indent",
            .outdent: "para.outdent", .heading1: "para.style", .heading2: "para.style", .heading3: "para.style", .normal: "para.style",
            .nextCell: "text.tab", .previousCell: "text.backTab",
        ]
        for (command, id) in ids { XCTAssertEqual(DocsWordCraftCommand.for(command)?.id, id, "\(command)") }
        XCTAssertEqual(DocsWordCraftCommand.for(.heading1)?.params["style"] as? String, "Heading 1")
        XCTAssertEqual(DocsWordCraftCommand.for(.heading3)?.params["style"] as? String, "Heading 3")
        XCTAssertEqual(DocsWordCraftCommand.for(.normal)?.params["style"] as? String, "Normal")
        // Find opens the editor's find bar.
        XCTAssertEqual(Set(OfficeCommand.allCases.filter { DocsWordCraftCommand.for($0) == nil }), [.find])
        // Edits change the document; undo, redo and select all are handled apart (they move no paragraph top).
        XCTAssertTrue(DocsWordCraftCommand.for(.bold)!.edits)
        XCTAssertFalse(DocsWordCraftCommand.for(.selectAll)!.edits)
    }

    func testTableCommandsRunWordCraftsTableCommands() {
        let ids = OfficeEditorModel.TableCommand.allCases.map { DocsWordCraftCommand.table($0).id }
        XCTAssertEqual(ids, ["table.insertRowAbove", "table.insertRowBelow", "table.insertColumnLeft", "table.insertColumnRight",
                             "table.deleteRow", "table.deleteColumn", "table.deleteTable"])
    }

    func testFormatValuesBecomeWordCraftParameters() {
        XCTAssertEqual(DocsWordCraftCommand.font("Georgia")?.params["name"] as? String, "Georgia")
        XCTAssertNil(DocsWordCraftCommand.font(nil), "the style's font has no WordCraft command")
        XCTAssertEqual(DocsWordCraftCommand.size(halfPoints: 23)?.params["size"] as? Double, 11.5)
        XCTAssertEqual(DocsWordCraftCommand.color("C00000").params["color"] as? String, "C00000")
        XCTAssertEqual(DocsWordCraftCommand.color(nil).params["color"] as? String, "auto")
        for (ooxml, wordcraft) in [("yellow", "yellow"), ("green", "brightGreen"), ("cyan", "turquoise"), ("magenta", "pink"),
                                   ("red", "red"), ("blue", "blue"), ("lightGray", "gray25")] {
            XCTAssertEqual(DocsWordCraftCommand.highlight(ooxml).params["color"] as? String, wordcraft, ooxml)
        }
        XCTAssertEqual(DocsWordCraftCommand.highlight(nil).params["color"] as? String, "none")
        XCTAssertEqual(DocsWordCraftCommand.table(rows: 3, columns: 2).params["cols"] as? Int, 2)
        let picture = DocsWordCraftCommand.picture(Data([1, 2, 3]), width: 144)
        XCTAssertEqual(picture.id, "insert.picture")
        XCTAssertEqual(picture.params["data"] as? String, "AQID")
        XCTAssertEqual(picture.params["width"] as? Double, 144)
        XCTAssertNil(picture.params["path"], "Senko never sends WordCraft a path")
    }

    func testTheRibbonsCommandsAreInWordCraftsCatalog() async throws {
        let engine = try await DocsEngine()
        let commands = try await engine.commands()
        let catalog = try XCTUnwrap(try commands.json() as? [[String: Any]])
        let ids = Set(catalog.compactMap { $0["id"] as? String })
        let used = ["text.insert", "text.backspace", "text.newParagraph", "caret.set", "select.word", "select.range", "format.state",
                    "format.font", "format.size", "format.color", "format.highlight", "format.clear", "insert.table", "insert.pageBreak",
                    "insert.picture", "view.darkMode", "edit.find", "edit.replace", "edit.replaceAll", "document.text",
                    "edit.findNext", "edit.findPrevious"]
            + OfficeEditorModel.TableCommand.allCases.map { DocsWordCraftCommand.table($0).id }
            + OfficeCommand.allCases.compactMap { DocsWordCraftCommand.for($0)?.id }
        for id in used { XCTAssertTrue(ids.contains(id), id) }
        try await engine.close()
    }

    // MARK: Selection rects

    func testWordCraftsSelectionRectsAreRead() {
        let rects = DocsSelectionRects.parse(["rects": [["page": 0, "x": 72, "y": 90, "width": 100.5, "height": 14],
                                                        ["page": 1, "x": 72, "y": 72, "width": 40, "height": 14], ["page": "x"]]])
        XCTAssertEqual(rects.map(\.page), [0, 1])
        XCTAssertEqual(rects[0].rect, CGRect(x: 72, y: 90, width: 100.5, height: 14))
        XCTAssertTrue(DocsSelectionRects.parse(nil).isEmpty)
    }

    func testASelectionOnOneLineIsOneRect() {
        let rects = DocsSelectionRects.rects(
            from: DocsCaret(page: 0, x: 100, top: 72, height: 14), to: DocsCaret(page: 0, x: 160, top: 72, height: 14),
            columns: { _ in 72...540 })
        XCTAssertEqual(rects.count, 1)
        XCTAssertEqual(rects[0].page, 0)
        XCTAssertEqual(rects[0].rect, CGRect(x: 100, y: 72, width: 60, height: 14))
    }

    func testASelectionOverLinesAndPagesFillsTheColumns() {
        let rects = DocsSelectionRects.rects(
            from: DocsCaret(page: 0, x: 300, top: 700, height: 14), to: DocsCaret(page: 1, x: 120, top: 100, height: 14),
            columns: { _ in 72...540 }, margins: { _ in (72, 720) })
        XCTAssertEqual(rects.map(\.page), [0, 0, 1, 1])
        XCTAssertEqual(rects[0].rect, CGRect(x: 300, y: 700, width: 240, height: 14))
        XCTAssertEqual(rects[1].rect, CGRect(x: 72, y: 714, width: 468, height: 6))
        XCTAssertEqual(rects[2].rect, CGRect(x: 72, y: 72, width: 468, height: 28))
        XCTAssertEqual(rects[3].rect, CGRect(x: 72, y: 100, width: 48, height: 14))
    }

    func testWordCraftsParagraphStateReadsAsTheDocsModels() {
        XCTAssertEqual(DocsParagraphState.align("justify"), "both")
        XCTAssertEqual(DocsParagraphState.align("center"), "center")
        XCTAssertNil(DocsParagraphState.align(nil))
        XCTAssertEqual(DocsParagraphState.listKind("bullet"), .bullet)
        XCTAssertEqual(DocsParagraphState.listKind("decimal"), .number)
        XCTAssertNil(DocsParagraphState.listKind(nil))
        XCTAssertEqual(DocsParagraphState.vertAlign(superscript: true, subscript: false), "superscript")
        XCTAssertEqual(DocsParagraphState.vertAlign(superscript: false, subscript: true), "subscript")
        XCTAssertNil(DocsParagraphState.vertAlign(superscript: nil, subscript: nil))
        XCTAssertEqual(DocsParagraphState.halfPoints(11), 22)
        XCTAssertEqual(DocsParagraphState.halfPoints(10.5), 21)
    }
}
