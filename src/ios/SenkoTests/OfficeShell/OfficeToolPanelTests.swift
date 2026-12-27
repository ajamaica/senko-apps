import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Office app shell's tool panel and the trailing cluster of its keyboard bar.
@MainActor
final class OfficeToolPanelTests: XCTestCase {
    func testClusterPutsAskFirstThenRailOrder() {
        XCTAssertEqual(OfficeKeyboardCluster.items(dropped: [.redo, .ask]), [.ask, .redo])
        XCTAssertEqual(OfficeKeyboardCluster.items(dropped: [.ask, .redo, .undo]), [.ask, .undo, .redo])
        XCTAssertEqual(OfficeKeyboardCluster.items(dropped: []), [])
    }

    func testBarItemsEndWithHideKeyboard() {
        let items = OfficeKeyboardCluster.barButtonItems(dropped: [.redo, .ask], commands: commands(), hide: {})
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.last?.accessibilityIdentifier, "office.keyboard.hide")
    }

    /// A hardware keyboard on the foldable: an accessory bar, no keyboard frame. Every dropped tool is still reachable.
    func testEveryDroppedToolIsReachableThroughTheBarItems() throws {
        var asked = 0, hidden = 0
        var commands = commands()
        commands.ask = { asked += 1 }
        let items = OfficeKeyboardCluster.barButtonItems(dropped: [.undo, .redo, .ask], commands: commands,
                                                         hide: { hidden += 1 })
        XCTAssertEqual(items.map(\.accessibilityIdentifier),
                       ["office.keyboard.ask", "office.keyboard.undo", "office.keyboard.redo", "office.keyboard.hide"])
        XCTAssertEqual(items.map(\.accessibilityLabel),
                       ["Ask Senko", "Undo", "Redo", "Hide Keyboard"].map { AppLocalized(String.LocalizationValue($0)) })
        XCTAssertTrue(items.allSatisfy { $0.image != nil })

        try XCTUnwrap(items.first?.primaryAction).performWithSender(nil, target: nil)
        XCTAssertEqual(asked, 1)
        try XCTUnwrap(items.last?.primaryAction).performWithSender(nil, target: nil)
        XCTAssertEqual(hidden, 1)
    }

    func testBarItemsFollowCanUndoAndCanRedo() {
        var commands = commands()
        commands.canUndo = false
        let items = OfficeKeyboardCluster.barButtonItems(dropped: [.undo, .redo], commands: commands, hide: {})
        XCTAssertEqual(items.map(\.isEnabled), [false, true, true])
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

    private func commands() -> OfficeShellCommands {
        OfficeShellCommands(close: {}, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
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
