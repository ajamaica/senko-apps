import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// S4's carried fixes on iOS: ⌦ deletes like ⌫, a pinch reports where the fingers are, Zoom's large content title names
/// the control. Android twins: SlideCanvasTest, SlidesControlsTest.
@MainActor
final class SlidesS4CarryTests: XCTestCase {
    private var hosting: SlidesHosting!
    typealias Host = SlidesKeyCommandHost

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    private func wait(_ window: UIWindow, _ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// Ruling 15: an unmodified forward delete is the table's hidden iOS "delete" key; the other names are as before.
    func testForwardDeleteIsNamedDelete() {
        XCTAssertEqual(Host.HostView.pressName(keyCode: .keyboardDeleteForward, characters: ""), "delete")
        XCTAssertEqual(Host.HostView.pressName(keyCode: .keyboardReturnOrEnter, characters: "\r"), "enter")
        XCTAssertEqual(Host.HostView.pressName(keyCode: .keyboardZ, characters: "Z"), "z")
        XCTAssertEqual(OfficeShortcuts.matchSlide(key: "delete", modifiers: [], platform: "ios"), .delete)
    }

    /// ⌦ deletes the selected box, and isn't taken with nothing selected; a bare letter is never the host's.
    func testForwardDeleteRemovesTheSelectedBox() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(Color.clear, width: 600)
        let host = Host.HostView(frame: .zero)
        host.model = model
        let before = model.state["slide"]["shapes"].array.count
        XCTAssertFalse(host.press("x", []), "an unmodified letter isn't a shortcut")
        XCTAssertTrue(host.press("delete", []))
        let deleted = try await wait(window) { !model.busy && model.state["slide"]["shapes"].array.count == before - 1 }
        XCTAssertTrue(deleted, "⌦ deleted the box")
        XCTAssertFalse(host.press("delete", []), "nothing selected: ⌦ isn't taken")
    }

    /// Ruling 14 for ⌦ (Task 6 review minor 3; ⌫'s twin is SlidesKeyCommandsTests.testATextInputBeingEditedKeepsItsKeys):
    /// while a text input on screen is being edited, ⌦ is its own, and the selected box stays selected and in place.
    func testForwardDeleteIsTheTextInputsWhileEditing() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(Color.clear, width: 600)
        let root = try XCTUnwrap(window.rootViewController?.view)
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        root.addSubview(host)
        let hostHasTheKeys = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(hostHasTheKeys)
        let shapes = model.state["slide"]["shapes"].array.count
        let selection = model.state["document"]["selection"]["shapes"].array
        XCTAssertFalse(selection.isEmpty, "the inserted box is selected")
        for input in [UITextField(frame: CGRect(x: 20, y: 40, width: 200, height: 44)) as UIView,
                      UITextView(frame: CGRect(x: 20, y: 100, width: 200, height: 120))] {
            root.addSubview(input)
            XCTAssertTrue(input.becomeFirstResponder())
            XCTAssertFalse(host.press("delete", []), "⌦ isn't taken from \(type(of: input))")
            hosting.settle(window, turns: 3)
            XCTAssertFalse(model.busy, "nothing ran")
            XCTAssertEqual(model.state["slide"]["shapes"].array.count, shapes, "the box is still there")
            XCTAssertEqual(model.state["document"]["selection"]["shapes"].array, selection, "the selection is unchanged")
            input.removeFromSuperview()
        }
        host.removeFromSuperview()
    }

    /// A pinch reports its point from the view's centre (DeckCanvas turns it into the focal shift).
    func testAPinchReportsWhereTheFingersAre() {
        let view = SlidesCanvasInputView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        var got: CGPoint?
        view.onPinch = { _, state, point in if state == .began { got = point } }
        view.pinch(.began, scale: 1, at: CGPoint(x: 150, y: 20))
        XCTAssertEqual(got, CGPoint(x: 50, y: -30))
        view.pinch(.began, scale: 1)
        XCTAssertEqual(got, .zero, "no point: the centre (the S3 behaviour)")
    }

    /// Ruling 17: the large content viewer names the control ("Zoom, 100%"), in every language.
    func testZoomsLargeContentTitleNamesTheControl() throws {
        XCTAssertEqual(SlidesCanvasWords.zoomTitle(1), "Zoom, \(SlidesCanvasWords.percent(1))")
        let saved = Bundle.main.languageBundle
        defer { Bundle.main.languageBundle = saved }
        for language in ["de", "ru", "ja"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            Bundle.main.languageBundle = try XCTUnwrap(Bundle(path: path))
            let title = SlidesCanvasWords.zoomTitle(1)
            XCTAssertTrue(title.contains("100"), "\(language): \(title)")
            XCTAssertNotEqual(title, SlidesCanvasWords.percent(1), "\(language): more than the number")
            if language == "de" {
                // German's word for zoom is "Zoom" too (the catalog's Zoom ▾ key), so its title starts the same and the
                // fallback would read alike: the de table itself must hold the key (es, fr, id, pt-BR, ro and fil likewise;
                // slides_strings.py check covers their presence).
                let bundle = try XCTUnwrap(Bundle.main.languageBundle)
                XCTAssertEqual(bundle.localizedString(forKey: "Zoom, %@", value: "<missing>", table: nil), "Zoom, %@", "de has the key")
            } else {
                XCTAssertFalse(title.hasPrefix("Zoom,"), "\(language): translated")
            }
        }
    }
}
