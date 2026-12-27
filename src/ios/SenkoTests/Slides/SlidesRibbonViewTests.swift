import SwiftUI
import UIKit
import XCTest
@testable import Senko

@MainActor @Observable private final class RibbonTab { var tab = SlideRibbon.Tab.home }

private struct RibbonHost: View {
    let model: DeckModel
    @Bindable var state: RibbonTab
    var body: some View {
        VStack(spacing: 0) {
            SlidesRibbon(model: model, tab: $state.tab)
            Spacer(minLength: 0)
        }
    }
}

/// The Slides ribbon hosted at the spec's widths (§7): each tab's fit is the shared case's, the tabs are a tab bar
/// that scrolls, More holds the rest, nothing selected leaves the text tools off, the context tab follows the
/// selection, and large text grows the row and fields. Android mirror: SlidesRibbonFitTest.kt.
@MainActor
final class SlidesRibbonViewTests: XCTestCase {
    private var hosting: SlidesHosting!
    private var savedLanguage: Bundle?

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
        savedLanguage = Bundle.main.languageBundle
    }

    override func tearDown() async throws {
        Bundle.main.languageBundle = savedLanguage
        await hosting.tearDown()
    }

    private func expectedFit(_ tab: SlideRibbon.Tab, _ width: Int) throws -> OfficeRibbonFit.Fit {
        let url = SlideSelectionFormatTests.shared.appendingPathComponent("ribbon-cases.json")
        let cases = try JSONDecoder().decode(DeckValue.self, from: Data(contentsOf: url))
        let e = cases["tabs"].array.first { $0["tab"].text == tab.rawValue }!["fits"][String(width)].array
        return OfficeRibbonFit.Fit(groups: Int(e[0].number), items: Int(e[1].number), more: e[2].flag)
    }

    /// The fit the row decided in `window` for `tab`, once every one of the tab's tools has been measured and the fit
    /// is the same a settle apart (the probe must be reset to nil before `window` is hosted, so a previous row's value
    /// can't pass for this one's). Hosting has settled the window once already, so the first reading is taken as it is.
    private func settledFit(_ window: UIWindow, _ tab: SlideRibbon.Tab, _ label: String) throws -> OfficeRibbonFit.Fit {
        let tools = SlidesRibbon.groups(tab).joined().count
        var previous: OfficeRibbonFit.Fit?
        for reading in 0...40 {
            if reading > 0 { hosting.settle(window) }
            let probe = OfficeRibbonFitProbe.last
            let now = probe?.measured == tools ? probe?.fit : nil
            if let now, now == previous { return now }
            previous = now
        }
        return try XCTUnwrap(nil as OfficeRibbonFit.Fit?, "\(label): the row's fit settles (last \(String(describing: previous)))")
    }

    /// The fit the screen decides (on what it measured) is the shared case's, at 1280/960/884/600, on every main tab
    /// and on the Shape context tab (a text box is selected).
    func testEachTabFitsAsTheSharedCases() async throws {
        let model = try await hosting.model(textBox: true)
        for width in [1280, 960, 884, 600] {
            for tab in SlideRibbon.tabs(context: .shape) {
                // A fresh window per tab, so the row's fit is decided (and the probe written) anew for each case.
                let state = RibbonTab()
                state.tab = tab
                OfficeRibbonFitProbe.last = nil
                let window = hosting.host(RibbonHost(model: model, state: state), width: CGFloat(width), safeArea: false)
                let expected = try expectedFit(tab, width)
                XCTAssertEqual(try settledFit(window, tab, "\(tab) at \(width)"), expected, "\(tab) at \(width)")
                XCTAssertEqual(hosting.ids(in: window).contains("slides.ribbon.more"), expected.more, "\(tab) at \(width): More")
                window.isHidden = true
                window.rootViewController = nil
            }
        }
    }

    func testTheTabsAreATabBarWithTheContextTabLast() async throws {
        let model = try await hosting.model(textBox: true)
        let state = RibbonTab()
        let window = hosting.host(RibbonHost(model: model, state: state), width: 1280, safeArea: false)
        let strip = try XCTUnwrap(hosting.element("slides.ribbon.tabs", in: window))
        XCTAssertTrue(strip.accessibilityTraits.contains(.tabBar))
        let tabs = try XCTUnwrap(strip.accessibilityElements as? [NSObject])
        XCTAssertEqual(tabs.compactMap(SlidesHosting.identifier), SlideRibbon.tabs(context: .shape).map(\.id))
        XCTAssertEqual(tabs.map(\.accessibilityLabel), ["Home", "Insert", "Design", "Animate", "Slide Show", "Review", "View", "Shape"])
        // S4 critique #10: the strip is Docs' 44 points high, so every tab is a 44-point target.
        for tab in tabs { XCTAssertGreaterThanOrEqual(tab.accessibilityFrame.height, 44 - 0.5, tab.accessibilityLabel ?? "") }
        XCTAssertTrue(tabs[7].accessibilityActivate())
        hosting.settle(window)
        XCTAssertEqual(state.tab, .shape)
        XCTAssertNotNil(hosting.element(SlideRibbon.Tool.fill.id, in: window))
    }

    /// A tapped main tab is never scrolled off-screen: from the strip scrolled to its end (the Shape context tab, German
    /// at 600, where the tabs don't fit), a clipped tab comes wholly into view and a visible one doesn't move.
    /// Android twin: SlidesTabStripTest / SlidesTabStrip.reveal.
    func testATappedTabScrollsWhollyIntoView() async throws {
        let model = try await hosting.model(textBox: true)
        let path = try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj"))
        Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
        let state = RibbonTab()
        state.tab = .shape
        let window = hosting.host(RibbonHost(model: model, state: state), width: 600, safeArea: false)
        hosting.settle(window, turns: 16)
        func frame(_ tab: SlideRibbon.Tab) throws -> CGRect { try XCTUnwrap(hosting.element(tab.id, in: window), "\(tab)").accessibilityFrame }
        // In view means left of Ask Senko's pill, not just in the window: the pill ends the tab row on every tab.
        let pill = try XCTUnwrap(hosting.element("office.ask", in: window), "Ask Senko").accessibilityFrame
        var shown = window.bounds
        shown.size.width = pill.minX
        func wholly(_ tab: SlideRibbon.Tab) throws -> Bool { shown.insetBy(dx: -0.5, dy: -0.5).contains(try frame(tab)) }
        XCTAssertTrue(try wholly(.shape), "the context tab is scrolled into view")
        XCTAssertFalse(try wholly(.home), "the strip is scrolled: Home is clipped (the tabs don't fit at 600 in German)")
        for tab in [SlideRibbon.Tab.home, .view, .insert, .review, .slideShow, .home] {
            let before = try frame(tab)
            let visible = try wholly(tab)
            XCTAssertTrue(try XCTUnwrap(hosting.element(tab.id, in: window)).accessibilityActivate(), "\(tab) taps")
            hosting.settle(window, turns: 16)
            XCTAssertEqual(state.tab, tab)
            XCTAssertTrue(try wholly(tab), "\(tab) is wholly in view after its tap (was at \(before))")
            if visible { XCTAssertEqual(try frame(tab).minX, before.minX, accuracy: 0.5, "\(tab) was visible, so the strip doesn't move") }
        }
        Bundle.main.languageBundle = savedLanguage
    }

    /// The bar's Play is the one that shows; the Slide Show tab keeps the rest.
    func testTheSlideShowTabHasNoPlainPlay() async throws {
        let model = try await hosting.model()
        let state = RibbonTab()
        state.tab = .slideShow
        let window = hosting.host(RibbonHost(model: model, state: state), width: 1100, safeArea: false)
        let ids = hosting.ids(in: window)
        XCTAssertFalse(ids.contains("slides.ribbon.playcurrent"))
        for id in ["playstart", "rehearse", "customshows", "setupshow", "moretools"] {
            XCTAssertTrue(ids.contains("slides.ribbon." + id), "\(id): \(ids.sorted())")
        }
    }

    /// Task 18 #6 / #7 (Android twin: SlidesControlsTest.labelledToolsAndTheAaHeaderFitInLongLanguages): in de, tr, ms,
    /// es and pt-BR every labelled ribbon tool (View, Review and the Shape, Picture, Table and Chart context tabs included) shows its short label whole in the 72-point
    /// button (caption2, two lines, scaled down at most to 0.85): no word wider than 72 and the label within two lines;
    /// and the Format panel's tabs show whole in the segmented control of a 393-point phone (16 each side).
    func testLabelledToolsAndThePanelTabsFitInLongLanguages() throws {
        let large = UITraitCollection(preferredContentSizeCategory: .large)
        let caption = UIFont.preferredFont(forTextStyle: .caption2, compatibleWith: large)
        let smallest = caption.withSize(caption.pointSize * 0.85)
        // UISegmentedControl's own title font.
        let segment = UIFont.systemFont(ofSize: 13, weight: .medium)
        func width(_ text: String, _ font: UIFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
        let contexts: [SlideSelectionFormat.Context] = [.shape, .picture, .table, .chart]
        let tools = Array(Set(contexts.flatMap { SlideRibbon.tabs(context: $0) }.flatMap { SlideRibbon.groups($0).joined() }
            .filter { $0.width == SlideRibbon.labelled })).sorted { $0.rawValue < $1.rawValue }
        let tabSets: [[SlidesFormatTab]] = [[.text, .shape, .arrange], [.picture, .arrange], [.table, .text], [.chart, .arrange]]
        var failures: [String] = []
        for language in ["de", "tr", "ms", "es", "pt-BR"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"), language)
            Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
            for tool in tools {
                let label = SlidesWords.tool(tool).short
                for word in label.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" }) where width(String(word), smallest) > 72 {
                    failures.append("\(language) \(tool.rawValue): \"\(word)\" is \(width(String(word), smallest)) wide")
                }
                let lines = (label as NSString).boundingRect(with: CGSize(width: 72, height: CGFloat.greatestFiniteMagnitude),
                                                              options: .usesLineFragmentOrigin, attributes: [.font: smallest], context: nil).height
                if lines > ceil(smallest.lineHeight * 2) + 1 { failures.append("\(language) \(tool.rawValue): \"\(label)\" needs more than two lines") }
            }
            for set in tabSets {
                for tab in set where width(SlidesWords.phoneTab(tab), segment) > CGFloat(393 - 32) / CGFloat(set.count) - 8 {
                    failures.append("\(language) panel tab \(SlidesWords.phoneTab(tab)) is cut")
                }
            }
        }
        Bundle.main.languageBundle = savedLanguage
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }

    /// Review Focus 5: with nothing selected the text tools are disabled and read Off; the context tab is gone and a
    /// saved context tab shows Home.
    func testNothingSelectedLeavesTheTextToolsOff() async throws {
        let model = try await hosting.model()
        let state = RibbonTab()
        state.tab = .shape
        let window = hosting.host(RibbonHost(model: model, state: state), width: 1280, safeArea: false)
        XCTAssertFalse(hosting.ids(in: window).contains(SlideRibbon.Tab.shape.id))
        let bold = try XCTUnwrap(hosting.element(SlideRibbon.Tool.bold.id, in: window), "Home is shown")
        XCTAssertEqual(bold.accessibilityValue, "Off")
        XCTAssertTrue(bold.accessibilityTraits.contains(.notEnabled))
    }

    /// Review Focus 3: German, Russian and Japanese at 600, and the largest text size at 960: every tab reachable
    /// (the strip scrolls), the selected context tab scrolled into view, the labelled tools never wider than 72,
    /// and the fit is OfficeRibbonFit's on what the screen measured.
    func testLongLabelsAndLargeText() async throws {
        let model = try await hosting.model(textBox: true)
        for language in ["de", "ru", "ja"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
            let state = RibbonTab()
            state.tab = .shape
            let window = hosting.host(RibbonHost(model: model, state: state), width: 600, safeArea: false)
            let shapeTab = try XCTUnwrap(hosting.element(SlideRibbon.Tab.shape.id, in: window), "\(language): the context tab")
            XCTAssertTrue(window.bounds.contains(shapeTab.accessibilityFrame), "\(language): the selected tab is scrolled into view")
            XCTAssertGreaterThan(shapeTab.accessibilityFrame.width, 0, "\(language): the tab has a frame")
            XCTAssertGreaterThan(shapeTab.accessibilityFrame.maxX, window.bounds.midX, "\(language): the last tab is in the right half")
            if language != "ja" {
                // No tab truncates: each button is at least as wide as its title (shared TabStripView: 15-point medium, bold when Bold Text is on).
                let bold = window.traitCollection.legibilityWeight == .bold
                let font = UIFont.systemFont(ofSize: 15, weight: bold ? .bold : .medium)
                let strip = try XCTUnwrap(hosting.element("slides.ribbon.tabs", in: window)?.accessibilityElements as? [NSObject])
                XCTAssertEqual(strip.count, 8)
                for button in strip {
                    let title = try XCTUnwrap(button.accessibilityLabel)
                    let measured = ceil((title as NSString).size(withAttributes: [.font: font]).width)
                    XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, measured, "\(language): \(title) is not truncated")
                }
            }
            var checked = 0
            for tool in SlideRibbon.groups(.shape).joined() where tool.width == SlideRibbon.labelled {
                if let item = hosting.element(tool.id, in: window) {
                    checked += 1
                    XCTAssertEqual(item.accessibilityFrame.width, 72, accuracy: 1, "\(language) \(tool)")
                }
            }
            XCTAssertGreaterThan(checked, 0, "\(language): a labelled tool was checked")
            window.isHidden = true
            window.rootViewController = nil
        }
        Bundle.main.languageBundle = savedLanguage
        let state = RibbonTab()
        OfficeRibbonFitProbe.last = nil
        let window = hosting.host(RibbonHost(model: model, state: state), width: 960, typeSize: .accessibility3, safeArea: false)
        let fit = try settledFit(window, .home, "large text")
        // OfficeRibbonFit on what the screen measured: the shown tools at their drawn widths, the rest (in More) at
        // their widths in the opened More menu.
        func measured() -> [String: Double] {
            var found: [String: Double] = [:]
            for tool in SlideRibbon.groups(.home).joined() {
                if let width = hosting.element(tool.id, in: window).map({ Double($0.accessibilityFrame.width) }), width > 0, width.isFinite {
                    found[tool.id] = width
                }
            }
            return found
        }
        var widths = measured()
        if fit.more {
            XCTAssertTrue(try XCTUnwrap(hosting.element("slides.ribbon.more", in: window)).accessibilityActivate(), "More opens")
            hosting.settle(window, turns: 12)
            widths.merge(measured()) { shown, _ in shown }
        }
        let groups = try SlideRibbon.groups(.home).map { try $0.map { try XCTUnwrap(widths[$0.id], "large text: \($0) measured") } }
        XCTAssertEqual(fit, OfficeRibbonFit.fit(groups, available: 960 - SlideRibbon.rowPadding), "large text: the fit is OfficeRibbonFit's on the measured widths")
        XCTAssertTrue(fit.groups > 0 || fit.items > 0, "large text still shows Home's first controls")
        let font = try XCTUnwrap(hosting.element(SlideRibbon.Tool.font.id, in: window))
        XCTAssertGreaterThan(font.accessibilityFrame.width, 100, "the font field grew with its text")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(hosting.element("slides.ribbon", in: window)).accessibilityFrame.height, 64 + 40, "the 64-point row under the tabs")
    }
}
