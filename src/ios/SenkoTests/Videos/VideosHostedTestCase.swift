import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Videos editor in a window of a test's own size, and what a test does there: tap, type, scroll and resize.
@MainActor
class VideosHostedTestCase: XCTestCase {
    var hosting: SlidesHosting?

    override func setUp() async throws { try requireEnglishStrings() }

    override func tearDown() async throws {
        await hosting?.tearDown()
        for key in ["debug.hingePosture", "videosDebugKeyboardHeight", "videosUITestOpen"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    static let phone = CGSize(width: 390, height: 844), wide = CGSize(width: 1000, height: 1100)
    static let sideways = CGSize(width: 844, height: 390)
    /// The Duo's inner display, whose posture `host` sets half open.
    static let inner = CGSize(width: 951, height: 669)

    func actions(show: @escaping (VideoPanel) -> Void = { _ in }, choose: @escaping (String) -> Void = { _ in },
                         history: @escaping () -> Void = {}, delete: @escaping () -> Void = {}) -> VideosShellActions {
        VideosShellActions(show: show, choose: choose, history: history, delete: delete)
    }

    func command(_ id: String, in model: VideosModel) async throws -> VideoCommand {
        try await wait { !model.commands.isEmpty }
        return try XCTUnwrap(model.commands.first { $0.id == id })
    }

    /// The editor in a window with no insets of its own, whatever the device has.
    func host(_ model: VideosModel, size: CGSize = phone, typeSize: DynamicTypeSize = .large,
              direction: LayoutDirection = .leftToRight) async throws -> (SlidesHosting, UIWindow) {
        UserDefaults.standard.set("partiallyOpen", forKey: "debug.hingePosture")
        let hosting = SlidesHosting()
        self.hosting = hosting
        try await hosting.waitForScene()
        let editor = VideosEditor(model: model, sideRailOverride: false) {}.environment(\.layoutDirection, direction)
        // A window with a phone's size on its side is turned upright on that phone; a square one isn't.
        guard size == Self.sideways else {
            return (hosting, hosting.host(editor, width: size.width, height: size.height, typeSize: typeSize, safeArea: false, insets: .zero))
        }
        let sideways = editor.environment(\.windowSize, size).frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        return (hosting, hosting.host(sideways, width: size.width, height: size.width, typeSize: typeSize, safeArea: false, insets: .zero))
    }

    func resize(_ window: UIWindow, to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        hosting?.settle(window, turns: 12)
    }

    func finishedFile() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("Senko".utf8).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    func presented(in window: UIWindow) -> UIViewController? { window.rootViewController?.presentedViewController }

    /// The system's Share sheet is up.
    func sharing(in window: UIWindow) -> Bool {
        func has(_ controller: UIViewController) -> Bool { controller is UIActivityViewController || controller.children.contains(where: has) }
        return presented(in: window).map { !$0.isBeingDismissed && has($0) } ?? false
    }

    /// Takes the sheet down as a swipe does: SwiftUI hears of it from UIKit.
    func closeSheet(in window: UIWindow) throws {
        try XCTUnwrap(presented(in: window)).dismiss(animated: false)
    }

    func isOn(_ id: String, in window: UIWindow, line: UInt = #line) -> Bool {
        guard let element = hosting?.element(id, in: window) else {
            XCTFail("no \(id)", line: line)
            return false
        }
        return !element.accessibilityTraits.contains(.notEnabled)
    }

    /// Taps a control; `settles`: and lets the window catch up.
    func press(_ id: String, in window: UIWindow, settles: Bool = true, line: UInt = #line) throws {
        XCTAssertTrue(try XCTUnwrap(hosting?.element(id, in: window), id, line: line).accessibilityActivate(), id, line: line)
        if settles { hosting?.settle(window) }
    }

    /// The panel's or the inspector's header has this title.
    func titled(_ title: String, in window: UIWindow) -> Bool {
        hosting?.elements(in: window).contains { $0.accessibilityLabel == title && $0.accessibilityTraits.contains(.header) } ?? false
    }

    /// A keyboard this tall comes up over the window (the editor reads the seam as it lays out).
    func keyboard(_ height: CGFloat, in window: UIWindow) {
        UserDefaults.standard.set(Double(height), forKey: "videosDebugKeyboardHeight")
        let size = window.bounds.size
        resize(window, to: CGSize(width: size.width, height: size.height - 1))
        resize(window, to: size)
    }

    func views<Kind: UIView>(_ kind: Kind.Type, in view: UIView) -> [Kind] {
        (view as? Kind).map { [$0] } ?? [] + view.subviews.flatMap { views(kind, in: $0) }
    }

    /// The text field with this identifier, or the one inside the element that has it.
    func field(_ id: String, in window: UIWindow) -> UITextField? {
        let all = fields(in: window)
        if let named = all.first(where: { $0.accessibilityIdentifier == id }) { return named }
        guard let frame = hosting?.element(id, in: window)?.accessibilityFrame else { return nil }
        return all.first { frame.insetBy(dx: -1, dy: -1).contains($0.convert($0.bounds, to: window)) }
    }

    func fields(in view: UIView) -> [UITextField] { views(UITextField.self, in: view) }

    /// The form or list on top.
    func formList(in window: UIWindow) -> UICollectionView? {
        views(UICollectionView.self, in: window).last { view in !view.isHidden && view.bounds.height > 0 }
    }

    /// Lets the main queue's work run as well (what the focus and the keyboard set going), which `settle` can't in a test.
    func catchUp(_ window: UIWindow) async throws {
        try await Task.sleep(for: .milliseconds(100))
        hosting?.settle(window)
    }

    /// Scrolls the form on top until this row is there.
    func reveal(_ id: String, in window: UIWindow) {
        guard let hosting, let list = formList(in: window) else { return }
        for step in 0..<20 where hosting.element(id, in: window) == nil {
            list.contentOffset.y = CGFloat(step) * 40 - list.adjustedContentInset.top
            hosting.settle(window, turns: 2)
        }
    }

    /// VoiceOver can get to a control: nothing over it hides what it holds.
    func reachable(_ id: String, in window: UIWindow) -> Bool {
        func walk(_ object: NSObject, _ depth: Int) -> Bool {
            guard depth < 60, !object.accessibilityElementsHidden else { return false }
            if SlidesHosting.identifier(object) == id { return true }
            let views = (object as? UIView)?.subviews ?? [], held = object.accessibilityElements ?? []
            return views.contains { walk($0, depth + 1) } || held.contains { ($0 as? NSObject).map { walk($0, depth + 1) } ?? false }
        }
        return walk(window, 0)
    }

    /// The field over a title on the picture, the only one in the editor.
    func titleField(in window: UIWindow) -> UITextField? {
        func first(_ view: UIView) -> UITextField? { view as? UITextField ?? view.subviews.lazy.compactMap(first).first }
        return first(window)
    }

    /// `@nonobjc`: a test case's methods are Objective-C's too, where a closure like this one can't wait.
    @nonobjc func wait(_ done: () -> Bool, line: UInt = #line) async throws {
        // Stops at the first yes. `done` may settle the window, so it is never asked again after that.
        let end = Date().addingTimeInterval(30)
        while !done() {
            guard Date() < end else { return XCTFail("still waiting after 30 s", line: line) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
