import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The ribbon's tab, held outside the view so the test can choose it.
@MainActor @Observable private final class RibbonTabState {
    /// Table first, so each tab of the walk (Home first) is a change the ribbon lays out and probes anew.
    var tab = OfficeRibbon.Tab.table
}

private struct LocalizedRibbonHost: View {
    let model: OfficeEditorModel
    @Bindable var state: RibbonTabState
    let textSize: DynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            OfficeRibbon(model: model, tab: $state.tab)
            Spacer(minLength: 0)
        }
        .dynamicTypeSize(textSize)
    }
}

/// Task 6 fix round 1 (I1, M1): the ribbon measured as drawn, in every language, on the
/// WordCraft editor. VoiceOver labels are never cut, so this reads the views' frames and the
/// titles' own sizes. The in-app language is switched the way Settings › Language does
/// (`Bundle.main.languageBundle`), and put back afterwards.
@MainActor
final class OfficeLocalizedLayoutTests: XCTestCase {
    private var root: URL!
    private var store: DocumentStore!
    private var savedLanguage: Bundle?
    private var restoreAccessibility: (() -> Void)?

    override func setUp() async throws {
        restoreAccessibility = try exposeHostedAccessibility()
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        store = DocumentStore(root: root)
        savedLanguage = Bundle.main.languageBundle
    }

    override func tearDown() async throws {
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        windows = []
        restoreAccessibility?()
        restoreAccessibility = nil
        Bundle.main.languageBundle = savedLanguage
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private var windows: [UIWindow] = []

    private func language(_ code: String) throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: code, ofType: "lproj"), "no \(code).lproj")
        Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
    }

    /// The page view's narrowest window: a Letter page at the minimum zoom 0.75 (plan ruling 2).
    static let narrowestPage: CGFloat = 668

    /// Turns the run loop until `condition` holds or `timeout` passes (fix round 1, F8: no fixed waits in the
    /// walks); true when it held.
    @discardableResult
    /// Waits by sleeping, so the main queue (SwiftUI's and UIKit's posted work) runs between checks: an async test
    /// runs on it, and a nested run loop can't drain it.
    private func wait(_ window: UIWindow, timeout: TimeInterval = 5, until condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            window.layoutIfNeeded()
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        window.layoutIfNeeded()
        return condition()
    }

    /// Worded items (their label is a word, so the probe must have measured it).
    private static let worded = ["office.format.font", "office.format.size", "office.insert.", "office.format.style.", "office.ribbon.table."]

    private static func identifier(_ object: NSObject) -> String? {
        object.responds(to: Selector(("accessibilityIdentifier"))) ? object.value(forKey: "accessibilityIdentifier") as? String : nil
    }

    /// Every accessibility element under `object` (views and SwiftUI's nodes), presented popovers included.
    private func elements(in object: NSObject) -> [NSObject] {
        var found: [NSObject] = []
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 60 else { return }
            found.append(object)
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let child = child as? NSObject { walk(child, depth + 1) } }
        }
        walk(object, 0)
        return found
    }

    private func element(_ id: String, in object: NSObject) -> NSObject? {
        elements(in: object).first { Self.identifier($0) == id }
    }

    /// A document with a table, its ribbon hosted `width` wide, and WordCraft's caret in a cell, so all four
    /// tabs (Table included) show.
    private func ribbonInACell(width: CGFloat, textSize: DynamicTypeSize) async throws -> (UIWindow, RibbonTabState) {
        let model = try await WordCraftTestEditor.open("Before\n\n| A | B |\n|---|---|\n| C | D |\n\nAfter", store: store)
        let canvas = try XCTUnwrap(model.wordcraft)
        canvas.select(anchor: DocsPos(path: [1, 0, 0, 0], off: 1), focus: DocsPos(path: [1, 0, 0, 0], off: 1))
        await canvas.idle()
        let state = RibbonTabState()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 834))
        window.rootViewController = UIHostingController(rootView: LocalizedRibbonHost(model: model, state: state, textSize: textSize))
        window.makeKeyAndVisible()
        windows.append(window)
        _ = await wait(window) { element("office.ribbon.tab.table", in: window) != nil }
        XCTAssertTrue(model.tableTabAvailable, "the caret is in a table")
        return (window, state)
    }

    /// The probed labels among `ids`: each drawn on one line at its own size, inside `bounds`.
    private func labelProblems(_ ids: [String], inside bounds: CGRect, _ name: String) -> [String] {
        ids.compactMap { id in
            guard let label = OfficeRibbonLabelProbe.labels[id] else { return nil }
            var found: [String] = []
            if label.drawn.width + 0.5 < label.natural.width {
                found.append("\"\(label.text)\" drawn \(label.drawn.width) of its \(label.natural.width)")
            }
            if label.drawn.height > label.natural.height * 1.5 { found.append("\"\(label.text)\" takes two lines") }
            if !bounds.insetBy(dx: -0.5, dy: -0.5).contains(label.drawn) {
                found.append("\"\(label.text)\" at \(label.drawn) outside \(bounds)")
            }
            return found.isEmpty ? nil : "\(name) \(id): " + found.joined(separator: "; ")
        }
    }

    /// Problems with the ribbon in `locale` on each tab (Review Focus 4): an item outside the ribbon, a
    /// label cut, scaled or on two lines (by its own drawn size), a tab label cut, or an item in neither
    /// the row nor More.
    private func ribbonProblems(_ locale: String, width: CGFloat, textSize: DynamicTypeSize) async throws -> [String] {
        try language(locale)
        OfficeRibbonLabelProbe.labels = [:]
        let (window, state) = try await ribbonInACell(width: width, textSize: textSize)
        var found: [String] = []
        // Every tab but the two that show only with their subject: the contextual one (a chart, a header) and View
        // (Reading View, Outline).
        for tab in OfficeRibbon.Tab.allCases where ![.context, .view].contains(tab) {
            let name = "\(locale) \(tab.id)"
            OfficeRibbonLabelProbe.labels = [:]
            state.tab = tab
            let model = try XCTUnwrap((window.rootViewController as? UIHostingController<LocalizedRibbonHost>)?.rootView.model)
            let all = OfficeFormatControls.groups(tab, model: model).joined().map(OfficeFormatControls.identifier)
            // The tab is chosen and laid out: it is selected, and its row's worded labels are measured.
            let laidOut = await wait(window) {
                (element("office.ribbon.tab.\(tab.id)", in: window)?.accessibilityTraits.contains(.selected) ?? false)
                    && all.filter { element($0, in: window) != nil && Self.worded.contains(where: $0.hasPrefix) }
                        .allSatisfy { OfficeRibbonLabelProbe.labels[$0] != nil }
            }
            if !laidOut { found.append("\(name): the tab wasn't laid out within 5 s") }
            let ribbon = try XCTUnwrap(element("office.ribbon", in: window), name).accessibilityFrame

            // The tab strip: every tab inside the ribbon, its title on one line at its own size.
            let strip = try XCTUnwrap(element("office.ribbon.tabs", in: window) as? UIView, name)
            let tabs = (strip.accessibilityElements as? [UIButton]) ?? []
            XCTAssertEqual(tabs.count, 6, "\(name): Home, Insert, Styles, Layout, Review and Table")
            for button in tabs {
                let frame = button.convert(button.bounds, to: window)
                guard let title = button.titleLabel, let text = title.attributedText else {
                    found.append("\(name) \(button.accessibilityIdentifier ?? "?"): no title")
                    continue
                }
                let needed = text.size()
                // The tabs scroll: the chosen one is brought into the ribbon.
                if button.accessibilityIdentifier == "office.ribbon.tab.\(tab.id)", !ribbon.insetBy(dx: -0.5, dy: -0.5).contains(frame) {
                    found.append("\(name) \(button.accessibilityIdentifier ?? "?"): tab \(frame) outside \(ribbon)")
                }
                if needed.width > title.bounds.width + 0.5 || title.bounds.height > needed.height * 1.5 {
                    found.append("\(name) \(button.accessibilityIdentifier ?? "?"): \"\(text.string)\" needs \(needed) in \(title.bounds.size)")
                }
            }

            // The row: every item inside the ribbon, its label whole.
            let row = all.filter { element($0, in: window) != nil }
            for id in row {
                let frame = try XCTUnwrap(element(id, in: window)).accessibilityFrame
                if !ribbon.insetBy(dx: -0.5, dy: -0.5).contains(frame) { found.append("\(name) \(id): \(frame) outside \(ribbon)") }
            }
            found += labelProblems(row, inside: ribbon, name)
            // Every item that draws a word is measured (the probe sees it), so none is skipped.
            for id in row where Self.worded.contains(where: id.hasPrefix) && OfficeRibbonLabelProbe.labels[id] == nil {
                found.append("\(name) \(id): its label wasn't measured")
            }

            // More: the rest, whole, inside its popover.
            var inMore: [String] = []
            if let more = element("office.ribbon.more", in: window) {
                if !ribbon.insetBy(dx: -0.5, dy: -0.5).contains(more.accessibilityFrame) { found.append("\(name): More outside the ribbon") }
                OfficeRibbonLabelProbe.labels = [:]
                XCTAssertTrue(more.accessibilityActivate(), "\(name): More opens")
                // More is open and its worded labels are measured.
                _ = await wait(window) {
                    guard let menu = element("office.ribbon.moreMenu", in: window) else { return false }
                    let ids = Set(elements(in: menu).compactMap(Self.identifier))
                    return all.filter { ids.contains($0) && Self.worded.contains(where: $0.hasPrefix) }
                        .allSatisfy { OfficeRibbonLabelProbe.labels[$0] != nil }
                }
                let menu = try XCTUnwrap(element("office.ribbon.moreMenu", in: window), "\(name): More's menu")
                let ids = Set(elements(in: menu).compactMap(Self.identifier))
                inMore = all.filter(ids.contains)
                // F3: a worded item in More that the probe never measured fails, as in the row.
                for id in inMore where Self.worded.contains(where: id.hasPrefix) && OfficeRibbonLabelProbe.labels[id] == nil {
                    found.append("\(name) More \(id): its label wasn't measured")
                }
                let bounds = menu.accessibilityFrame
                for id in inMore {
                    let item = try XCTUnwrap(element(id, in: menu))
                    // VoiceOver names every item of More (the German and Russian audits found two that it didn't).
                    if (item.accessibilityLabel ?? "").isEmpty { found.append("\(name) \(id): no label in More") }
                    let frame = item.accessibilityFrame
                    if !bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame) { found.append("\(name) \(id): \(frame) outside More's \(bounds)") }
                }
                // The popover is its own window: its labels are drawn in its coordinates.
                found += labelProblems(inMore, inside: .infinite, "\(name) More")
                window.rootViewController?.dismiss(animated: false)
                // A dismissal asked for while the popover is still presenting is dropped: ask again until it goes.
                let closed = await wait(window, timeout: 10) {
                    if element("office.ribbon.moreMenu", in: window) == nil { return true }
                    if let shown = window.rootViewController?.presentedViewController, !shown.isBeingPresented, !shown.isBeingDismissed {
                        shown.dismiss(animated: false)
                    }
                    return false
                }
                if !closed { found.append("\(name): More didn't close within 10 s") }
            }
            if Set(row).intersection(inMore).isEmpty == false { found.append("\(name): \(Set(row).intersection(inMore)) both in the row and More") }
            let missing = Set(all).subtracting(row).subtracting(inMore)
            if !missing.isEmpty { found.append("\(name): \(missing.sorted()) in neither the row nor More") }
        }
        window.isHidden = true
        return found
    }

    /// Review Focus 4: at 668 pt, in English and the 16 languages, every tab's controls are in the
    /// row or More, none cut, and the tab labels readable.
    func testTheRibbonFitsInEveryLanguageAtTheNarrowestPageWidth() async throws {
        var found: [String] = []
        for locale in ["en"] + OfficeLocalizationTests.locales {
            found += try await ribbonProblems(locale, width: Self.narrowestPage, textSize: .large)
        }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }

    /// The same in German and Russian at a larger text size: the ribbon's labels follow Dynamic Type
    /// (the page doesn't).
    func testTheRibbonFitsInGermanAndRussianAtALargerTextSize() async throws {
        var found: [String] = []
        for locale in ["de", "ru"] {
            found += try await ribbonProblems(locale, width: Self.narrowestPage, textSize: .accessibility1)
        }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }

    /// The page view's new strings are translated (none falls back to the English): the ribbon's tabs
    /// and More, the shortcut titles of the ⌘-hold overlay, and the right-click menus' Office sections.
    /// German and Russian share no word with these English titles.
    func testThePageViewStringsAreTranslated() throws {
        let englishPath = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let englishBundle = try XCTUnwrap(Bundle(path: englishPath))
        func english(_ key: String) -> String { englishBundle.localizedString(forKey: key, value: nil, table: nil) }
        let keys = ["Home (Format tab)", "Insert", "Styles", "Table", "More", "Expanded", "Collapsed",
                    "Cut", "Copy", "Alt Text", "Replace", "Delete"]
        var found: [String] = []
        for locale in ["de", "ru"] {
            try language(locale)
            var shown: [(String, String)] = keys.map { (english($0), AppLocalized(String.LocalizationValue($0))) }
            shown += OfficeShortcuts.all.filter { !$0.native }.map { shortcut in
                (english(shortcut.title), OfficeKeyCommands.title(shortcut.command))
            }
            let tableTitles = ["Insert Row Above", "Insert Row Below", "Insert Column Left", "Insert Column Right",
                               "Delete Row", "Delete Column", "Delete Table"]
            shown += zip(OfficeEditorModel.TableCommand.allCases, tableTitles).map { (english($1), $0.title) }
            for (source, text) in shown where text == source { found.append("\(locale): \"\(text)\" is the English") }
        }
        XCTAssertTrue(found.isEmpty, found.joined(separator: "\n"))
    }
}
