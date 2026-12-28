import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The text editor's keyboard bar (spec §4.3; ruling 13). Android twin: SlidesFlowTest's keyboard-bar tests.
@MainActor
final class SlidesKeyboardBarTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
        try await hosting.waitForScene()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    /// Pre-flight C3: the coordinator keeps the bar, so a hardware keyboard detached after it was attached brings the same
    /// bar back above the software keyboard (Review Focus 5), every time. Uses the coordinator's own entry point.
    func testDetachingAHardwareKeyboardBringsTheBarBack() throws {
        let window = hosting.host(Color.clear, width: 400)
        let root = try XCTUnwrap(window.rootViewController?.view)
        let editor = DeckNativeText(text: .constant("Text"), selection: .constant(NSRange(location: 0, length: 0)), composing: .constant(false),
                                    runs: .null, version: 0, format: SlideSelectionFormat(), enabled: true, hardwareKeyboard: true, onFormat: { _, _ in })
        let coordinator = editor.makeCoordinator()
        let view = DeckTextView(frame: CGRect(x: 20, y: 40, width: 300, height: 120))
        coordinator.view = view
        root.addSubview(view)
        defer { _ = view.resignFirstResponder(); view.removeFromSuperview() }
        XCTAssertTrue(view.becomeFirstResponder())
        coordinator.hardwareKeyboard(attached: true)
        XCTAssertNil(view.inputAccessoryView, "no bar with a hardware keyboard")
        coordinator.hardwareKeyboard(attached: false)
        XCTAssertTrue(view.inputAccessoryView === coordinator.bar, "detached: the same bar is back")
        coordinator.hardwareKeyboard(attached: true)
        XCTAssertNil(view.inputAccessoryView)
        coordinator.hardwareKeyboard(attached: false)
        XCTAssertTrue(view.inputAccessoryView === coordinator.bar, "…every time")
        XCTAssertNotNil(coordinator.bar.buttons[.bold])
    }

    func testTheItemsIdsCommandsAndStates() throws {
        let bar = SlidesKeyboardBar()
        XCTAssertEqual(SlidesKeyboardBar.Item.allCases.map(\.id), ["slides.keyboard.bold", "slides.keyboard.italic", "slides.keyboard.underline",
                                                                 "slides.keyboard.strike", "slides.keyboard.bullets", "slides.keyboard.numbering"])
        XCTAssertEqual(SlidesKeyboardBar.Item.allCases.map(\.command), ["format.bold", "format.italic", "format.underline",
                                                                      "format.strikethrough", "format.bullets", "format.numbering"])
        XCTAssertEqual(Self.cluster(bar), ["office.keyboard.hide"], "nothing dropped: only Hide Keyboard")
        var format = SlideSelectionFormat()
        format.kind = .text
        format.bold = true
        format.numbering = true
        bar.refresh(format, enabled: true)
        let bold = try XCTUnwrap(bar.buttons[.bold])
        XCTAssertEqual(bold.accessibilityLabel, "Bold")
        XCTAssertEqual(bold.accessibilityValue, "On")
        XCTAssertTrue(bold.accessibilityTraits.contains(.selected))
        XCTAssertEqual(bar.buttons[.italic]?.accessibilityValue, "Off")
        XCTAssertEqual(bar.buttons[.numbering]?.accessibilityValue, "On")
        bar.refresh(format, enabled: false)
        XCTAssertFalse(bold.isEnabled, "disabled while the model is busy or the keyboard composes")
        XCTAssertTrue(bold.accessibilityTraits.contains(.notEnabled), "VoiceOver reads it dimmed")
        XCTAssertTrue(bold.accessibilityTraits.contains(.selected), "and still On")
        for item in SlidesKeyboardBar.Item.allCases { XCTAssertNotNil(UIImage(systemName: item.symbol), item.rawValue) }
    }

    private static func cluster(_ bar: SlidesKeyboardBar) -> [String] { bar.clusterButtons.compactMap(\.accessibilityIdentifier) }

    /// The rail tools the keyboard covers are in the bar, Ask Senko first, and follow the commands' state.
    func testTheDroppedRailToolsAreInTheBar() throws {
        let bar = SlidesKeyboardBar()
        var ran: [ShellRail.Tool] = []
        var hid = 0
        bar.onTool = { ran.append($0) }
        bar.onHide = { hid += 1 }
        bar.cluster = .init(dropped: [.redo, .ask], canUndo: true, canRedo: false)
        XCTAssertEqual(Self.cluster(bar), ["office.keyboard.ask", "office.keyboard.redo", "office.keyboard.hide"])
        func item(_ id: String) throws -> UIButton { try XCTUnwrap(bar.clusterButtons.first { $0.accessibilityIdentifier == id }, id) }
        XCTAssertFalse(try item("office.keyboard.redo").isEnabled)
        bar.cluster.canRedo = true
        XCTAssertTrue(try item("office.keyboard.redo").isEnabled, "made again when the state changes")
        for id in ["office.keyboard.ask", "office.keyboard.redo", "office.keyboard.hide"] {
            try item(id).sendActions(for: .primaryActionTriggered)
        }
        XCTAssertEqual(ran, [.ask, .redo])
        XCTAssertEqual(hid, 1)
        bar.cluster = .init()
        XCTAssertEqual(Self.cluster(bar), ["office.keyboard.hide"])
    }

    /// Every item is in the bar at its full size, none in the toolbar's "more", at a small phone's widths, on Duo's outer
    /// screen (382 clear of the rail) and on a phone; what the formatting row has no room for shows as part of a button.
    func testNothingOverflowsBesideTheCluster() throws {
        let window = hosting.host(Color.clear, width: 402)
        for width in [CGFloat(320), 375, 382, 402] {
            for dropped in [[], [.ask], [.redo, .ask], [.undo, .redo, .ask]] as [[ShellRail.Tool]] {
                let label = "\(width) \(dropped)"
                let bar = SlidesKeyboardBar()
                bar.cluster = .init(dropped: dropped, canUndo: true, canRedo: true)
                // Low in the window, as on a keyboard: a phone's top inset doesn't reach it.
                bar.frame = CGRect(x: 0, y: 300, width: width, height: 60)
                window.addSubview(bar)
                hosting.settle(window, turns: 2)
                let ids = Set(hosting.elements(in: window).compactMap(SlidesHosting.identifier))
                for id in ["slides.keyboard.bold", "slides.keyboard.numbering"] { XCTAssertTrue(ids.contains(id), "\(label): \(id)") }
                XCTAssertFalse(ids.contains("BottomOverflowBarButtonItem"), "\(label): nothing in more")
                let usable = bar.bounds.inset(by: bar.safeAreaInsets)
                let cluster = bar.clusterButtons.map { $0.convert($0.bounds, to: bar) }
                XCTAssertEqual(cluster.count, dropped.count + 1, label)
                for frame in cluster {
                    XCTAssertGreaterThanOrEqual(frame.width, 44, label)
                    XCTAssertGreaterThanOrEqual(frame.height, 44, label)
                    XCTAssertTrue(usable.contains(frame), "\(label): \(frame) in \(usable)")
                }
                // The first button that isn't whole shows by half.
                let row = try XCTUnwrap(bar.buttons[.bold]?.superview?.superview)
                let shown = row.convert(row.bounds, to: bar)
                XCTAssertLessThanOrEqual(shown.maxX, try XCTUnwrap(cluster.first).minX + 0.5, "\(label): the row ends before the cluster")
                let cut = SlidesKeyboardBar.Item.allCases.compactMap { bar.buttons[$0] }.map { $0.convert($0.bounds, to: bar) }
                    .first { $0.maxX > shown.maxX + 0.5 }
                if let cut {
                    XCTAssertEqual(shown.maxX - cut.minX, 22, accuracy: 0.5, "\(label): half of the next button shows")
                } else {
                    XCTAssertEqual(shown.width, 6 * 44, accuracy: 0.5, "\(label): the whole row")
                }
                bar.removeFromSuperview()
            }
        }
    }

    /// Wherever the row is cut, a button cut in half keeps clear of the first tool.
    func testAGapBeforeTheClusterAtEveryWidth() throws {
        let window = hosting.host(Color.clear, width: 402)
        // Narrow enough to stay clear of a Duo's side rail, whose safe area would take the difference between the widths.
        for width in stride(from: CGFloat(230), to: 318, by: 2) {
            let bar = SlidesKeyboardBar()
            bar.cluster = .init(dropped: [.ask])
            bar.frame = CGRect(x: 0, y: 0, width: width, height: 60)
            window.addSubview(bar)
            hosting.settle(window, turns: 2)
            XCTAssertEqual(bar.safeAreaInsets.right, 0, "\(width)")
            let row = try XCTUnwrap(bar.buttons[.bold]?.superview?.superview)
            let first = try XCTUnwrap(bar.clusterButtons.first)
            XCTAssertGreaterThanOrEqual(first.convert(first.bounds, to: bar).minX - row.convert(row.bounds, to: bar).maxX,
                                        SenkoSpace.s8 - 0.5, "\(width)")
            bar.removeFromSuperview()
        }
    }

    /// Undo and Redo count only while they are in the bar, and a task running changes neither: an autosave leaves the bar's
    /// buttons alone.
    func testASaveLeavesTheClusterAlone() async throws {
        let model = try await hosting.model(textBox: true)
        let every = ShellRail.Tool.allCases
        let none = SlidesKeyboardBar.Cluster(dropped: [], model: model), all = SlidesKeyboardBar.Cluster(dropped: every, model: model)
        XCTAssertEqual(none, SlidesKeyboardBar.Cluster())
        XCTAssertTrue(all.canUndo, "the text box can be undone")
        let bar = SlidesKeyboardBar()
        bar.cluster = all
        let buttons = bar.clusterButtons
        model.busy = true
        bar.cluster = SlidesKeyboardBar.Cluster(dropped: every, model: model)
        XCTAssertEqual(bar.clusterButtons, buttons, "the same buttons")
        model.busy = false
    }

    func testAButtonAsksForItsFormat() throws {
        let bar = SlidesKeyboardBar()
        var asked: [String] = []
        bar.onFormat = { asked.append($0) }
        bar.refresh(SlideSelectionFormat(), enabled: true)
        try XCTUnwrap(bar.buttons[.bullets]).sendActions(for: .primaryActionTriggered)
        try XCTUnwrap(bar.buttons[.strike]).sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(asked, ["format.bullets", "format.strikethrough"])
    }

    /// The bar is refreshed on every SwiftUI update but only redraws on a change: the same state twice keeps it, a new
    /// state (another item On, enabled again) is applied.
    func testRefreshAppliesOnlyChangesButAppliesEveryChange() throws {
        let bar = SlidesKeyboardBar()
        let bold = try XCTUnwrap(bar.buttons[.bold]), italic = try XCTUnwrap(bar.buttons[.italic])
        var a = SlideSelectionFormat()
        a.kind = .text
        a.bold = true
        var b = a
        b.bold = false
        b.italic = true
        bar.refresh(a, enabled: true)
        bold.accessibilityValue = "untouched"
        bar.refresh(a, enabled: true)
        XCTAssertEqual(bold.accessibilityValue, "untouched", "the same state: nothing redrawn")
        bar.refresh(b, enabled: true)
        XCTAssertEqual(bold.accessibilityValue, "Off")
        XCTAssertFalse(bold.accessibilityTraits.contains(.selected))
        XCTAssertEqual(italic.accessibilityValue, "On")
        XCTAssertTrue(italic.accessibilityTraits.contains(.selected))
        bar.refresh(b, enabled: false)
        XCTAssertFalse(italic.isEnabled)
        bar.refresh(b, enabled: true)
        XCTAssertTrue(italic.isEnabled, "enabled again after the model is free")
        XCTAssertFalse(italic.accessibilityTraits.contains(.notEnabled))
        XCTAssertTrue(italic.accessibilityTraits.contains(.selected))
    }

    /// Large text: the glyphs keep their size (the row fits a phone); each button shows its name in the large content
    /// viewer instead, and keeps a 44-pt target. Dark mode: the bar and the buttons resolve to the dark tokens.
    func testTheBarStaysUsableAtTheLargestTextSize() throws {
        let window = hosting.host(Color.clear, width: 402)
        func bar(_ size: UIContentSizeCategory) -> SlidesKeyboardBar {
            let bar = SlidesKeyboardBar()
            bar.frame = CGRect(x: 0, y: 0, width: 402, height: 60)
            window.addSubview(bar)
            bar.traitOverrides.preferredContentSizeCategory = size
            var format = SlideSelectionFormat()
            format.kind = .text
            format.bold = true
            bar.refresh(format, enabled: true)
            bar.layoutIfNeeded()
            return bar
        }
        let standard = bar(.large), largest = bar(.accessibilityExtraExtraExtraLarge)
        defer { standard.removeFromSuperview(); largest.removeFromSuperview() }
        for item in SlidesKeyboardBar.Item.allCases {
            let button = try XCTUnwrap(largest.buttons[item]), regular = try XCTUnwrap(standard.buttons[item])
            button.layoutIfNeeded()
            regular.layoutIfNeeded()
            XCTAssertGreaterThanOrEqual(button.bounds.width, SlidesKeyboardBar.target, item.rawValue)
            XCTAssertGreaterThanOrEqual(button.bounds.height, SlidesKeyboardBar.target, item.rawValue)
            XCTAssertEqual(button.bounds.size, regular.bounds.size, "\(item.rawValue): the glyph does not grow")
            XCTAssertTrue(button.showsLargeContentViewer, item.rawValue)
            XCTAssertEqual(button.largeContentTitle, item.title)
        }
        XCTAssertTrue(largest.interactions.contains { $0 is UILargeContentViewerInteraction }, "the bar shows the viewer on a long press")
        XCTAssertEqual(largest.clusterButtons.last?.largeContentTitle, "Hide Keyboard", "Hide Keyboard's name in the viewer")

        let dark = UITraitCollection(userInterfaceStyle: .dark), light = UITraitCollection(userInterfaceStyle: .light)
        let surface = UIColor(SenkoColor.surface)
        let background = try XCTUnwrap(largest.standardAppearance.backgroundColor)
        XCTAssertEqual(background.resolvedColor(with: dark), surface.resolvedColor(with: dark), "the dark surface, not glass")
        XCTAssertEqual(background.resolvedColor(with: light), surface.resolvedColor(with: light))
        XCTAssertNotEqual(background.resolvedColor(with: dark), background.resolvedColor(with: light))
        let on = try XCTUnwrap(largest.buttons[.bold]?.configuration?.baseForegroundColor)
        XCTAssertEqual(on.resolvedColor(with: dark), UIColor(SenkoColor.ember).resolvedColor(with: dark), "On is ember in dark mode")
        let off = try XCTUnwrap(largest.buttons[.italic]?.configuration?.baseForegroundColor)
        XCTAssertEqual(off.resolvedColor(with: dark), UIColor(SenkoColor.ink).resolvedColor(with: dark), "Off is the dark ink")
    }

    /// A second tap before the first format's save finishes is ignored, so a double tap can't toggle twice; ⌘B goes the
    /// same way.
    func testAFormatTapWhileOneIsSavingIsIgnored() async throws {
        var asked: [String] = []
        var gate: CheckedContinuation<Void, Never>?
        let editor = DeckNativeText(text: .constant("Text"), selection: .constant(NSRange(location: 0, length: 4)), composing: .constant(false),
                                    runs: .null, version: 0, format: SlideSelectionFormat(), enabled: true, hardwareKeyboard: false,
                                    onFormat: { id, _ in asked.append(id); await withCheckedContinuation { gate = $0 } })
        let coordinator = editor.makeCoordinator()
        let bold = try XCTUnwrap(coordinator.bar.buttons[.bold])
        bold.sendActions(for: .primaryActionTriggered)
        bold.sendActions(for: .primaryActionTriggered)
        coordinator.format("format.italic")
        for _ in 0..<100 where gate == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(asked, ["format.bold"], "one save while it is pending")
        XCTAssertFalse(bold.isEnabled, "the bar shows the save")
        gate?.resume()
        gate = nil
        for _ in 0..<100 where coordinator.formatting { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(bold.isEnabled)
        bold.sendActions(for: .primaryActionTriggered)
        for _ in 0..<100 where gate == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(asked, ["format.bold", "format.bold"], "free again after the save")
        gate?.resume()
    }

    /// ⌘B, ⌘I and ⌘U (the Format menu) show disabled while the model is busy or the keyboard composes.
    func testTheFormatKeysAreOffWhileBusyOrComposing() throws {
        let window = hosting.host(Color.clear, width: 400)
        let root = try XCTUnwrap(window.rootViewController?.view)
        let view = DeckTextView(frame: CGRect(x: 20, y: 40, width: 300, height: 120))
        view.text = "Text"
        root.addSubview(view)
        defer { _ = view.resignFirstResponder(); view.removeFromSuperview() }
        let keys = [#selector(UIResponderStandardEditActions.toggleBoldface(_:)), #selector(UIResponderStandardEditActions.toggleItalics(_:)),
                    #selector(UIResponderStandardEditActions.toggleUnderline(_:))]
        for key in keys { XCTAssertTrue(view.canPerformAction(key, withSender: nil), "\(key)") }
        view.formatEnabled = false
        for key in keys { XCTAssertFalse(view.canPerformAction(key, withSender: nil), "busy: \(key)") }
        view.formatEnabled = true
        XCTAssertTrue(view.becomeFirstResponder())
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertNotNil(view.markedTextRange)
        for key in keys { XCTAssertFalse(view.canPerformAction(key, withSender: nil), "composing: \(key)") }
        view.unmarkText()
        XCTAssertTrue(view.canPerformAction(keys[0], withSender: nil))
    }

    @Observable fileprivate final class Keyboard { var attached = true }

    fileprivate struct Editor: View {
        let keyboard: Keyboard
        var body: some View {
            DeckNativeText(text: .constant("Text"), selection: .constant(NSRange(location: 0, length: 0)), composing: .constant(false),
                           runs: .null, version: 0, format: SlideSelectionFormat(), enabled: true, hardwareKeyboard: keyboard.attached,
                           onFormat: { _, _ in })
        }
    }

    /// The editor's own path (DeckTextEditor › OfficeHardwareKeyboard.attached › updateUIView): a keyboard that is
    /// attached, detached, attached and detached again takes the bar away and brings the same bar back.
    func testTheEditorFollowsTheKeyboardThroughUpdates() throws {
        let keyboard = Keyboard()
        let window = hosting.host(Editor(keyboard: keyboard), width: 400, height: 300)
        hosting.settle(window)
        func find(_ view: UIView) -> DeckTextView? { (view as? DeckTextView) ?? view.subviews.lazy.compactMap(find).first }
        let view = try XCTUnwrap(find(window))
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        XCTAssertNil(view.inputAccessoryView, "attached: no bar")
        keyboard.attached = false
        hosting.settle(window)
        let bar = try XCTUnwrap(view.inputAccessoryView as? SlidesKeyboardBar, "detached: the bar")
        keyboard.attached = true
        hosting.settle(window)
        XCTAssertNil(view.inputAccessoryView, "attached again: gone")
        keyboard.attached = false
        hosting.settle(window)
        XCTAssertTrue(view.inputAccessoryView === bar, "detached again: the same bar")
    }

    // MARK: The bar follows the caret (re-review: B/I/U/S from the text view; lists from a paragraph sync)

    @Observable fileprivate final class Draft {
        var text = "Bold plain"
        var selection = NSRange(location: 0, length: 0)
        var version = 1.0
        var runs = DeckValue.array([.object(["text": .string("Bold"), "bold": .bool(true)]), .object(["text": .string(" plain")])])
        /// The formats the editor asked for, with their On.
        var asked: [(String, Bool)] = []
    }

    fileprivate struct DraftEditor: View {
        @Bindable var draft: Draft
        var body: some View {
            DeckNativeText(text: $draft.text, selection: $draft.selection, composing: .constant(false), runs: draft.runs,
                           version: draft.version, format: SlideSelectionFormat(), enabled: true, hardwareKeyboard: false,
                           onFormat: { id, on in draft.asked.append((id, on)) })
        }
    }

    private func hostDraft(_ draft: Draft) throws -> (UIWindow, DeckTextView) {
        let window = hosting.host(DraftEditor(draft: draft), width: 400, height: 300)
        hosting.settle(window)
        func find(_ view: UIView) -> DeckTextView? { (view as? DeckTextView) ?? view.subviews.lazy.compactMap(find).first }
        return (window, try XCTUnwrap(find(window)))
    }

    /// Moves the caret as a person does: the view's selection, then its delegate (UIKit calls it for touches and keys).
    private func select(_ view: DeckTextView, _ range: NSRange, in window: UIWindow) {
        view.selectedRange = range
        view.delegate?.textViewDidChangeSelection?(view)
        hosting.settle(window, turns: 2)
    }

    /// Spec §4.3: B/I/U/S show the text at the view's selection, with no model call (the format passed in is all Off):
    /// a caret in the bold word is Bold On; a range that is half bold is Off (mixed reads Off, as in PowerPoint).
    func testTheBarReadsTheTextViewsSelection() throws {
        let draft = Draft()
        let (window, view) = try hostDraft(draft)
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        let bar = try XCTUnwrap(view.inputAccessoryView as? SlidesKeyboardBar)
        let bold = try XCTUnwrap(bar.buttons[.bold])
        select(view, NSRange(location: 2, length: 0), in: window)
        XCTAssertEqual(bold.accessibilityValue, "On", "caret in the bold word")
        XCTAssertEqual(bar.buttons[.italic]?.accessibilityValue, "Off")
        select(view, NSRange(location: 7, length: 0), in: window)
        XCTAssertEqual(bold.accessibilityValue, "Off", "caret in the plain word")
        select(view, NSRange(location: 0, length: 4), in: window)
        XCTAssertEqual(bold.accessibilityValue, "On", "the bold word selected")
        select(view, NSRange(location: 0, length: 7), in: window)
        XCTAssertEqual(bold.accessibilityValue, "Off", "half bold: mixed reads Off")
        let attributed = NSMutableAttributedString(string: "ab", attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue,
                                                                             .strikethroughStyle: NSUnderlineStyle.single.rawValue])
        let local = DeckNativeText.textFormat(attributed, selection: NSRange(location: 0, length: 2), typing: [:])
        XCTAssertTrue(local.underline && local.strike && !local.bold && !local.italic)
    }

    /// A new revision with the same text and runs (a paragraph sync) does not rebuild the view: its storage, selection
    /// and typing attributes stay. New runs (a format) do rebuild it.
    func testASyncWithTheSameTextLeavesTheViewAlone() throws {
        let draft = Draft()
        let (window, view) = try hostDraft(draft)
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        select(view, NSRange(location: 7, length: 0), in: window)
        let marker = NSAttributedString.Key("test.marker")
        view.textStorage.addAttribute(marker, value: true, range: NSRange(location: 0, length: 1))
        draft.version += 1
        hosting.settle(window)
        XCTAssertNotNil(view.textStorage.attribute(marker, at: 0, effectiveRange: nil), "not rebuilt")
        XCTAssertEqual(view.selectedRange, NSRange(location: 7, length: 0), "the caret stays")
        draft.runs = .array([.object(["text": .string("Bold plain"), "bold": .bool(true)])])
        draft.version += 1
        hosting.settle(window)
        XCTAssertNil(view.textStorage.attribute(marker, at: 0, effectiveRange: nil), "new runs: rebuilt")
        XCTAssertEqual(view.selectedRange, NSRange(location: 7, length: 0))
        XCTAssertEqual((view.inputAccessoryView as? SlidesKeyboardBar)?.buttons[.bold]?.accessibilityValue, "On", "the new runs' state")
    }

    /// A caret moved while a sync was in flight is not snapped back when the engine's (older) selection arrives.
    func testACaretMovedDuringASyncIsNotSnappedBack() async throws {
        let model = try await hosting.model(textBox: true)
        await model.beginText()
        await model.saveText("Bold plain", selection: NSRange(location: 0, length: 0))
        XCTAssertNil(model.error)
        let window = hosting.host(DeckTextEditor(model: model), width: 400, height: 500)
        hosting.settle(window)
        func find(_ view: UIView) -> DeckTextView? { (view as? DeckTextView) ?? view.subviews.lazy.compactMap(find).first }
        let view = try XCTUnwrap(find(window))
        XCTAssertEqual(view.text, "Bold plain")
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        select(view, NSRange(location: 7, length: 0), in: window)
        // The engine answers a save sent from an older caret position (the sync's selection).
        await model.saveText("Bold plain", selection: NSRange(location: 2, length: 0))
        XCTAssertNil(model.error)
        hosting.settle(window)
        XCTAssertEqual(view.selectedRange, NSRange(location: 7, length: 0), "the newer caret stays")
    }

    /// Bullets and Numbering are paragraph state from the engine: the caret crossing into a bulleted paragraph syncs the
    /// selection (once per paragraph, not per move), and a sync that meets a busy model waits for it.
    func testTheCaretIntoABulletParagraphShowsBulletsAfterTheSync() async throws {
        XCTAssertEqual(DeckTextEditor.paragraphs("One\nTwo", NSRange(location: 1, length: 0)), DeckTextEditor.paragraphs("One\nTwo", NSRange(location: 3, length: 0)))
        XCTAssertNotEqual(DeckTextEditor.paragraphs("One\nTwo", NSRange(location: 1, length: 0)), DeckTextEditor.paragraphs("One\nTwo", NSRange(location: 5, length: 0)))
        let model = try await hosting.model(textBox: true)
        await model.beginText()
        await model.saveText("One\nTwo", selection: NSRange(location: 5, length: 0), format: "format.bullets")
        XCTAssertNil(model.error)
        XCTAssertTrue(model.selectionFormat.bullets, "the second paragraph is bulleted")
        await model.syncTextSelection("One\nTwo", NSRange(location: 1, length: 0))
        XCTAssertFalse(model.selectionFormat.bullets, "the caret in the first paragraph")
        let revision = model.textDraft["revision"].number
        await model.syncTextSelection("One\nTwo", NSRange(location: 1, length: 0))
        XCTAssertEqual(model.textDraft["revision"].number, revision, "the engine has this selection: nothing sent")
        await model.syncTextSelection("One\nTwo typed", NSRange(location: 13, length: 0))
        XCTAssertEqual(model.textDraft["revision"].number, revision, "unsaved typing: the text save carries the selection")
        model.busy = true
        let sync = Task { await model.syncTextSelection("One\nTwo", NSRange(location: 5, length: 0)) }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(model.selectionFormat.bullets, "still waiting while busy")
        model.busy = false
        await sync.value
        XCTAssertTrue(model.selectionFormat.bullets, "sent once the model is free: Bullets On")
    }

    /// What waits for a save (the caret's sync, the bar's tools) saves next, with the draft's revision: the model is free only
    /// once the draft has the save's own.
    func testASaveIsDoneOnlyOnceItsDraftIsRead() async throws {
        let model = try await hosting.model(textBox: true)
        await model.beginText()
        let before = model.textDraft["revision"].number
        let save = Task { await model.saveText("One", selection: NSRange(location: 3, length: 0)) }
        while !model.busy { await Task.yield() }
        while model.busy { await Task.yield() }
        XCTAssertGreaterThan(model.textDraft["revision"].number, before)
        XCTAssertEqual(model.textDraft["text"].text, "One")
        await save.value
        XCTAssertNil(model.error)
    }

    /// Re-review 2: a save in flight (sent with the caret at A) answers after the caret moved to B in another paragraph,
    /// while B's paragraph sync is still waiting on the busy model. The caret stays at B, and B is then synced.
    func testAnInFlightSaveDoesNotSnapBackACaretWaitingToSync() async throws {
        let model = try await hosting.model(textBox: true)
        await model.beginText()
        await model.saveText("One\nTwo", selection: NSRange(location: 0, length: 0))
        XCTAssertNil(model.error)
        let window = hosting.host(DeckTextEditor(model: model), width: 400, height: 500)
        hosting.settle(window)
        func find(_ view: UIView) -> DeckTextView? { (view as? DeckTextView) ?? view.subviews.lazy.compactMap(find).first }
        let view = try XCTUnwrap(find(window))
        XCTAssertEqual(view.text, "One\nTwo")
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        let b = NSRange(location: 5, length: 0)
        model.busy = true                                   // the earlier save, sent with the caret at A = 0
        select(view, b, in: window)
        hosting.settle(window, turns: 12)                   // past the 300 ms debounce: B's sync now waits on busy
        XCTAssertEqual(model.textDraft["nativeSelection"], .array([.number(0), .number(0)]), "B not sent yet")
        model.busy = false
        await model.saveText("One\nTwo", selection: NSRange(location: 0, length: 0))   // the earlier save answers with A
        hosting.settle(window)
        XCTAssertEqual(view.selectedRange, b, "no snap-back to A")
        for _ in 0..<40 where model.textDraft["nativeSelection"] != .array([.number(5), .number(0)]) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(model.textDraft["nativeSelection"], .array([.number(5), .number(0)]), "then B is synced")
        hosting.settle(window)
        XCTAssertEqual(view.selectedRange, b)
    }

    /// The bar shows Off for a half-bold range, so a tap must make it all bold (PowerPoint's rule). The engine's plain
    /// toggle (no params) follows the range's first character: on "Bold plain" with "Bold" bold it turns all Off. So the
    /// bar sends an explicit On, as the ribbon and SlideKeys do, and that makes the whole range bold.
    func testBoldOnAMixedRangeMakesItAllBold() async throws {
        let model = try await hosting.model(textBox: true)
        await model.beginText()
        let all = NSRange(location: 0, length: 10)
        func bold() -> [Bool] { model.textDraft["runs"].array.filter { !$0["text"].text.isEmpty }.map { $0["bold"].flag } }
        await model.saveText("Bold plain", selection: NSRange(location: 0, length: 4), format: "format.bold")
        XCTAssertNil(model.error)
        XCTAssertEqual(bold(), [true, false])
        await model.saveText("Bold plain", selection: all, format: "format.bold")
        XCTAssertNil(model.error)
        XCTAssertEqual(bold(), [false], "the engine's plain toggle on a mixed range starting bold: all Off")
        await model.saveText("Bold plain", selection: NSRange(location: 0, length: 4), format: "format.bold", on: true)
        await model.saveText("Bold plain", selection: all, format: "format.bold", on: true)
        XCTAssertNil(model.error)
        XCTAssertEqual(bold(), [true], "explicit On: all bold")
        XCTAssertTrue(model.selectionFormat.bold)
    }

    /// The bar sends the opposite of what it shows: a half-bold range (shown Off) asks for On; the bold word (On), Off.
    func testTheBarAsksForTheOppositeOfWhatItShows() async throws {
        let draft = Draft()
        let (window, view) = try hostDraft(draft)
        XCTAssertTrue(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        let bold = try XCTUnwrap((view.inputAccessoryView as? SlidesKeyboardBar)?.buttons[.bold])
        select(view, NSRange(location: 0, length: 7), in: window)
        bold.sendActions(for: .primaryActionTriggered)
        for _ in 0..<50 where draft.asked.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        select(view, NSRange(location: 0, length: 4), in: window)
        for _ in 0..<50 where !bold.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
        view.toggleBoldface(nil)
        for _ in 0..<50 where draft.asked.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(draft.asked.map(\.0), ["format.bold", "format.bold"])
        XCTAssertEqual(draft.asked.map(\.1), [true, false], "mixed → On; bold → Off")
    }
}


