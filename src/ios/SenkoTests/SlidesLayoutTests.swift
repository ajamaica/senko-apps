import XCTest
@testable import Senko

/// SlidesLayout picks the Slides shell from the window size, with Office's breakpoints. The Android twin
/// (SlidesLayoutTest.kt) has the same rows.
final class SlidesLayoutTests: XCTestCase {
    private struct Row { let w, h: Double; let wide, rail, strip, beside, title: Bool }
    private let rows: [Row] = [
        Row(w: 393, h: 852, wide: false, rail: false, strip: true, beside: false, title: true),    // iPhone portrait
        Row(w: 852, h: 393, wide: false, rail: true,  strip: false, beside: true, title: false),   // iPhone landscape
        Row(w: 599, h: 900, wide: false, rail: false, strip: true, beside: false, title: true),    // just under wide
        Row(w: 600, h: 480, wide: true, rail: true, strip: false, beside: false, title: true),     // wide threshold
        Row(w: 800, h: 450, wide: false, rail: false, strip: true, beside: false, title: true),    // wide enough, too short
        Row(w: 700, h: 419, wide: false, rail: true,  strip: false, beside: true, title: false),   // just under roomy
        Row(w: 560, h: 400, wide: false, rail: false, strip: false, beside: false, title: false),   // short and narrow: neither
        Row(w: 700, h: 420, wide: false, rail: false, strip: true, beside: false, title: true),    // roomy threshold
        Row(w: 700, h: 900, wide: true, rail: true, strip: false, beside: true, title: true),      // side panel threshold
        Row(w: 1366, h: 1024, wide: true, rail: true, strip: false, beside: true, title: true),    // iPad landscape
        Row(w: 466, h: 678, wide: false, rail: false, strip: true, beside: false, title: true),    // iPhone Duo outer
        Row(w: 669, h: 951, wide: true, rail: true, strip: false, beside: false, title: true),     // iPhone Duo inner
    ]

    func testChromeFollowsOfficeBreakpoints() {
        for row in rows {
            let chrome = SlidesLayout.chrome(width: row.w, height: row.h)
            let at = "\(row.w)×\(row.h)"
            XCTAssertEqual(chrome.wide, row.wide, "wide at \(at)")
            XCTAssertEqual(chrome.rail, row.rail, "rail at \(at)")
            XCTAssertEqual(chrome.strip, row.strip, "strip at \(at)")
            XCTAssertEqual(chrome.inspectorBeside, row.beside, "inspector beside at \(at)")
            XCTAssertEqual(chrome.showsTitleRow, row.title, "title row at \(at)")
            XCTAssertEqual(chrome.redoInBar, row.wide, "Redo in the bar only when wide, at \(at)")
            XCTAssertEqual(chrome.inspectorWidth, OfficeLayout.sidePanelWidth)
            XCTAssertEqual(chrome.playInBar, row.w >= 480, "Play in the bar only from 480 wide (phones in portrait put it in ⋯), at \(at)")
            XCTAssertEqual(chrome.formatBeside, row.beside && !row.wide, "Aa as the side panel only without the ribbon, at \(at)")
        }
    }

    /// Ask plan Task 13: the soft keyboard never takes the ribbon away (an iPad in landscape, keyboard 560), while a phone's
    /// title row and strip still give way to it, as before.
    func testTheKeyboardKeepsWideButTakesTheRoom() {
        let pad = SlidesLayout.chrome(width: 1376, height: 1000, keyboard: 560)
        XCTAssertTrue(pad.wide)
        XCTAssertTrue(pad.rail)
        XCTAssertTrue(pad.showsTitleRow, "440 left above the keyboard is still roomy")
        XCTAssertEqual(SlidesLayout.chrome(width: 393, height: 760, keyboard: 336), SlidesLayout.chrome(width: 393, height: 424))
        XCTAssertFalse(SlidesLayout.chrome(width: 393, height: 700, keyboard: 336).showsTitleRow, "the title row gives way to the keyboard")
    }

    /// Fix round 1: what DeckScreen measures. The keyboard-free height (0 until its reader fires) feeds `wide`; the visible
    /// height above the keyboard feeds the title row.
    func testTheMeasuredSizesFeedTheChrome() {
        let visible = CGSize(width: 1376, height: 440)
        XCTAssertEqual(SlidesLayout.chrome(visible: visible, fullHeight: 0), SlidesLayout.chrome(width: 1376, height: 440),
                       "before the keyboard-free reader fires, the visible size stands in")
        XCTAssertFalse(SlidesLayout.chrome(visible: visible, fullHeight: 0).wide)
        let measured = SlidesLayout.chrome(visible: visible, fullHeight: 1000)
        XCTAssertEqual(measured, SlidesLayout.chrome(width: 1376, height: 1000, keyboard: 560))
        XCTAssertTrue(measured.wide, "the keyboard never takes the ribbon away")
        XCTAssertEqual(SlidesLayout.chrome(visible: CGSize(width: 393, height: 852), fullHeight: 852),
                       SlidesLayout.chrome(width: 393, height: 852), "no keyboard: as before")
        XCTAssertEqual(SlidesLayout.chrome(visible: CGSize(width: 393, height: 852), fullHeight: 500),
                       SlidesLayout.chrome(width: 393, height: 852), "a stale smaller reading never shrinks the window")
    }

    /// S4 critique #16: on a phone the strip gives way to Ask Senko's card; wide windows keep their rail.
    func testThePhoneStripGivesWayToTheAskCard() {
        let phone = SlidesLayout.chrome(width: 393, height: 852)
        XCTAssertTrue(phone.strip)
        XCTAssertTrue(SlidesLayout.showsStrip(phone, askOpen: false))
        XCTAssertFalse(SlidesLayout.showsStrip(phone, askOpen: true))
        let pad = SlidesLayout.chrome(width: 1376, height: 1000)
        XCTAssertEqual(SlidesLayout.showsStrip(pad, askOpen: true), pad.strip)
    }
}
