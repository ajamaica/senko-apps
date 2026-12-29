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
}
