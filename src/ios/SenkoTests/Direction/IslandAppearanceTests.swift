import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// `AppDirection.apply(.rightToLeft)` forces every UIView right-to-left through the appearance proxy. These prove that
/// left-to-right islands survive it, both UIKit (`UIView.keepsLeftToRight()`) and SwiftUI (`.keepsLeftToRight()` on a
/// control that UIKit backs).
@MainActor
final class IslandAppearanceTests: XCTestCase {
    private var window: UIWindow?
    private var snapshot: DirectionStateSnapshot?

    override func setUp() async throws {
        snapshot = DirectionStateSnapshot()
        AppDirection.apply(.rightToLeft)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        snapshot?.restore()
    }

    /// Guards the harness: without an island, a view entering the window is forced right-to-left.
    func testProxyForcesPlainViewsRightToLeft() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        show(view)
        XCTAssertEqual(view.effectiveUserInterfaceLayoutDirection, .rightToLeft)
    }

    /// An island set before the view enters a window wins over the proxy applied on entry.
    func testUIKitIslandBeatsTheProxy() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let child = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(child)
        view.keepsLeftToRight()
        show(view)
        XCTAssertEqual(view.effectiveUserInterfaceLayoutDirection, .leftToRight)
        XCTAssertEqual(child.effectiveUserInterfaceLayoutDirection, .leftToRight)
    }

    /// `semanticContentAttribute` is per view: a subview added after `keepsLeftToRight()` gets the proxy's
    /// right-to-left, so hosts that add views later must island them again.
    func testSubviewAddedLaterIsNotCovered() {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        view.keepsLeftToRight()
        show(view)
        let late = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        view.addSubview(late)
        late.layoutIfNeeded()
        XCTAssertEqual(late.effectiveUserInterfaceLayoutDirection, .rightToLeft)
    }

    /// The terminal canvas, after entering a window and laying out: every view it owns stays left-to-right. The only
    /// right-to-left views left are inside UIKit's private scroll indicators (`_UIScrollViewScrollIndicator>UIView`,
    /// created on first layout), which their left-to-right scroll view positions; they are skipped.
    func testTerminalCanvasStaysLeftToRight() {
        // As TerminalCanvasView.makeUIView does.
        let view = TerminalCanvasHostView(emulator: TerminalEmulator(cols: 20, rows: 4))
        view.keepsLeftToRight()
        view.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        show(view)
        view.layoutIfNeeded()
        XCTAssertEqual(rightToLeft(in: view), [])
    }

    func testSheetGridStaysLeftToRight() {
        let grid = SheetGridView()
        grid.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        show(grid)
        grid.layoutIfNeeded()
        XCTAssertEqual(rightToLeft(in: grid), [])
    }

    func testSwiftUITextFieldIslandBeatsTheProxy() throws {
        let host = hosted(VStack {
            TextField("URL", text: .constant("https://example.com")).keepsLeftToRight()
        })
        let field = try XCTUnwrap(first(UITextField.self, in: host.view))
        XCTAssertEqual(field.effectiveUserInterfaceLayoutDirection, .leftToRight)
    }

    /// A custom representable (FilePreview's MonospacedTextView, SheetGridRepresentable) under `.keepsLeftToRight()`.
    func testCustomRepresentableIslandBeatsTheProxy() throws {
        let host = hosted(VStack { ProbeTextView().frame(height: 40).keepsLeftToRight() })
        let view = try XCTUnwrap(first(ProbeUITextView.self, in: host.view))
        XCTAssertEqual(view.effectiveUserInterfaceLayoutDirection, .leftToRight)
    }

    /// And without the island, a custom representable follows the right-to-left app (the proxy).
    func testCustomRepresentableFollowsTheApp() throws {
        let host = hosted(VStack { ProbeTextView().frame(height: 40) })
        let view = try XCTUnwrap(first(ProbeUITextView.self, in: host.view))
        XCTAssertEqual(view.effectiveUserInterfaceLayoutDirection, .rightToLeft)
    }

    func testSwiftUISliderIslandBeatsTheProxy() throws {
        let host = hosted(VStack {
            Slider(value: .constant(0.25)).keepsLeftToRight()
        })
        let slider = try XCTUnwrap(first(UISlider.self, in: host.view))
        XCTAssertEqual(slider.effectiveUserInterfaceLayoutDirection, .leftToRight)
    }

    // MARK: - Helpers

    private func show(_ view: UIView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        window.rootViewController = UIViewController()
        window.isHidden = false
        window.rootViewController?.view.addSubview(view)
        window.layoutIfNeeded()
        self.window = window
    }

    private func hosted<V: View>(_ view: V) -> UIHostingController<some View> {
        let host = UIHostingController(rootView: view.frame(width: 300).environment(\.layoutDirection, .rightToLeft))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        host.view.layoutIfNeeded()
        self.window = window
        return host
    }

    /// Paths of the app's own (non-underscore) views under `view` that resolve right-to-left.
    private func rightToLeft(in view: UIView, path: String = "") -> [String] {
        var found: [String] = []
        let name = String(describing: type(of: view))
        let here = path.isEmpty ? name : path + ">" + name
        // A private UIKit view (a scroll indicator) and its insides are placed by their owner, which is checked.
        if name.hasPrefix("_") { return [] }
        if view.effectiveUserInterfaceLayoutDirection == .rightToLeft { found.append(here) }
        for sub in view.subviews { found += rightToLeft(in: sub, path: here) }
        return found
    }

    private func first<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for sub in view.subviews { if let match = first(type, in: sub) { return match } }
        return nil
    }
}

private final class ProbeUITextView: UITextView {}

private struct ProbeTextView: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeUITextView { ProbeUITextView() }
    func updateUIView(_ view: ProbeUITextView, context: Context) {}
}
