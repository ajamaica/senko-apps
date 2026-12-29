import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The editor's forms on the studio app shell: where they go, what they turn off, what they apply and how they close
/// (VideoForms.swift).
@MainActor
final class VideosFormTests: VideosHostedTestCase {
    /// The strip goes on working beside an open form, until the form holds a change that would be lost: then its Cancel and
    /// Apply come first. The clip's own actions wait for any form, on the context bar and on wide's timeline. Work that is
    /// running turns everything off.
    func testFormLockStillDisablesStripAndClipBar() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        XCTAssertNotNil(hosting.element("videos.context", in: window))
        XCTAssertNil(hosting.element("videos.timeline.split", in: window), "the context bar has it")
        XCTAssertTrue(isOn("videos.tool.audio", in: window))

        model.choose("timeline.trim")
        hosting.settle(window)
        XCTAssertNil(hosting.element("videos.context", in: window))
        XCTAssertTrue(isOn("videos.tool.audio", in: window), "nothing to lose")
        XCTAssertFalse(isOn("studio.panel.apply", in: window), "nor to apply")
        try press("videos.form.timeline.trim.delta.next", in: window)
        for column in [false, true] { XCTAssertTrue(model.shellTools(column: column, actions()).allSatisfy { !$0.enabled }) }
        XCTAssertFalse(isOn("videos.tool.audio", in: window))
        XCTAssertTrue(isOn("studio.panel.apply", in: window))
        XCTAssertEqual(model.shellMenu(actions()).appSection?.rows.map(\.enabled), [false], "it would open another form")
        try press("videos.form.timeline.trim.delta.previous", in: window)
        XCTAssertTrue(isOn("videos.tool.audio", in: window), "back as it was")

        for column in [false, true] {
            model.busy = true
            XCTAssertTrue(model.shellTools(column: column, actions()).allSatisfy { !$0.enabled })
            model.busy = false
        }
        resize(window, to: Self.wide)
        XCTAssertEqual(model.layoutMode, .wide)
        XCTAssertNil(hosting.element("videos.context", in: window))
        XCTAssertFalse(isOn("videos.timeline.duplicate", in: window))
        XCTAssertTrue(isOn("videos.tool.audio", in: window))
        model.closeForms()
        hosting.settle(window, turns: 12)
        XCTAssertTrue(isOn("videos.timeline.duplicate", in: window))
        resize(window, to: Self.phone)
        XCTAssertEqual(model.layoutMode, .compact)
        XCTAssertNotNil(hosting.element("videos.context", in: window))
    }

    /// A tile opens its tool in the panel, another takes its place, and the selected one closes it.
    func testTheStripSwitchesAndClosesTools() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        func selected() -> [String] {
            model.shellTools(column: false, actions()).filter(\.selected).map { String($0.id.dropFirst("videos.tool.".count)) }
        }
        for (tool, title) in [("clip", "Clip"), ("effects", "Add effect"), ("audio", "Audio mixer"), ("tools", "Editing tools")] {
            try press("videos.tool.\(tool)", in: window)
            XCTAssertEqual(selected(), [tool])
            XCTAssertTrue(titled(title, in: window), title)
            XCTAssertNil(presented(in: window), tool)
            XCTAssertNotNil(hosting.element(tool == "effects" || tool == "audio" ? "studio.panel.cancel" : "studio.panel.close", in: window), tool)
        }
        try press("videos.tool.tools", in: window)
        XCTAssertEqual(selected(), [])
        XCTAssertNil(model.shellPanel)
        XCTAssertNotNil(hosting.element("videos.timeline.panel", in: window))
        // Split has no options: it closes what is open and cuts.
        try press("videos.tool.clip", in: window)
        let steps = model.askPast.count
        try press("videos.tool.split", in: window)
        try await wait { model.askPast.count == steps + 1 && !model.busy }
        XCTAssertNil(model.shellPanel)
    }

    // MARK: The panel

    /// A tool's form is in place over the timeline and the context bar: the picture and its bar stay where they were.
    func testAFormReplacesTheWorkspaceOnCompact() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        func frame(_ id: String, line: UInt = #line) throws -> CGRect {
            try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
        }
        let monitor = try frame("videos.monitor"), strip = try frame("videos.tools")
        XCTAssertNil(model.shellPanel)
        model.choose("effects.apply")
        hosting.settle(window)
        XCTAssertEqual(model.shellPanel?.room, .replacesWorkspace)
        XCTAssertNil(presented(in: window))
        XCTAssertEqual(try frame("videos.monitor"), monitor)
        XCTAssertEqual(try frame("videos.tools"), strip)
        let panel = try frame("videos.panel.effects.apply")
        XCTAssertEqual(panel.minY, monitor.maxY + StudioShellMetrics.stageBar, accuracy: 1)
        XCTAssertEqual(panel.maxY, strip.minY, accuracy: 1)
        XCTAssertNil(hosting.element("videos.timeline.panel", in: window))
        XCTAssertNil(hosting.element("videos.context", in: window))
        XCTAssertTrue(isOn("videos.transport.play", in: window), "the viewer's bar stays")
        XCTAssertNotNil(hosting.element("videos.form.effects.apply.effect", in: window))
        try press("studio.panel.cancel", in: window)
        XCTAssertNil(model.selectedCommand)
        XCTAssertNotNil(hosting.element("videos.timeline.panel", in: window))
        // The project's settings aren't a tool: they stay a sheet.
        model.choose("sequence.settings")
        hosting.settle(window)
        XCTAssertNil(model.shellPanel)
        try await wait { presented(in: window) != nil }
        XCTAssertNotNil(hosting.element("studio.panel.cancel", in: window), "the same header")
    }

    func testLandscapeKeepsTheSheet() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model, size: Self.sideways)
        XCTAssertEqual(model.layoutMode, .landscape)
        let timeline = try XCTUnwrap(hosting.element("videos.timeline.panel", in: window)).accessibilityFrame
        model.choose("effects.apply")
        try await wait { presented(in: window) != nil }
        XCTAssertNil(model.shellPanel)
        XCTAssertEqual(hosting.element("videos.timeline.panel", in: window)?.accessibilityFrame ?? timeline, timeline)
        try await wait { hosting.element("studio.panel.cancel", in: window) != nil }
        try closeSheet(in: window)
        try await wait { model.selectedCommand == nil }
    }

    /// The wide inspector has the panel's header over the same form: one rule for its title and buttons.
    func testTheInspectorHasThePanelsHeader() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        model.inspectorTab = .media
        let (hosting, window) = try await host(model, size: Self.wide)
        model.choose("timeline.trim")
        hosting.settle(window)
        XCTAssertEqual(model.inspectorTab, .properties)
        XCTAssertTrue(titled("Trim", in: window))
        let inspector = try XCTUnwrap(hosting.element("videos.inspector", in: window)).accessibilityFrame
        for id in ["studio.panel.cancel", "studio.panel.apply", "videos.form.timeline.trim.delta"] {
            XCTAssertTrue(inspector.contains(try XCTUnwrap(hosting.element(id, in: window), id).accessibilityFrame), id)
        }
        XCTAssertNil(hosting.element("videos.panel.apply", in: window))
        try press("studio.panel.cancel", in: window)
        XCTAssertNil(model.selectedCommand)
        XCTAssertNotNil(hosting.element("videos.inspector.clip", in: window), "the clip again")
        model.toolsOpen = true
        model.toolsPage = .tracking
        hosting.settle(window)
        XCTAssertTrue(titled("Mask tracking", in: window))
        try press("studio.panel.back", in: window)
        XCTAssertTrue(titled("Editing tools", in: window))
        try press("studio.panel.close", in: window)
        XCTAssertFalse(model.toolsOpen)
    }

    /// Unfolding, half folding and folding again keep the open form, its values, the open page of Editing tools and what is
    /// typed there.
    func testFoldKeepsTheOpenForm() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        let places = [(VideosLayoutMode.wide, Self.wide), (.tabletop, Self.inner), (.compact, Self.phone)]
        model.choose("timeline.trim")
        hosting.settle(window)
        for _ in 0..<3 { try press("videos.form.timeline.trim.delta.next", in: window) }
        for (mode, size) in places {
            resize(window, to: size)
            XCTAssertEqual(model.layoutMode, mode)
            XCTAssertEqual(model.selectedCommand?.id, "timeline.trim")
            XCTAssertNil(presented(in: window), "\(mode)")
            // The flat half shows a row or two of it at a time.
            reveal("videos.form.timeline.trim.delta", in: window)
            XCTAssertEqual(hosting.element("videos.form.timeline.trim.delta", in: window)?.accessibilityValue, "+00:00:00:03", "\(mode)")
            XCTAssertTrue(isOn("studio.panel.apply", in: window), "\(mode)")
        }
        model.closeForms()
        model.toolsOpen = true
        model.toolsPage = .allCommands
        hosting.settle(window)
        let search = try XCTUnwrap(field("videos.tools.search", in: window))
        search.becomeFirstResponder()
        search.insertText("mask")
        hosting.settle(window)
        for (mode, size) in places {
            resize(window, to: size)
            XCTAssertEqual(model.toolsPage, .allCommands)
            XCTAssertTrue(titled("All editing commands", in: window), "\(mode)")
            XCTAssertEqual(field("videos.tools.search", in: window)?.text, "mask", "\(mode)")
        }
        let title = try XCTUnwrap(model.overlays.first(where: \.isLayer)), layer = try XCTUnwrap(title.layer)
        model.closeForms()
        model.openTitlePanel(VideoTitleTarget(clip: title.clip, layer: layer))
        for (mode, size) in places {
            resize(window, to: size)
            XCTAssertTrue(model.titlePanelOpen, "\(mode)")
            XCTAssertNotNil(hosting.element("videos.panel.title.text", in: window), "\(mode)")
        }
    }

    /// A title is typed on the picture with its settings open under it; both keep their room over a keyboard on the folded Duo.
    func testTitleTypingKeepsThePanel() async throws {
        let model = try await videosAskEditor(self)
        let (hosting, window) = try await host(model, size: CGSize(width: 466, height: 678))
        model.addTitle()
        try await wait { model.titleEditing != nil }
        XCTAssertEqual(model.titleEditing?.inline, true)
        try await wait { titleField(in: window)?.isFirstResponder == true }
        keyboard(300, in: window)
        XCTAssertNotNil(model.titleEditing)
        XCTAssertTrue(model.titlePanelOpen)
        let monitor = try XCTUnwrap(hosting.element("videos.monitor", in: window)).accessibilityFrame
        let panel = try XCTUnwrap(hosting.element("videos.panel.videos.title", in: window)).accessibilityFrame
        XCTAssertGreaterThanOrEqual(monitor.height, 120)
        XCTAssertGreaterThanOrEqual(panel.height, 119.5)
        XCTAssertLessThanOrEqual(panel.maxY, 378.5)
        XCTAssertNil(hosting.element("videos.tools", in: window), "the strip makes room")
        model.endTitleEditing()
        try await wait { !model.busy }
    }

    /// A setting being typed in is above the keyboard, in every form and on the shortest window: there the picture gives way.
    func testATypedSettingStaysAboveTheKeyboard() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let short = CGSize(width: 375, height: 667)
        for (size, keys, type) in [(short, CGFloat(260), DynamicTypeSize.large), (short, 260, .accessibility3), (Self.phone, 336, .large),
                                   (CGSize(width: 466, height: 678), 300, .large), (Self.inner, 300, .large), (Self.wide, 380, .large)] {
            let name = "\(size) \(type)"
            model.choose("effects.setParam")
            let (hosting, window) = try await host(model, size: size, typeSize: type)
            let list = try XCTUnwrap(formList(in: window), name)
            // The last field there is, up from the form's end.
            var found: UITextField?
            for step in 0..<40 where found == nil {
                let top = -list.adjustedContentInset.top, end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
                list.contentOffset.y = max(top, end - CGFloat(step) * 40)
                hosting.settle(window, turns: 3)
                let shown = list.convert(list.bounds, to: window)
                found = fields(in: list).last { shown.contains($0.convert($0.bounds, to: window)) }
            }
            let typed = try XCTUnwrap(found, name)
            XCTAssertTrue(typed.becomeFirstResponder(), name)
            hosting.settle(window)
            keyboard(keys, in: window)
            try await catchUp(window)
            let row = typed.convert(typed.bounds, to: window), visible = list.convert(list.bounds, to: window)
            XCTAssertTrue(typed.isFirstResponder, name)
            XCTAssertGreaterThanOrEqual(row.minY, visible.minY - 0.5, name)
            XCTAssertLessThanOrEqual(row.maxY, min(visible.maxY, size.height - keys) + 0.5, name)
            typed.resignFirstResponder()
            model.closeForms()
            UserDefaults.standard.removeObject(forKey: "videosDebugKeyboardHeight")
            await hosting.tearDown()
        }
    }

    /// Sharing a file that was waiting comes up over a form in the panel, which isn't a sheet, and leaves it as it was.
    func testShareComesUpOverAForm() async throws {
        let model = try await videosAskEditor(self), file = try finishedFile()
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        model.choose("timeline.trim")
        hosting.settle(window)
        try press("videos.form.timeline.trim.delta.next", in: window)
        model.sharing = file
        try await wait { sharing(in: window) }
        XCTAssertEqual(model.selectedCommand?.id, "timeline.trim")
        try closeSheet(in: window)
        try await wait { model.sharing == nil && presented(in: window) == nil }
        hosting.settle(window)
        XCTAssertEqual(hosting.element("videos.form.timeline.trim.delta", in: window)?.accessibilityValue, "+00:00:00:01")
    }

    /// Apply runs once with what is still being typed; Cancel waits for it. Refused, the form stays with its values and one
    /// message says why.
    func testApplyTakesTheTypedValueAndAFailureKeepsTheForm() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let folder = try VideosWorker.directory().appendingPathComponent(XCTUnwrap(model.projectID).uuidString).path
        func allowWriting(_ allowed: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o755 : 0o555], ofItemAtPath: folder)
        }
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        let (hosting, window) = try await host(model)
        let length = model.selectedClip["durationFrames"].int
        model.choose("timeline.trim")
        hosting.settle(window)
        let typed = try XCTUnwrap(field("videos.form.timeline.trim.delta", in: window))
        typed.becomeFirstResponder()
        try await catchUp(window)
        typed.selectAll(nil)
        typed.insertText("-5")
        try await catchUp(window)
        XCTAssertTrue(isOn("studio.panel.apply", in: window))
        try allowWriting(false)
        try press("studio.panel.apply", in: window)
        try await wait { model.error != nil }
        XCTAssertEqual(model.selectedCommand?.id, "timeline.trim")
        try await wait { presented(in: window) is UIAlertController }
        try allowWriting(true)
        model.error = nil
        try await wait { presented(in: window) == nil && !model.busy }
        hosting.settle(window)
        XCTAssertEqual(hosting.element("videos.form.timeline.trim.delta", in: window)?.accessibilityValue, "−00:00:00:05")
        XCTAssertEqual(model.selectedClip["durationFrames"].int, length)
        XCTAssertFalse(model.formApplying)
        try press("studio.panel.apply", in: window, settles: false)
        XCTAssertTrue(model.formApplying)
        model.cancelForm()
        XCTAssertEqual(model.selectedCommand?.id, "timeline.trim", "it is being applied")
        try await wait { model.selectedCommand == nil && !model.busy }
        XCTAssertNil(model.error)
        XCTAssertFalse(model.formApplying)
        XCTAssertEqual(model.selectedClip["durationFrames"].int, length - 5)
    }

    /// Closing a form goes back to where it was opened: the Clip list, or All editing commands with its search, each where it
    /// was scrolled to.
    func testClosingAFormGoesBackToWhereItWasOpened() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        try press("videos.tool.clip", in: window)
        let clip = try XCTUnwrap(formList(in: window))
        clip.contentOffset.y += 60
        hosting.settle(window)
        let scrolled = clip.contentOffset.y
        try press("videos.clip.trim", in: window)
        XCTAssertTrue(titled("Trim", in: window))
        XCTAssertFalse(titled("Clip", in: window))
        XCTAssertFalse(reachable("videos.clip.trim", in: window), "it waits under the form")
        try press("studio.panel.cancel", in: window)
        XCTAssertTrue(titled("Clip", in: window))
        XCTAssertTrue(reachable("videos.clip.trim", in: window))
        XCTAssertNotNil(clip.window)
        XCTAssertEqual(clip.contentOffset.y, scrolled, accuracy: 0.5)

        try press("videos.tool.tools", in: window)
        model.toolsPage = .allCommands
        hosting.settle(window)
        let search = try XCTUnwrap(field("videos.tools.search", in: window))
        search.becomeFirstResponder()
        search.insertText("mask")
        search.resignFirstResponder()
        hosting.settle(window)
        model.toolsCommand = try await command("masks.add", in: model)
        hosting.settle(window)
        XCTAssertTrue(titled("Create mask", in: window))
        XCTAssertNotNil(hosting.element("studio.panel.apply", in: window))
        try press("studio.panel.cancel", in: window)
        XCTAssertTrue(model.toolsOpen)
        XCTAssertTrue(titled("All editing commands", in: window))
        XCTAssertEqual(field("videos.tools.search", in: window)?.text, "mask")
        try press("studio.panel.back", in: window)
        XCTAssertTrue(titled("Editing tools", in: window))
        try press("studio.panel.close", in: window)
        XCTAssertNil(model.shellPanel)
        model.toolsOpen = true
        XCTAssertNil(model.toolsPage, "it opens at its start")
    }

    /// The picture beside a form can't change which clip the form is for; a title's settings follow the title tapped.
    func testAFormKeepsItsClip() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        try await wait {
            model.overlayKey == VideoOverlayKey(revision: model.snapshot["revision"], time: model.snapshot["sequence"]["playhead"].int)
        }
        let title = try XCTUnwrap(model.overlays.first(where: \.isLayer)), size = CGSize(width: 390, height: 219)
        let quad = model.previewViewQuad(title.quad, size)
        let middle = CGPoint(x: quad.map(\.x).reduce(0, +) / 4, y: quad.map(\.y).reduce(0, +) / 4)
        XCTAssertNotEqual(title.clip, model.askMatte)
        model.choose("timeline.trim")
        model.previewTap(at: middle, in: size)
        model.previewTouchBegan(at: middle, in: size)
        model.previewTouchMoved(to: CGPoint(x: middle.x + 40, y: middle.y), in: size)
        XCTAssertNotEqual(model.previewDrag?.item.clip, title.clip, "the form's own clip, or nothing")
        model.previewTouchEnded(at: middle, in: size)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(model.selectedClip["clip"].int, model.askMatte)
        model.openClipMenu(model.askMatte, preview: true)
        XCTAssertNil(model.clipMenu)
        XCTAssertTrue(model.editingBlocked)
        model.closeForms()
        XCTAssertFalse(model.editingBlocked)
        model.show(.clip)
        XCTAssertTrue(model.editingBlocked, "Delete and the other keys wait for the Clip panel too")
        model.closeForms()
        model.previewTap(at: middle, in: size)
        try await wait { model.selectedClip["clip"].int == title.clip }
    }

    // MARK: What is being typed

    /// Apply takes a number still being typed after a fold has taken its field away.
    func testApplyTakesWhatWasTypedBeforeAFold() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model, size: Self.wide)
        model.choose("effects.setParam")
        hosting?.settle(window)
        let (typed, param) = try lastField(in: window)
        XCTAssertNotEqual(value(of: param, in: model), 1)
        try await type("1", in: typed, window)
        resize(window, to: Self.phone)
        XCTAssertNil(field("videos.form.effects.setParam.\(param).value", in: window), "the new list starts at its top")
        XCTAssertTrue(isOn("studio.panel.apply", in: window))
        try press("studio.panel.apply", in: window)
        try await wait { model.selectedCommand == nil && !model.busy }
        XCTAssertNil(model.error)
        XCTAssertEqual(value(of: param, in: model), 1)
        XCTAssertEqual(model.askPast.last?.hasPrefix("Edit "), true)
    }

    /// Text that isn't a value stops Apply: it applies nothing, says why and brings the field back into view.
    func testApplyStopsAtTextThatIsNotAValue() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model, size: Self.wide)
        model.choose("effects.setParam")
        hosting?.settle(window)
        let steps = model.askPast, first = try XCTUnwrap(fields(in: XCTUnwrap(formList(in: window))).first)
        try await type("9", in: first, window)
        first.resignFirstResponder()
        try await catchUp(window)
        XCTAssertTrue(model.formChangeWaits)
        let (typed, param) = try lastField(in: window)
        try await type("abc", in: typed, window)
        for size in [Self.wide, Self.phone] {
            resize(window, to: size)
            try press("studio.panel.apply", in: window)
            try await wait { model.error != nil }
            XCTAssertEqual(model.error, "Enter a finite number within range.")
            XCTAssertEqual(model.selectedCommand?.id, "effects.setParam")
            XCTAssertEqual(model.askPast, steps, "nothing is applied")
            try await wait { presented(in: window) is UIAlertController }
            model.error = nil
            try await wait { presented(in: window) == nil }
            try await catchUp(window)
            let list = try XCTUnwrap(formList(in: window)), shown = list.convert(list.bounds, to: window)
            let row = try XCTUnwrap(field("videos.form.effects.setParam.\(param).value", in: window))
            XCTAssertEqual(row.text, "abc")
            XCTAssertTrue(shown.contains(row.convert(row.bounds, to: window)), "in view")
        }
        let row = try XCTUnwrap(field("videos.form.effects.setParam.\(param).value", in: window))
        try await type("1", in: row, window)
        try press("studio.panel.apply", in: window)
        try await wait { model.selectedCommand == nil && !model.busy }
        XCTAssertEqual(value(of: param, in: model), 1)
        XCTAssertEqual(model.askPast.count, steps.count + 1)
    }

    /// A tool that writes at once writes what is being typed when it closes, whatever closes it, as one step; text that
    /// isn't a value is dropped.
    func testAToolWritesWhatIsBeingTypedWhenItCloses() async throws {
        let model = try await videosAskEditor(self)
        let layer = try XCTUnwrap(model.overlays.first(where: \.isLayer)), title = VideoTitleTarget(clip: layer.clip, layer: try XCTUnwrap(layer.layer))
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model)
        func typeSize(_ text: String) async throws {
            model.openTitlePanel(title)
            hosting?.settle(window)
            reveal("videos.panel.title.size.value", in: window)
            try await type(text, in: XCTUnwrap(field("videos.panel.title.size.value", in: window)), window)
        }
        func typeSpeed(_ text: String) async throws {
            model.show(.clip)
            hosting?.settle(window)
            reveal("videos.clip.speed.value", in: window)
            try await type(text, in: XCTUnwrap(field("videos.clip.speed.value", in: window)), window)
        }
        var steps = model.askPast.count
        func written(_ count: Int = 1, _ line: UInt = #line, _ done: @escaping () -> Bool) async throws {
            steps += count
            try await wait({ model.askPast.count >= steps && !model.busy && done() }, line: line)
            try await catchUp(window)
            XCTAssertEqual(model.askPast.count, steps, line: line)
            XCTAssertNil(model.error, line: line)
        }

        try await typeSize("80")
        XCTAssertTrue(isOn("videos.tool.audio", in: window), "nothing would be lost")
        try press("studio.panel.close", in: window)
        try await written { model.titleParam(title, "size").double == 80 }
        try await typeSize("60")
        try press("videos.tool.audio", in: window)
        XCTAssertEqual(model.selectedCommand?.id, "mixer.setStrip")
        try await written { model.titleParam(title, "size").double == 60 }
        try await typeSize("large")
        try press("studio.panel.close", in: window)
        try await written(0) { model.titleParam(title, "size").double == 60 }

        try await typeSpeed("200")
        try press("studio.panel.close", in: window)
        try await written { model.clipSpeedPercent == 200 }
        try await typeSpeed("150")
        try press("videos.clip.trim", in: window)
        try await written { model.clipSpeedPercent == 150 }
        // Split cuts the clip that has its new speed.
        try await typeSpeed("100")
        try press("videos.tool.split", in: window)
        try await written(2) { model.askVideo.array.first?["items"].array.count == 2 }
        XCTAssertEqual(model.clipSpeedPercent, 100)
        try await typeSpeed("125")
        await model.prepareForAsk()
        try await written { model.clipSpeedPercent == 125 }
    }

    /// A speed half typed goes along on a fold, and is written to the clip it was typed for.
    func testAFoldKeepsAHalfTypedSpeed() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model)
        model.show(.clip)
        hosting?.settle(window)
        reveal("videos.clip.speed.value", in: window)
        let folded = try XCTUnwrap(field("videos.clip.speed.value", in: window))
        try await type("15", in: folded, window)
        XCTAssertTrue(model.formChangeWaits)
        resize(window, to: Self.wide)
        XCTAssertNil(model.openPanel)
        XCTAssertTrue(model.formChangeWaits)
        try await wait { folded.window == nil && field("videos.clip.speed.value", in: window)?.isFirstResponder == true }
        let speed = try XCTUnwrap(field("videos.clip.speed.value", in: window))
        XCTAssertEqual(speed.text, "15")
        speed.insertText("0")
        try await catchUp(window)
        let matte = model.askMatte, title = try XCTUnwrap(model.overlays.first(where: \.isLayer)).clip
        await model.run("timeline.select", ["clips": .array([.integer(title)])])?.value
        try await wait { model.clipItem(.integer(matte))?["speed"].double == 1.5 && !model.busy }
        try await catchUp(window)
        XCTAssertEqual(model.selectedClip["clip"].int, title)
        XCTAssertEqual(model.clipSpeedPercent, 100, "the other clip has its own")
        XCTAssertFalse(model.formChangeWaits)

        // Folding away from the inspector closes the clip's list.
        reveal("videos.clip.speed.value", in: window)
        try await type("50", in: XCTUnwrap(field("videos.clip.speed.value", in: window)), window)
        resize(window, to: Self.phone)
        try await wait { model.clipSpeedPercent == 50 && !model.busy }
        XCTAssertNil(model.error)
    }

    /// The editor's Close saves what is being typed in a tool.
    func testCloseSavesWhatIsBeingTyped() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let project = try await videosAskFixtureProject(model)
        let (_, window) = try await host(model)
        model.show(.clip)
        hosting?.settle(window)
        reveal("videos.clip.speed.value", in: window)
        try await type("200", in: XCTUnwrap(field("videos.clip.speed.value", in: window)), window)
        let left = await model.leave()
        XCTAssertTrue(left)
        let worker = VideosWorker()
        let opened = try await worker.open(project)
        XCTAssertEqual(opened["sequence"]["video"].array.first?["items"].array.first?["speed"].double, 2)
        try await worker.close()
    }

    // MARK: What typed text belongs to

    /// Another type takes the length still being typed: the new transition has it, and nothing goes on waiting.
    func testATransitionsNewTypeTakesTheTypedLength() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        await model.run("playhead.set", ["frame": .integer(72)])?.value
        await model.run("sequence.addEdit")?.value
        let (_, window) = try await host(model)
        let second = try XCTUnwrap(model.askVideo.array.first?["items"].array.last)["clip"].int
        model.applyTransition(clip: second, edge: .in)
        try await wait { model.transitionPanelOpen && !model.busy }
        XCTAssertNil(model.error)
        try await catchUp(window)
        let target = try XCTUnwrap(model.transitionPanelTarget)
        let type = model.transition(target)?["effect"].text == "push" ? "slide" : "push"
        func frames() -> Int64? { model.transition(target).map { $0["duration"].int / max(1, model.ticksPerFrame) } }
        XCTAssertNotEqual(frames(), 12)
        try await self.type("12", in: XCTUnwrap(field("videos.panel.transition.duration.value", in: window)), window)
        model.setTransitionType(target, effect: type)
        try await wait { model.transition(target)?["effect"].text == type && !model.busy && model.titleQueue == nil }
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertTrue(isOn("videos.undo", in: window))
        try press("studio.panel.close", in: window)
        try await catchUp(window)
        try await wait { !model.busy && model.titleQueue == nil }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.transition(target)?["effect"].text, type)
        XCTAssertEqual(frames(), 12)
    }

    /// A number typed for one mask never goes to the next one picked, though a fold took its field away.
    func testAnotherMaskNeverTakesTheTypedNumber() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        for shape in ["rectangle", "ellipse"] {
            await model.run("masks.add", ["clip": .integer(model.askMatte), "shape": .string(shape), "effect": .string("opacity"),
                                          "center": .array([.integer(640), .integer(360)]), "size": .array([.integer(200), .integer(120)])])?.value
        }
        let masks = model.snapshot["masks"]["masks"].array
        XCTAssertEqual(masks.count, 2)
        let (_, window) = try await host(model, size: Self.wide)
        model.choose("masks.set")
        hosting?.settle(window)
        let selection = "masks.set/mask.selection"
        let first = try XCTUnwrap(model.drafts.value(for: selection, as: String.self))
        let other = try XCTUnwrap(masks.map { "\($0["effect"].int)-\($0["mask"].int)" }.first { $0 != first })
        reveal("videos.form.masks.set.feather.value", in: window)
        try await type("33", in: XCTUnwrap(field("videos.form.masks.set.feather.value", in: window)), window)
        resize(window, to: Self.phone)
        try await catchUp(window)
        XCTAssertTrue(model.formChangeWaits, "a fold keeps it")
        let steps = model.askPast
        model.drafts.set(selection, other)
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertFalse(isOn("studio.panel.apply", in: window))
        model.applyForm()
        try await settled(model, window)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.askPast, steps)
        XCTAssertEqual(model.snapshot["masks"]["masks"].array.map { $0["feather"].double }, masks.map { $0["feather"].double })
    }

    /// Nor does one typed for an effect go to another: one with the same setting, or one without it.
    func testAnotherEffectNeverTakesTheTypedNumber() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        await model.run("effects.apply", ["clips": .array([.integer(model.askMatte)]), "effect": .string("tint")])?.value
        let (_, window) = try await tintedForm(model)
        let effects = model.selectedClip["effects"].array, steps = model.askPast
        XCTAssertEqual(effects.filter { $0["effect"].text == "tint" }.count, 2)
        let tint = try XCTUnwrap(effects.firstIndex { $0["effect"].text == "tint" })
        let plain = try XCTUnwrap(effects.firstIndex { $0["effect"].text != "tint" })
        for other in [tint, plain] {
            model.closeForms()
            hosting?.settle(window)
            resize(window, to: Self.wide)
            model.choose("effects.setParam")
            hosting?.settle(window)
            let (typed, param) = try lastField(in: window)
            XCTAssertEqual(effects[other]["params"][param] == .null, other == plain)
            try await type("30", in: typed, window)
            resize(window, to: Self.phone)
            try await catchUp(window)
            XCTAssertTrue(model.formChangeWaits, "a fold keeps it")
            model.drafts.set("effects.setParam/effectControls.index", other)
            try await catchUp(window)
            XCTAssertFalse(model.formChangeWaits)
            XCTAssertFalse(isOn("studio.panel.apply", in: window))
            model.applyForm()
            try await settled(model, window)
            XCTAssertNil(model.error)
            XCTAssertEqual(model.askPast, steps)
            XCTAssertEqual(model.selectedClip["effects"].array, effects)
            model.error = nil
        }
    }

    /// A field that still has the keyboard when its effect goes leaves nothing in the one that takes its place.
    func testAFieldLeftByItsEffectWritesNothing() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        await model.run("effects.apply", ["clips": .array([.integer(model.askMatte)]), "effect": .string("tint")])?.value
        let (_, window) = try await tintedForm(model)
        let (typed, param) = try lastField(in: window), id = "videos.form.effects.setParam.\(param).value"
        try await type("30", in: typed, window)
        XCTAssertTrue(typed.isFirstResponder)
        await model.run("edit.undo")?.value
        try await catchUp(window)
        fields(in: window).first(where: \.isFirstResponder)?.resignFirstResponder()
        try await catchUp(window)
        XCTAssertEqual(model.selectedClip["effects"].array.filter { $0["effect"].text == "tint" }.count, 1)
        XCTAssertEqual(model.selectedCommand?.id, "effects.setParam")
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertFalse(isOn("studio.panel.apply", in: window))
        XCTAssertNotEqual(field(id, in: window)?.text?.hasPrefix("30"), true)
    }

    /// Another tab of the inspector takes the Clip list away: what is being typed there is written, and Undo is back.
    func testAnotherInspectorTabWritesWhatIsBeingTyped() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model, size: Self.wide)
        let steps = model.askPast.count
        reveal("videos.clip.speed.value", in: window)
        try await type("150", in: XCTUnwrap(field("videos.clip.speed.value", in: window)), window)
        XCTAssertTrue(model.formChangeWaits)
        XCTAssertFalse(isOn("videos.undo", in: window))
        try press("videos.inspector.tab.media", in: window)
        try await wait { model.askPast.count == steps + 1 && !model.busy }
        try await catchUp(window)
        XCTAssertEqual(model.clipSpeedPercent, 150)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertTrue(isOn("videos.undo", in: window))
        XCTAssertNil(model.error)
    }

    /// A form with Apply takes it among its changes, which another tab keeps: Undo waits there too, until Apply or Cancel. Text
    /// that isn't a value is no change.
    func testAnotherInspectorTabKeepsAFormsTypedNumber() async throws {
        let model = try await videosAskEditor(self)
        let (_, window) = try await tintedForm(model)
        resize(window, to: Self.wide)
        for (text, end) in [("30", "cancel"), ("abc", "cancel"), ("30", "apply")] {
            let taken = text == "30"
            if model.selectedCommand == nil { model.choose("effects.setParam") }
            hosting?.settle(window)
            let (typed, param) = try lastField(in: window), before = value(of: param, in: model)
            XCTAssertNotEqual(before, 30)
            try await type(text, in: typed, window)
            XCTAssertFalse(isOn("videos.undo", in: window))
            try press("videos.inspector.tab.media", in: window)
            try await catchUp(window)
            XCTAssertFalse(model.drafts.isTyping("effects.setParam"))
            XCTAssertEqual(model.formChangeWaits, taken, text)
            XCTAssertEqual(model.closingLosesChange, taken, text)
            XCTAssertEqual(isOn("videos.undo", in: window), !taken, text)
            XCTAssertEqual(isOn("videos.tool.audio", in: window), !taken, text)
            try press("videos.inspector.tab.properties", in: window)
            try await catchUp(window)
            let values = model.drafts.value(for: "effects.setParam/effectControls.values", as: [String: VideoJSON].self)
            XCTAssertEqual(values?[param]?.double, taken ? 30 : before, text)
            XCTAssertEqual(model.formChangeWaits, taken, text)
            XCTAssertEqual(isOn("studio.panel.apply", in: window), taken, text)
            try press("studio.panel.\(end)", in: window)
            try await wait { model.selectedCommand == nil && !model.busy }
            try await catchUp(window)
            XCTAssertFalse(model.formChangeWaits)
            XCTAssertTrue(isOn("videos.undo", in: window))
            XCTAssertNil(model.error)
            XCTAssertEqual(value(of: param, in: model), end == "apply" ? 30 : before)
        }
    }

    /// Exact values closed over a number being typed: the form takes it.
    func testClosingExactValuesTakesWhatIsBeingTyped() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model)
        model.exactValuesExpanded = true
        model.choose("masks.add")
        hosting?.settle(window)
        reveal("videos.form.masks.add.center.x.value", in: window)
        try await type("10", in: XCTUnwrap(field("videos.form.masks.add.center.x.value", in: window)), window)
        model.exactValuesExpanded = false
        try await catchUp(window)
        XCTAssertFalse(model.drafts.isTyping("masks.add"))
        XCTAssertEqual(model.drafts.value(for: "masks.add/mask.centerX", as: Double.self), 10)
        XCTAssertTrue(model.formChangeWaits, "it is a change now")
    }

    /// The mixer's strips are no different.
    func testAnotherStripNeverTakesTheTypedNumber() async throws {
        let model = try await videosAskEditor(self)
        let (_, window) = try await host(model)
        model.choose("mixer.setStrip")
        hosting?.settle(window)
        let strips = model.snapshot["mixer"]["strips"].array, selection = "mixer.setStrip/mixer.strip"
        let first = try XCTUnwrap(model.drafts.value(for: selection, as: String.self))
        let other = try XCTUnwrap(strips.first { $0["ref"].text != first })["ref"].text
        reveal("videos.form.mixer.setStrip.volumeDb.value", in: window)
        try await type("3", in: XCTUnwrap(field("videos.form.mixer.setStrip.volumeDb.value", in: window)), window)
        model.drafts.set(selection, other)
        try await catchUp(window)
        fields(in: window).first(where: \.isFirstResponder)?.resignFirstResponder()
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertFalse(isOn("studio.panel.apply", in: window))
    }

    /// The keyframe page: its own Apply takes the number still being typed; another keyframe, or leaving the page, drops it.
    func testTheKeyframePageEndsWhatIsBeingTyped() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let param = try XCTUnwrap(model.selectedClip["effects"].array.first?["params"].object.keys.sorted().first)
        for frame in [0, 48] as [Int64] {
            await model.run("playhead.set", ["frame": .integer(frame)])?.value
            await model.run("effects.addKeyframe", ["clip": .integer(model.askMatte), "effect": .integer(0), "param": .string(param)])?.value
        }
        XCTAssertNil(model.error)
        func keys() -> [Int64] {
            model.selectedClip["effects"].array[0]["params"][param]["points"].array.map { $0["time"].int / max(1, model.ticksPerFrame) }
        }
        XCTAssertEqual(keys(), [0, 48])
        let (hosting, window) = try await host(model, size: Self.wide)
        model.openTools()
        model.toolsPage = .keyframes
        hosting.settle(window)
        let id = "videos.tools.keyframes.frame"
        func typeFrame(_ text: String) async throws {
            // The field of the keyframe chosen before is on its way out.
            try await catchUp(window)
            try await wait { !model.drafts.anyFocused }
            reveal(id, in: window)
            let frame = try XCTUnwrap(field(id, in: window))
            XCTAssertTrue(frame.becomeFirstResponder())
            try await wait { model.drafts.anyFocused }
            try await type(text, in: frame, window)
            XCTAssertTrue(model.formChangeWaits, text)
        }
        try press("videos.tools.keyframes.key.0", in: window)
        try await typeFrame("10")
        try press("videos.tools.keyframes.key.48", in: window)
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertEqual(model.drafts.value(for: "tools/page.keyframes.frame", as: Int64.self), 48)

        try await typeFrame("30")
        model.drafts.set("tools/page.keyframes.interpolation", "linear")
        func apply() -> NSObject? { hosting.elements(in: window).first { $0.accessibilityLabel == "Apply value and interpolation" } }
        let list = try XCTUnwrap(formList(in: window))
        for _ in 0..<20 where apply() == nil {
            list.contentOffset.y += 40
            hosting.settle(window, turns: 2)
        }
        XCTAssertTrue(try XCTUnwrap(apply()).accessibilityActivate())
        try await wait { keys() == [0, 30] && !model.busy }
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertNil(model.error)

        // Another tab of the inspector: the page takes it, and it goes on waiting for the page's Apply.
        try press("videos.tools.keyframes.key.30", in: window)
        try await typeFrame("25")
        try press("videos.inspector.tab.media", in: window)
        try await catchUp(window)
        XCTAssertFalse(model.drafts.isTyping("tools"))
        XCTAssertTrue(model.formChangeWaits)
        XCTAssertFalse(isOn("videos.undo", in: window))
        try press("videos.inspector.tab.properties", in: window)
        try await catchUp(window)
        XCTAssertTrue(model.formChangeWaits)
        XCTAssertEqual(model.drafts.value(for: "tools/page.keyframes.frame", as: Int64.self), 25)

        try await typeFrame("20")
        model.toolsPage = nil
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertEqual(keys(), [0, 30])
    }

    /// Landscape: why Apply stopped is said over the sheet the form is in.
    func testApplySaysWhyOverTheSheet() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (_, window) = try await host(model, size: Self.sideways)
        model.choose("effects.setParam")
        try await wait { presented(in: window).map { !$0.isBeingPresented } ?? false }
        try await catchUp(window)
        let sheet = try XCTUnwrap(presented(in: window))
        let first = try XCTUnwrap(fields(in: sheet.view).first)
        try await type("abc", in: first, window)
        try press("studio.panel.apply", in: window)
        XCTAssertEqual(model.error, "Enter a finite number within range.")
        try await wait { sheet.presentedViewController is UIAlertController }
        XCTAssertIdentical(presented(in: window), sheet, "the form stays")
        model.error = nil
        try await wait { sheet.presentedViewController == nil }
        XCTAssertEqual(model.selectedCommand?.id, "effects.setParam")
        XCTAssertEqual(first.text, "abc")
    }

    // MARK: Undo under a form

    /// Undo and Redo wait for a form's change: they could take away the clip or the effect it is for.
    func testUndoWaitsForAFormsChange() async throws {
        let model = try await videosAskEditor(self)
        let (_, window) = try await tintedForm(model)
        XCTAssertTrue(isOn("videos.undo", in: window))
        try await type("30", in: lastField(in: window).0, window)
        try await catchUp(window)
        for typing in [true, false] {
            XCTAssertTrue(model.formChangeWaits)
            XCTAssertFalse(isOn("videos.undo", in: window), "typing \(typing)")
            XCTAssertFalse(model.shellCommands.canUndo)
            XCTAssertEqual(model.shortcutOutcome(.undo, typing: false), .swallow)
            XCTAssertEqual(model.shortcutOutcome(.redo, typing: false), .swallow)
            XCTAssertEqual(model.shortcutOutcome(.undo, typing: true), .pass, "the field's own")
            fields(in: window).first(where: \.isFirstResponder)?.resignFirstResponder()
            try await catchUp(window)
        }
        try press("studio.panel.cancel", in: window)
        XCTAssertTrue(isOn("videos.undo", in: window))
        XCTAssertEqual(model.shortcutOutcome(.undo, typing: false), .run)
        model.undo()
        try await wait { !model.busy && model.shellCommands.canRedo }
        model.choose("timeline.trim")
        hosting?.settle(window)
        try press("videos.form.timeline.trim.delta.next", in: window)
        XCTAssertFalse(model.shellCommands.canRedo)
    }

    /// An effect taken away by other means takes the changes made to it along: they never go to the one now in its place.
    func testAFormDropsTheChangesOfAnEffectThatWent() async throws {
        let model = try await videosAskEditor(self)
        let (_, window) = try await tintedForm(model)
        let others = model.selectedClip["effects"].array.filter { $0["effect"].text != "tint" }
        let (typed, _) = try lastField(in: window)
        try await type("30", in: typed, window)
        typed.resignFirstResponder()
        try await catchUp(window)
        XCTAssertTrue(isOn("studio.panel.apply", in: window))
        await model.run("edit.undo")?.value
        hosting?.settle(window)
        XCTAssertEqual(model.selectedClip["effects"].array, others)
        XCTAssertEqual(model.selectedCommand?.id, "effects.setParam")
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertFalse(isOn("studio.panel.apply", in: window))

        // Another clip's effects are no better.
        await model.run("edit.redo")?.value
        hosting?.settle(window)
        model.closeForms()
        model.choose("effects.setParam")
        hosting?.settle(window)
        try await type("40", in: lastField(in: window).0, window)
        XCTAssertTrue(model.formChangeWaits)
        let title = try XCTUnwrap(model.overlays.first(where: \.isLayer)).clip
        await model.run("timeline.select", ["clips": .array([.integer(title)])])?.value
        try await catchUp(window)
        XCTAssertFalse(model.formChangeWaits)
    }

    /// Apply never says it is done when none of the change could be written.
    func testApplySaysWhenThereIsNothingToWriteItTo() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        var done = 0
        XCTAssertNil(model.applyEffectParams(["no_such_setting": .number(1)], effect: 0, keyframe: false) { done += 1 })
        XCTAssertEqual(done, 0)
        XCTAssertEqual(model.error, "That did not work. Try again.")
        model.error = nil
        XCTAssertNil(model.applyEffectParams([:], effect: 0, keyframe: false) { done += 1 })
        XCTAssertEqual(done, 1, "nothing was changed")
        XCTAssertNil(model.error)
    }

    // MARK: Helpers

    /// Effect controls on a Tint just added to the color clip.
    private func tintedForm(_ model: VideosModel) async throws -> (SlidesHosting, UIWindow) {
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        await model.run("effects.apply", ["clips": .array([.integer(model.askMatte)]), "effect": .string("tint")])?.value
        XCTAssertNil(model.error)
        XCTAssertTrue(model.selectedClip["effects"].array.contains { $0["effect"].text == "tint" })
        let hosted = try await host(model)
        model.choose("effects.setParam")
        hosted.0.settle(hosted.1)
        return hosted
    }

    private func value(of param: String, in model: VideosModel) -> Double? {
        model.selectedClip["effects"].array.first { $0["params"][param] != .null }?["params"][param]["value"].double
    }

    /// Lets an Apply that could start do so, and end.
    private func settled(_ model: VideosModel, _ window: UIWindow) async throws {
        try await catchUp(window)
        try await Task.sleep(for: .milliseconds(600))
        try await wait { !model.busy }
        try await catchUp(window)
    }

    /// Puts the keyboard in a field and types over what it has.
    private func type(_ text: String, in field: UITextField, _ window: UIWindow) async throws {
        XCTAssertTrue(field.becomeFirstResponder())
        try await catchUp(window)
        field.selectAll(nil)
        field.insertText(text)
        try await catchUp(window)
    }

    /// Effect controls' last number, scrolled to, and the setting it is for.
    private func lastField(in window: UIWindow) throws -> (UITextField, String) {
        let list = try XCTUnwrap(formList(in: window)), prefix = "videos.form.effects.setParam."
        for step in 0..<40 {
            let top = -list.adjustedContentInset.top, end = list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height
            list.contentOffset.y = max(top, end - CGFloat(step) * 40)
            hosting?.settle(window, turns: 3)
            let shown = list.convert(list.bounds, to: window)
            guard let found = fields(in: list).last(where: { shown.contains($0.convert($0.bounds, to: window)) }) else { continue }
            let id = try XCTUnwrap(hosting?.ids(in: window).first {
                $0.hasPrefix(prefix) && $0.hasSuffix(".value") && field($0, in: window) === found
            })
            return (found, String(id.dropFirst(prefix.count).dropLast(".value".count)))
        }
        return try XCTUnwrap(nil, "a number in the form")
    }
}
