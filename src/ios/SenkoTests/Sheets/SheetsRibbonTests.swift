import SwiftUI
import UIKit
import XCTest
@testable import Senko

private struct HeldRibbonAutosave: DocAutosaveScheduler {
    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork { Held() }
    private struct Held: DocScheduledWork { func cancel() {} }
}

/// The ribbon's tab, held outside the view so a test can read and set it.
@MainActor @Observable private final class SheetsRibbonTab {
    var tab = SheetRibbon.Tab.home
}

private struct SheetsRibbonHost: View {
    let model: SheetsDocumentModel
    @Bindable var state: SheetsRibbonTab

    var body: some View {
        VStack(spacing: 0) {
            SheetsRibbon(model: model, tab: $state.tab, onDeleteSheet: {})
            Spacer(minLength: 0)
        }
    }
}

/// R3 Part 2 (R3d): the Sheets ribbon hosted in windows of an iPad's widths: every control drawn at its
/// declared width, each tab in one row at 960 points (and on the iPad's full width), More below that,
/// the tabs a tab bar, and every control labelled. Android mirror: SheetsRibbonFitTest.kt.
@MainActor
final class SheetsRibbonTests: XCTestCase {
    private var root: URL!
    private var windows: [UIWindow] = []
    private var restoreAccessibility: (() -> Void)?

    override func setUp() async throws {
        try requireEnglishStrings()
        // Hosted unit tests don't start XCUITest's accessibility automation; without it SwiftUI exposes no
        // accessibility nodes (a private API, tests only).
        let simulatorRoot = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        let handle = try XCTUnwrap(dlopen(simulatorRoot + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL))
        guard let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else {
            dlclose(handle)
            throw XCTSkip("Accessibility automation functions are unavailable")
        }
        let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
        let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        let previous = enabled()
        enable(1)
        restoreAccessibility = { enable(previous); dlclose(handle) }
        root = try OfficeFixtures.temporaryDirectory().appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.isHidden = true
        }
        windows = []
        restoreAccessibility?()
        restoreAccessibility = nil
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }

    private func model() async throws -> SheetsDocumentModel {
        let url = try DocumentStore(root: root).create(title: "Book", template: try await OfficeDocumentsModel.blankWorkbook(), extension: "xlsx")
        return try await SheetsDocumentModel.open(url, scheduler: HeldRibbonAutosave())
    }

    /// Hosts the ribbon in a window of `width` attached to the test host's active window scene. A bare
    /// `UIWindow(frame:)` has no scene: run first in a fresh process (alone or in a subset), SwiftUI then
    /// builds no accessibility tree for it, so labels come back nil. Waits until the tab strip is labelled.
    private func host(_ model: SheetsDocumentModel, _ state: SheetsRibbonTab, width: CGFloat) async throws -> UIWindow {
        var connectedScene: UIWindowScene?
        for attempt in 0..<100 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            connectedScene = scenes.first { $0.activationState == .foregroundActive && $0.windows.contains(where: \.isKeyWindow) }
                ?? scenes.first { $0.activationState == .foregroundActive }
                // A system alert or a simulator that isn't drawing leaves the scene inactive; windows still host there.
                ?? (attempt >= 20 ? scenes.first { $0.activationState == .foregroundInactive } : nil)
            if connectedScene != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let scene = try XCTUnwrap(connectedScene, "the test host's window scene connects")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 700)
        window.rootViewController = UIHostingController(rootView: SheetsRibbonHost(model: model, state: state))
        window.makeKeyAndVisible()
        windows.append(window)
        let labelled = try await wait(window) {
            let tabs = (self.element("sheets.ribbon.tabs", in: window)?.accessibilityElements as? [NSObject]) ?? []
            return tabs.count == SheetRibbon.Tab.allCases.count && tabs.allSatisfy { !($0.accessibilityLabel ?? "").isEmpty }
        }
        XCTAssertTrue(labelled, "the ribbon's tabs are labelled at \(width)")
        XCTAssertEqual(window.bounds.width, width, "the host keeps the requested width")
        return window
    }

    /// Runs the main run loop until `condition` holds (or `timeout` passes), so SwiftUI can finish its updates.
    @discardableResult
    private func wait(_ window: UIWindow, timeout: TimeInterval = 10, until condition: () -> Bool) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            window.layoutIfNeeded()
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(20))
        }
        window.layoutIfNeeded()
        return condition()
    }

    /// Settles a change (another tab, More) until `ready` holds: every expected control is there and labelled.
    private func settle(_ window: UIWindow, until ready: @escaping () -> Bool = { true }) async throws {
        try await wait(window, until: ready)
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(50))
            window.layoutIfNeeded()
        }
    }

    /// Every control of `tab`'s row is present and labelled, or More is there.
    private func rowReady(_ tab: SheetRibbon.Tab, in window: UIWindow, more: Bool = false) -> Bool {
        let all = elements(in: window)
        func labelled(_ id: String) -> Bool {
            all.contains { Self.identifier($0) == id && !($0.accessibilityLabel ?? "").isEmpty }
        }
        if more { return labelled("sheets.ribbon.more") }
        return SheetRibbon.groups(tab).joined().allSatisfy { labelled($0.id) }
    }

    private static func identifier(_ object: NSObject) -> String? {
        object.responds(to: Selector(("accessibilityIdentifier"))) ? object.value(forKey: "accessibilityIdentifier") as? String : nil
    }

    private func elements(in window: UIWindow) -> [NSObject] {
        var found: [NSObject] = []
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 60 else { return }
            found.append(object)
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let child = child as? NSObject { walk(child, depth + 1) } }
        }
        walk(window, 0)
        return found
    }

    private func element(_ id: String, in window: UIWindow) -> NSObject? {
        elements(in: window).first { Self.identifier($0) == id }
    }

    private func ids(in window: UIWindow) -> Set<String> { Set(elements(in: window).compactMap(Self.identifier)) }

    /// Every tab shows all its groups, with no More, at the iPad's widths down to 960; each control is
    /// drawn at its declared width (the fields at least theirs), labelled, in one row.
    func testEveryTabFitsInOneRowAtTheIPadsWidths() async throws {
        let model = try await model()
        let state = SheetsRibbonTab()
        for width in [1376.0, 1032, 960] as [CGFloat] {
            let window = try await host(model, state, width: width)
            for tab in SheetRibbon.Tab.allCases {
                state.tab = tab
                try await settle(window) { self.rowReady(tab, in: window) }
                let found = ids(in: window)
                XCTAssertFalse(found.contains("sheets.ribbon.more"), "\(tab) at \(width): no More")
                var rows: [CGFloat] = []
                for tool in SheetRibbon.groups(tab).joined() {
                    guard let item = element(tool.id, in: window) else {
                        XCTFail("\(tab) at \(width): no \(tool.id)")
                        continue
                    }
                    XCTAssertFalse((item.accessibilityLabel ?? "").isEmpty, "\(tool.id) has a label")
                    let drawn = item.accessibilityFrame.width
                    if tool == .font || tool == .size {
                        XCTAssertGreaterThanOrEqual(drawn, CGFloat(tool.width) - 0.5, "\(tool.id) is at least its minimum")
                    } else {
                        XCTAssertEqual(drawn, CGFloat(tool.width), accuracy: 1, "\(tool.id) is drawn at its declared width")
                    }
                    rows.append(item.accessibilityFrame.midY)
                }
                if let first = rows.first { XCTAssertTrue(rows.allSatisfy { abs($0 - first) < 2 }, "\(tab) at \(width): one row") }
                let fit = OfficeRibbonFitProbe.last
                XCTAssertEqual(fit?.fit.more, false, "\(tab) at \(width)")
            }
            window.isHidden = true
        }
    }

    /// Below the row's width, groups go into More from the end (a narrow window, Split View).
    func testANarrowWindowMovesTrailingGroupsToMore() async throws {
        let model = try await model()
        let state = SheetsRibbonTab()
        let window = try await host(model, state, width: 694)
        try await settle(window) { self.rowReady(.home, in: window, more: true) }
        let found = ids(in: window)
        XCTAssertTrue(found.contains("sheets.ribbon.more"), "Home doesn't fit at 694")
        XCTAssertTrue(found.contains(SheetRibbon.Tool.cut.id), "Clipboard stays")
        XCTAssertFalse(found.contains(SheetRibbon.Tool.numberFormat.id), "Number moves into More")
        let expected = OfficeRibbonFit.fit(SheetRibbon.widths(.home), available: 694 - SheetRibbon.rowPadding)
        XCTAssertEqual(OfficeRibbonFitProbe.last?.fit, expected, "the screen decides as OfficeRibbonFit does on the declared widths")
        let more = try XCTUnwrap(element("sheets.ribbon.more", in: window))
        XCTAssertEqual(more.accessibilityValue, "Collapsed")
        XCTAssertTrue(more.accessibilityActivate())
        try await settle(window) { self.ids(in: window).contains(SheetRibbon.Tool.numberFormat.id) }
        XCTAssertTrue(ids(in: window).contains(SheetRibbon.Tool.numberFormat.id), "Number is in More")
        // Data (706 points since R5's Series…) no longer fits at this width either: its Clear group moves.
        XCTAssertTrue(OfficeRibbonFit.fit(SheetRibbon.widths(.data), available: 694 - SheetRibbon.rowPadding).more)
        state.tab = .data
        try await settle(window) {
            self.rowReady(.data, in: window, more: true) && self.ids(in: window).contains(SheetRibbon.Tool.fillSeries.id)
        }
        XCTAssertTrue(ids(in: window).contains("sheets.ribbon.more"))
        XCTAssertFalse(ids(in: window).contains(SheetRibbon.Tool.clearAll.id), "Clear is in More")
        XCTAssertTrue(ids(in: window).contains(SheetRibbon.Tool.fillSeries.id), "Fill › Series… stays in the row")
    }

    /// The tabs are a tab bar ("Data, tab, 3 of 3"); a tab chooses its row.
    func testTheTabsAreATabBar() async throws {
        let model = try await model()
        let state = SheetsRibbonTab()
        let window = try await host(model, state, width: 1032)
        let strip = try XCTUnwrap(element("sheets.ribbon.tabs", in: window))
        XCTAssertTrue(strip.accessibilityTraits.contains(.tabBar))
        let tabs = try XCTUnwrap(strip.accessibilityElements as? [NSObject])
        XCTAssertEqual(tabs.compactMap(Self.identifier), ["sheets.ribbon.tab.home", "sheets.ribbon.tab.cells", "sheets.ribbon.tab.data", "sheets.ribbon.tab.analyze"])
        XCTAssertEqual(tabs.map(\.accessibilityLabel), ["Home", "Cells", "Data", "Analyze"])
        XCTAssertEqual(tabs.map { $0.accessibilityTraits.contains(.selected) }, [true, false, false, false])
        XCTAssertTrue(tabs[2].accessibilityActivate())
        try await settle(window) { self.rowReady(.data, in: window) }
        XCTAssertEqual(state.tab, .data)
        XCTAssertTrue(ids(in: window).contains(SheetRibbon.Tool.sortAscending.id))
        XCTAssertFalse(ids(in: window).contains(SheetRibbon.Tool.bold.id))
        XCTAssertEqual(element(SheetRibbon.Tool.sortAscending.id, in: window)?.accessibilityLabel, "Sort Ascending", "the full name")
        // The Number menu reads its category.
        state.tab = .home
        try await settle(window) { self.rowReady(.home, in: window) }
        XCTAssertEqual(element(SheetRibbon.Tool.numberFormat.id, in: window)?.accessibilityLabel, "Number Format")
        XCTAssertEqual(element(SheetRibbon.Tool.numberFormat.id, in: window)?.accessibilityValue, "General")
        XCTAssertEqual(element(SheetRibbon.Tool.bold.id, in: window)?.accessibilityValue, "Off")
    }
}
