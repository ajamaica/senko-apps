import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Slides key host (spec §5.3; S3 rulings 5, 14): the SlideCommand key commands, the reclaim and focus rules that
/// replaced the half-second timer, and a nudge through the host. Android twin: SlidesFlowTest's key tests.
@MainActor
final class SlidesKeyCommandsTests: XCTestCase {
    private var hosting: SlidesHosting!
    typealias Host = SlidesKeyCommandHost

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    private func wait(_ window: UIWindow, _ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<100 where !condition() {
            hosting.settle(window, turns: 1)
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    // MARK: Rules

    /// N2: a sheet still leaving is waited for, also when the host already has the first responder; a text input on
    /// screen keeps the keys; one off screen doesn't.
    func testTheReclaimSteps() {
        XCTAssertEqual(Host.step(isFirstResponder: true, textInput: .none, presented: true, keyWindow: true), .wait)
        XCTAssertEqual(Host.step(isFirstResponder: false, textInput: .none, presented: true, keyWindow: true), .wait)
        XCTAssertEqual(Host.step(isFirstResponder: false, textInput: .none, presented: false, keyWindow: false), .wait)
        XCTAssertEqual(Host.step(isFirstResponder: true, textInput: .none, presented: false, keyWindow: true), .focus)
        XCTAssertEqual(Host.step(isFirstResponder: false, textInput: .onScreen, presented: false, keyWindow: true), .stop)
        XCTAssertEqual(Host.step(isFirstResponder: false, textInput: .offScreen, presented: false, keyWindow: true), .become)
        XCTAssertEqual(Host.step(isFirstResponder: false, textInput: .none, presented: false, keyWindow: true), .become)
    }

    /// Full Keyboard Access: the host takes the focus only from nothing or an item off screen.
    func testTheFocusRule() {
        XCTAssertTrue(Host.wantsFocus(.none))
        XCTAssertTrue(Host.wantsFocus(.offScreen))
        XCTAssertFalse(Host.wantsFocus(.onScreen), "the control UIKit gave the focus back to keeps it")
        XCTAssertFalse(Host.wantsFocus(.host))
        let canFocus = Host.HostView.canFocus
        let host = NSObject(), other = NSObject()
        XCTAssertFalse(canFocus(other, host, false), "out of the Tab loop while another item has the focus")
        XCTAssertTrue(canFocus(nil, host, false))
        XCTAssertTrue(canFocus(other, host, true), "…unless it is claiming it")
    }

    func testWhereAnItemIs() throws {
        let window = hosting.host(Color.clear, width: 600, height: 400)
        let root = try XCTUnwrap(window.rootViewController?.view)
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let visible = UIView(frame: CGRect(x: 20, y: 20, width: 40, height: 40))
        let offscreen = UIView(frame: CGRect(x: -2048, y: -2048, width: 1024, height: 256))
        let hidden = UIView(frame: CGRect(x: 20, y: 20, width: 40, height: 40))
        hidden.isHidden = true
        [host, visible, offscreen, hidden].forEach(root.addSubview)
        XCTAssertEqual(Host.holder(nil, host: host, window: window), .none)
        XCTAssertEqual(Host.holder(host, host: host, window: window), .host)
        XCTAssertEqual(Host.holder(visible, host: host, window: window), .onScreen)
        XCTAssertEqual(Host.holder(offscreen, host: host, window: window), .offScreen)
        XCTAssertEqual(Host.holder(hidden, host: host, window: window), .offScreen)
        XCTAssertEqual(Host.holder(UIView(), host: host, window: window), .offScreen, "not in the window")
        XCTAssertEqual(Host.holder(NSObject(), host: host, window: window), .onScreen, "a SwiftUI focus item: assume the user chose it")
    }

    // MARK: Keys

    func testTheKeyCommandsListTheIOSKeys() {
        let commands = Host.HostView.slideKeyCommands()
        let iosKeys = OfficeShortcuts.slides.flatMap { $0.keys.filter { $0.platforms.contains("ios") } }
        XCTAssertEqual(commands.count, iosKeys.count - 1, "less the hidden ⌦ alternate, which repeats ⌫'s input")
        func find(_ input: String, _ flags: UIKeyModifierFlags) -> UIKeyCommand? {
            commands.first { $0.input == input && $0.modifierFlags == flags }
        }
        XCTAssertEqual(find("b", .command)?.propertyList as? String, "bold")
        XCTAssertEqual(find("b", .command)?.discoverabilityTitle, "Bold")
        XCTAssertEqual(find("d", .command)?.propertyList as? String, "duplicate")
        XCTAssertEqual(find("g", [.command, .alternate])?.propertyList as? String, "group")
        XCTAssertEqual(find("g", [.command, .alternate, .shift])?.propertyList as? String, "ungroup")
        XCTAssertEqual(find("\r", .command)?.propertyList as? String, "newSlide")
        XCTAssertEqual(find("\r", [.command, .shift])?.propertyList as? String, "play")
        XCTAssertEqual(find(UIKeyCommand.f5, [])?.propertyList as? String, "play")
        XCTAssertEqual(find(UIKeyCommand.inputLeftArrow, [])?.propertyList as? String, "nudgeLeft")
        XCTAssertEqual(find(UIKeyCommand.inputDownArrow, .shift)?.discoverabilityTitle, "Nudge Down ×10")
        XCTAssertEqual(find(UIKeyCommand.inputLeftArrow, [])?.repeatBehavior, .repeatable)
        XCTAssertEqual(find("b", .command)?.repeatBehavior, .nonRepeatable)
        XCTAssertEqual(find("v", .command)?.action, #selector(UIResponderStandardEditActions.paste(_:)), "the system's paste: no Allow Paste prompt")
        XCTAssertEqual(find("\u{8}", [])?.discoverabilityTitle, "Delete", "the iPad lists ⌫")
        // UIKit's inputDelete is "\u{8}" (the Mac keyboard's Delete, ⌫), so the table's hidden "delete" alternate would
        // repeat ⌫'s key command through Sheets' mapping: one Delete, listed; ⌦ is unbound on iOS.
        let deletes = commands.filter { ($0.propertyList as? String) == "delete" }
        XCTAssertEqual(deletes.map(\.input), ["\u{8}"])
        XCTAssertEqual(deletes.first?.attributes.contains(.hidden), false, "the iPad lists ⌫ as Delete")
        XCTAssertNil(find("y", .command), "⌘Y is Android's only")
        XCTAssertNil(find("g", .command), "⌘G stays the system's")
        XCTAssertEqual(Host.HostView.modifiers([.command, .shift]), [.primary, .shift], "the inverse of OfficeKeyCommands.flags")
        XCTAssertEqual(Host.HostView.modifiers([.command, .alternate, .control]), [.primary, .alt, .control])
    }

    /// Ruling 21 on iOS: UIKit doesn't mark repeats, so a repeating command coming again by its key command right after
    /// its key command ran is the key held; the main menu's action for the same press is its second path.
    func testWhatCountsAsAHeldKey() {
        XCTAssertTrue(Host.HostView.isRepeat(.undo, via: .keyCommand, last: (.undo, .keyCommand)), "⌘Z held: its key command again")
        XCTAssertFalse(Host.HostView.isRepeat(.undo, via: .standardAction, last: (.undo, .keyCommand)), "Edit › Undo for the same press")
        XCTAssertFalse(Host.HostView.isRepeat(.undo, via: .keyCommand, last: (.undo, .standardAction)))
        XCTAssertFalse(Host.HostView.isRepeat(.undo, via: .keyCommand, last: nil), "a first press")
        XCTAssertFalse(Host.HostView.isRepeat(.redo, via: .keyCommand, last: (.undo, .keyCommand)), "another command")
        XCTAssertTrue(Host.HostView.isRepeat(.nudgeLeft, via: .keyCommand, last: (.nudgeLeft, .keyCommand)), "a held arrow")
        XCTAssertFalse(Host.HostView.isRepeat(.bold, via: .keyCommand, last: (.bold, .keyCommand)), "⌘B is nonRepeatable: a second one is a new press")
    }

    /// Ruling 22: while a task runs, a key the editor would take is taken and does nothing; one it wouldn't take stays the system's.
    func testABusyModelSwallowsTheKeysItWouldTake() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(Color.clear, width: 600)
        let host = Host.HostView(frame: .zero)
        host.model = model
        func box() -> [Double] {
            let id = model.selected.first ?? .null
            return model.state["slide"]["shapes"].array.first { $0["id"] == id }?["box"].array.map(\.number) ?? []
        }
        let before = box()
        XCTAssertEqual(before.count, 4)
        let undo = try XCTUnwrap(Host.HostView.slideKeyCommands().first { ($0.propertyList as? String) == "undo" })
        model.busy = true
        XCTAssertEqual(host.outcome(.nudgeRight), .swallow)
        XCTAssertTrue(host.perform(.nudgeRight), "a held arrow mid-nudge is taken, so it can't move the focus")
        XCTAssertTrue(host.perform(.undo), "…and ⌘Z, so it can't reach the system")
        XCTAssertTrue(host.canPerformAction(#selector(Host.HostView.performSlideShortcut(_:)), withSender: undo), "UIKit sees ⌘Z as taken")
        model.busy = false
        hosting.settle(window)
        XCTAssertEqual(box(), before, "nothing ran while busy")
        await model.command("edit.deselect")
        model.busy = true
        XCTAssertEqual(host.outcome(.nudgeLeft), .pass)
        XCTAssertFalse(host.perform(.nudgeLeft), "an arrow with nothing selected isn't taken, busy or not")
        model.busy = false
    }

    func testTheStandardActionsMapToTheirCommands() {
        let map: [(Selector, OfficeShortcuts.SlideCommand)] = [
            (#selector(UIResponderStandardEditActions.cut(_:)), .cut), (#selector(UIResponderStandardEditActions.copy(_:)), .copy),
            (#selector(UIResponderStandardEditActions.paste(_:)), .paste), (#selector(UIResponderStandardEditActions.selectAll(_:)), .selectAll),
            (#selector(UIResponderStandardEditActions.delete(_:)), .delete), (#selector(UIResponderStandardEditActions.toggleBoldface(_:)), .bold),
            (#selector(UIResponderStandardEditActions.toggleItalics(_:)), .italic), (#selector(UIResponderStandardEditActions.toggleUnderline(_:)), .underline),
        ]
        for (selector, command) in map { XCTAssertEqual(Host.HostView.command(forStandardAction: selector), command, "\(selector)") }
        XCTAssertNil(Host.HostView.command(forStandardAction: #selector(UIResponderStandardEditActions.find(_:))))
    }

    /// An arrow nudges the selected box 1 pt, Shift+arrow 10 pt; with nothing selected the arrow isn't taken.
    func testANudgeMovesTheSelectedBox() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(Color.clear, width: 600)
        let host = Host.HostView(frame: .zero)
        host.model = model
        func box() -> [Double] {
            let id = model.selected.first ?? .null
            return model.state["slide"]["shapes"].array.first { $0["id"] == id }?["box"].array.map(\.number) ?? []
        }
        let before = box()
        XCTAssertEqual(before.count, 4)
        XCTAssertTrue(host.perform(.nudgeRight))
        let movedRight = try await wait(window) { !model.busy && box().first == before[0] + 1 }
        XCTAssertTrue(movedRight, "1 pt right: \(box())")
        XCTAssertTrue(host.perform(.nudgeDownFar))
        let movedDown = try await wait(window) { !model.busy && box().count == 4 && box()[1] == before[1] + 10 }
        XCTAssertTrue(movedDown, "10 pt down: \(box())")
        await model.command("edit.deselect")
        XCTAssertFalse(host.perform(.nudgeLeft), "nothing selected: the arrow is not taken")
    }

    /// Ruling 14 (Task 1 review carry): while a text input on screen is being edited (the text editor, the speaker notes)
    /// its keys are its own: ⌫ deletes text, not the selected box, and ⌘Z / ⌘B / the arrows aren't taken either.
    func testATextInputBeingEditedKeepsItsKeys() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(Color.clear, width: 600)
        let root = try XCTUnwrap(window.rootViewController?.view)
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        root.addSubview(host)
        let hostHasTheKeys = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(hostHasTheKeys)
        XCTAssertEqual(host.outcome(.delete), .run(.run("edit.delete", [:])), "a selected box: ⌫ deletes it")
        let field = UITextField(frame: CGRect(x: 20, y: 40, width: 200, height: 44))
        root.addSubview(field)
        XCTAssertTrue(field.becomeFirstResponder())
        for command in [OfficeShortcuts.SlideCommand.delete, .undo, .bold, .nudgeLeft, .selectAll] {
            XCTAssertEqual(host.outcome(command), .pass, "\(command) is the text field's")
        }
        XCTAssertFalse(host.perform(.delete), "⌫ isn't taken")
        let delete = try XCTUnwrap(Host.HostView.slideKeyCommands().first { ($0.propertyList as? String) == "delete" })
        XCTAssertFalse(host.canPerformAction(#selector(Host.HostView.performSlideShortcut(_:)), withSender: delete))
        XCTAssertFalse(host.canPerformAction(#selector(UIResponderStandardEditActions.delete(_:)), withSender: nil))
        field.frame.origin = CGPoint(x: -2048, y: -2048)
        XCTAssertEqual(host.outcome(.delete), .run(.run("edit.delete", [:])), "an off-screen text input doesn't hold the keys")
        field.removeFromSuperview()
        // A text view, as the text editor (decks.slide.text) and the notes use.
        let view = UITextView(frame: CGRect(x: 20, y: 100, width: 200, height: 120))
        root.addSubview(view)
        XCTAssertTrue(view.becomeFirstResponder())
        for command in [OfficeShortcuts.SlideCommand.delete, .undo, .bold, .nudgeLeft, .selectAll, .newSlide, .play] {
            XCTAssertEqual(host.outcome(command), .pass, "\(command) is the text view's")
        }
        XCTAssertFalse(host.perform(.delete), "⌫ isn't taken from the text view")
        XCTAssertFalse(host.canPerformAction(#selector(UIResponderStandardEditActions.delete(_:)), withSender: nil))
        view.removeFromSuperview()
        host.removeFromSuperview()
    }

    /// ⌫ through the host deletes the selected box (XCUITest's bare ⌫ never reaches the app on the iPad simulator: S3
    /// Task 5 report); with nothing selected it isn't taken.
    func testDeleteRemovesTheSelectedBox() async throws {
        let model = try await hosting.model(textBox: true)
        let window = hosting.host(Color.clear, width: 600)
        let host = Host.HostView(frame: .zero)
        host.model = model
        let before = model.state["slide"]["shapes"].array.count
        XCTAssertFalse(model.selected.isEmpty)
        XCTAssertTrue(host.perform(.delete))
        let deleted = try await wait(window) { !model.busy && model.state["slide"]["shapes"].array.count == before - 1 }
        XCTAssertTrue(deleted, "⌫ deleted the box: \(model.state["slide"]["shapes"].array.count)")
        XCTAssertFalse(host.perform(.delete), "nothing selected: ⌫ isn't taken")
    }

    /// ⌘↩ through the host adds a slide after the current one (XCUITest can't deliver ⌘↩ on the iPad simulator: S3
    /// Task 5 report). Play from Start is always taken.
    func testNewSlideRunsThroughTheHost() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Color.clear, width: 600)
        let host = Host.HostView(frame: .zero)
        host.model = model
        let before = model.state["document"]["slides"].array.count
        XCTAssertTrue(host.perform(.newSlide))
        let added = try await wait(window) { !model.busy && model.state["document"]["slides"].array.count == before + 1 }
        XCTAssertTrue(added, "⌘↩ added a slide: \(model.state["document"]["slides"].array.count)")
        XCTAssertEqual(model.currentSlide, before, "…after the current one, and selected it")
        XCTAssertEqual(host.outcome(.play), .run(.play))
    }

    // MARK: Reclaim

    /// A text field on screen keeps the keys; one off screen gives them back.
    func testAnOffScreenTextInputGivesTheKeysBack() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Color.clear, width: 600)
        let root = try XCTUnwrap(window.rootViewController?.view)
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        root.addSubview(host)
        let tookTheKeys = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(tookTheKeys, "the host takes the keys when it appears")
        let field = UITextField(frame: CGRect(x: 20, y: 40, width: 200, height: 44))
        root.addSubview(field)
        XCTAssertTrue(field.becomeFirstResponder())
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertTrue(field.isFirstResponder, "a text field on screen keeps the keys")
        field.frame.origin = CGPoint(x: -2048, y: -2048)
        host.reclaim()
        let gaveThemBack = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(gaveThemBack, "an off-screen one gives them back")
        field.removeFromSuperview()
        host.removeFromSuperview()
    }

    /// N2: a reclaim while something is presented waits for it to go, then takes the keys. The reclaim gets 200 looks
    /// (20 s), far longer than the 400 ms the test waits, so the check never races the retry window (pre-flight D17).
    func testAReclaimWaitsForALeavingSheet() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Color.clear, width: 600)
        let controller = try XCTUnwrap(window.rootViewController)
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        controller.view.addSubview(host)
        let hostHasTheKeys = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(hostHasTheKeys)
        controller.present(UIViewController(), animated: false)
        XCTAssertTrue(Host.blocks(controller.presentedViewController), "a plain sheet blocks")
        _ = host.resignFirstResponder()
        host.reclaim(tries: 200)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(host.isFirstResponder, "nothing is taken while the sheet is up")
        controller.dismiss(animated: false)
        let cameBack = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(cameBack, "…and the keys come back once it has gone")
        host.removeFromSuperview()
    }

    /// Pre-flight D12: the phone's Aa sheet rests at an undimmed detent and leaves the canvas usable, so a reclaim (a
    /// canvas touch) doesn't wait for it; pulled up to Large it dims the editor and blocks.
    func testAReclaimDoesNotWaitForAnUndimmedSheet() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Color.clear, width: 600)
        let controller = try XCTUnwrap(window.rootViewController)
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        controller.view.addSubview(host)
        let hostHasTheKeys = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(hostHasTheKeys)
        let aa = UIViewController()
        aa.modalPresentationStyle = .pageSheet
        let sheet = try XCTUnwrap(aa.sheetPresentationController)
        sheet.detents = [.medium(), .large()]
        sheet.largestUndimmedDetentIdentifier = .medium
        controller.present(aa, animated: false)
        let resting = try await wait(window) { !Host.blocks(controller.presentedViewController) }
        XCTAssertTrue(resting, "resting at its undimmed detent")
        _ = host.resignFirstResponder()
        host.reclaim()
        let cameBack = try await wait(window) { host.isFirstResponder }
        XCTAssertTrue(cameBack, "the keys come back with Aa still up")
        sheet.selectedDetentIdentifier = .large
        XCTAssertTrue(Host.blocks(aa), "Aa at Large dims the editor")
        XCTAssertFalse(Host.blocks(nil))
        controller.dismiss(animated: false)
        host.removeFromSuperview()
    }

    /// With a visible button focused, reclaims leave the focus there; an off-screen focused view gives it up. Needs a focus
    /// system (the iPad simulator); the rules are pinned by testTheFocusRule either way.
    func testAFocusedButtonKeepsTheFocus() async throws {
        let model = try await hosting.model()
        let window = hosting.host(Color.clear, width: 800, height: 600)
        guard let root = window.rootViewController?.view, let system = UIFocusSystem.focusSystem(for: window) else {
            throw XCTSkip("no focus system for this window (the rules are pinned by testTheFocusRule)")
        }
        let host = Host.HostView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        host.model = model
        root.addSubview(host)
        let button = FocusableView(frame: CGRect(x: 100, y: 100, width: 80, height: 44))
        root.addSubview(button)
        system.requestFocusUpdate(to: button)
        system.updateFocusIfNeeded()
        hosting.settle(window)
        guard system.focusedItem === button else { throw XCTSkip("the hosted window's focus system doesn't move the focus") }
        host.reclaim()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(system.focusedItem === button, "a reclaim after a sheet closed leaves the opener focused")
        XCTAssertTrue(host.isFirstResponder, "…while the host keeps the first responder for the keys")
        button.frame.origin = CGPoint(x: -2048, y: -2048)
        host.reclaim()
        let focusMoved = try await wait(window) { system.focusedItem === host }
        XCTAssertTrue(focusMoved, "an off-screen focused item gives the focus up")
        button.removeFromSuperview()
        host.removeFromSuperview()
    }

    private final class FocusableView: UIView {
        override var canBecomeFocused: Bool { true }
    }
}
