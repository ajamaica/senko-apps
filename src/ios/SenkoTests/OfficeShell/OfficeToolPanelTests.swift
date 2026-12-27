import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Office app shell's tool panel and the trailing cluster of its keyboard bar.
@MainActor
final class OfficeToolPanelTests: XCTestCase {
    func testClusterPutsAskFirstThenRailOrder() {
        XCTAssertEqual(ShellKeyboardCluster.items(dropped: [.redo, .ask]), [.ask, .redo])
        XCTAssertEqual(ShellKeyboardCluster.items(dropped: [.ask, .redo, .undo]), [.ask, .undo, .redo])
        XCTAssertEqual(ShellKeyboardCluster.items(dropped: []), [])
    }

    func testTheClusterEndsWithHideKeyboard() {
        let view = ShellKeyboardClusterView(dropped: [.redo, .ask], commands: commands(), ids: .office, hide: {})
        XCTAssertEqual(view.buttons.count, 3)
        XCTAssertEqual(view.buttons.last?.accessibilityIdentifier, "office.keyboard.hide")
    }

    /// Every dropped tool is still reachable in a UIKit bar, with its name, a glyph and a whole target.
    func testEveryDroppedToolIsReachableThroughTheCluster() throws {
        var asked = 0, hidden = 0
        var commands = commands()
        commands.ask = { asked += 1 }
        let view = ShellKeyboardClusterView(dropped: [.undo, .redo, .ask], commands: commands, ids: .office, hide: { hidden += 1 })
        view.layoutIfNeeded()
        XCTAssertEqual(view.buttons.map(\.accessibilityIdentifier),
                       ["office.keyboard.ask", "office.keyboard.undo", "office.keyboard.redo", "office.keyboard.hide"])
        let names = ["Ask Senko", "Undo", "Redo", "Hide Keyboard"].map { AppLocalized(String.LocalizationValue($0)) }
        XCTAssertEqual(view.buttons.map(\.accessibilityLabel), names)
        XCTAssertEqual(view.buttons.map(\.largeContentTitle), names)
        XCTAssertTrue(view.buttons.allSatisfy { $0.configuration?.image != nil && $0.bounds.size == CGSize(width: 44, height: 44) })

        view.buttons.first?.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(asked, 1)
        view.buttons.last?.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(hidden, 1)
    }

    func testTheClusterFollowsCanUndoAndCanRedo() {
        var commands = commands()
        commands.canUndo = false
        let view = ShellKeyboardClusterView(dropped: [.undo, .redo], commands: commands, ids: .office, hide: {})
        XCTAssertEqual(view.buttons.map(\.isEnabled), [false, true, true])
    }

    /// The SwiftUI bar (Sheets): 60 tall, the dropped tools and Hide keyboard at its end.
    func testKeyboardBarShowsTheClusterAtSixtyTall() throws {
        try exposeAccessibility()
        var asked = 0
        var commands = commands()
        commands.ask = { asked += 1 }
        commands.canRedo = false
        let bar = OfficeKeyboardBar(dropped: [.redo, .ask], commands: commands, hide: {}) { EmptyView() }
        XCTAssertEqual(UIHostingController(rootView: bar).sizeThatFits(in: CGSize(width: 390, height: 500)).height, 60)

        let window = host(bar)
        let ask = try XCTUnwrap(element("office.keyboard.ask", in: window))
        let redo = try XCTUnwrap(element("office.keyboard.redo", in: window))
        let hide = try XCTUnwrap(element("office.keyboard.hide", in: window))
        XCTAssertNil(element("office.keyboard.undo", in: window))
        XCTAssertTrue(redo.accessibilityTraits.contains(.notEnabled))
        XCTAssertLessThan(ask.accessibilityFrame.minX, redo.accessibilityFrame.minX)
        XCTAssertLessThan(redo.accessibilityFrame.minX, hide.accessibilityFrame.minX)
        for button in [ask, redo, hide] {
            XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, 44)
            XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 44)
        }
        XCTAssertTrue(ask.accessibilityActivate())
        XCTAssertEqual(asked, 1)
    }

    func testPanelShowsTheGroupsAndCloseClearsTheSelection() throws {
        try exposeAccessibility()
        let log = Log()
        let window = host(Presenter(log: log))
        let segments = try XCTUnwrap(segmentedControl(in: window))
        XCTAssertEqual(segments.numberOfSegments, 4)
        XCTAssertEqual(segments.selectedSegmentIndex, 0)
        XCTAssertEqual(log.bodies.last, "format")
        XCTAssertNil(element("office.keyboard.undo", in: window))

        let close = try XCTUnwrap(element("office.panel.close", in: window))
        XCTAssertTrue(close.accessibilityActivate())
        settle(window)
        XCTAssertEqual(log.selection, [nil])
    }

    /// Every group name is whole in the header in every language, on a phone and on Duo's outer display (382 beside the
    /// rail): the names fit across, or the row scrolls.
    func testTheGroupNamesAreWholeInEveryLanguage() async throws {
        let hosting = try await sceneHosting()
        var scrolls: [String] = []
        for code in Set(Bundle.main.localizations).sorted() where code != "Base" {
            for (app, groups) in [("Docs", OfficeEditorModel.shellGroups), ("Sheets", SheetsDocumentModel.shellGroups)] {
                for width in [382.0, 390] {
                    let window = hosting.host(OfficeToolPanel(groups: groups, selection: .constant(groups[0].id)) { _ in EmptyView() }
                        .environment(\.locale, Locale(identifier: code)), width: width, safeArea: false)
                    try await fit(window)
                    let control = try XCTUnwrap(segmentedControl(in: window))
                    if code == "de", app == "Docs" { XCTAssertEqual(control.titleForSegment(at: 2), "Formatvorlagen", "the language is set") }
                    let scroll = try assertWholeNames(control, "\(code) \(app) \(width)")
                    if let scroll, scroll.contentSize.width > scroll.bounds.width + 1 { scrolls.append("\(code) \(app) \(width)") }
                    window.isHidden = true
                }
            }
        }
        print("GROUP NAMES SCROLL:", scrolls)
    }

    /// Names too long for the row: it scrolls, to the group that is open.
    func testNamesTooLongForTheRowScroll() async throws {
        let hosting = try await sceneHosting()
        let groups = ["Formatvorlagen", "Überarbeitungen", "Seitenlayoutvorlagen", "Inhaltsverzeichnisse"].map {
            OfficeToolGroup(id: $0, title: LocalizedStringKey($0), symbol: "plus")
        }
        let window = hosting.host(OfficeToolPanel(groups: groups, selection: .constant(groups[3].id)) { _ in EmptyView() }, width: 390, safeArea: false)
        try await fit(window)
        let control = try XCTUnwrap(segmentedControl(in: window))
        let scroll = try XCTUnwrap(try assertWholeNames(control, "long"))
        XCTAssertGreaterThan(scroll.contentSize.width, scroll.bounds.width)
        XCTAssertEqual(scroll.contentOffset.x, scroll.contentSize.width - scroll.bounds.width, accuracy: 1, "the open group is in view")
    }

    /// Windows in the test host's scene: SwiftUI draws no later change in a window without one.
    private func sceneHosting() async throws -> SlidesHosting {
        let hosting = SlidesHosting()
        try await hosting.waitForScene()
        addTeardownBlock { @MainActor in await hosting.tearDown() }
        return hosting
    }

    /// The segments take their names' widths a moment after the first layout.
    private func fit(_ window: UIWindow) async throws {
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(20))
            window.layoutIfNeeded()
        }
    }

    /// The scroll view the control is in, if any.
    @discardableResult
    private func assertWholeNames(_ control: UISegmentedControl, _ what: String) throws -> UIScrollView? {
        func labels(_ view: UIView) -> [UILabel] { (view as? UILabel).map { [$0] } ?? view.subviews.flatMap(labels) }
        let names = labels(control)
        XCTAssertEqual(names.count, 4, what)
        for name in names {
            XCTAssertGreaterThanOrEqual(name.bounds.width + 0.5, name.intrinsicContentSize.width, "\(what): \(name.text ?? "")")
        }
        return sequence(first: control as UIView, next: \.superview).lazy.compactMap { $0 as? UIScrollView }.first
    }

    private final class Log {
        var bodies: [String] = []
        var selection: [String?] = []
    }

    private struct Presenter: View {
        let log: Log
        @State private var selection: String? = "format"
        private let groups = [OfficeToolGroup(id: "format", title: "Format", symbol: "textformat"),
                              OfficeToolGroup(id: "insert", title: "Insert", symbol: "plus"),
                              OfficeToolGroup(id: "design", title: "Design", symbol: "paintpalette"),
                              OfficeToolGroup(id: "animate", title: "Animate", symbol: "wand.and.rays")]

        var body: some View {
            OfficeToolPanel(groups: groups, selection: $selection) { id in
                Color.clear.onAppear { log.bodies.append(id) }
            }
            .onChange(of: selection) { _, new in log.selection.append(new) }
        }
    }

    private func commands() -> ShellCommands {
        ShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
    }

    private func host<V: View>(_ view: V) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        addTeardownBlock { @MainActor in window.isHidden = true }
        settle(window)
        return window
    }

    private func settle(_ window: UIWindow) {
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    }

    private func segmentedControl(in view: UIView) -> UISegmentedControl? {
        (view as? UISegmentedControl) ?? view.subviews.lazy.compactMap { self.segmentedControl(in: $0) }.first
    }

    /// Hosted unit tests expose no accessibility nodes without this (as `StyleComponentTests`; tests only).
    private func exposeAccessibility() throws {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
              let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else {
            throw XCTSkip("accessibility automation symbols are not available")
        }
        let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
        let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        let previous = enabled()
        enable(1)
        addTeardownBlock { enable(previous); dlclose(handle) }
    }

    /// The accessibility element with `identifier` under `root`.
    private func element(_ identifier: String, in root: NSObject) -> NSObject? {
        if root.responds(to: Selector(("accessibilityIdentifier"))),
           root.value(forKey: "accessibilityIdentifier") as? String == identifier, root.isAccessibilityElement {
            return root
        }
        var children: [Any] = (root as? UIView)?.subviews ?? []
        children += root.accessibilityElements ?? []
        let count = root.accessibilityElementCount()
        if count != NSNotFound { children += (0..<count).compactMap { root.accessibilityElement(at: $0) } }
        return children.lazy.compactMap { ($0 as? NSObject).flatMap { self.element(identifier, in: $0) } }.first
    }
}
