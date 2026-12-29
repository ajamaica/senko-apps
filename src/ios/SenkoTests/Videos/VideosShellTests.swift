import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Videos on the studio app shell (docs/design/senko-style.md, "Studio app shell"): what the editor puts in the shell's
/// slots, what is off while it can't run, and what a fold leaves alone.
@MainActor
final class VideosShellTests: XCTestCase {
    private var hosting: SlidesHosting?

    override func setUp() async throws { try requireEnglishStrings() }

    override func tearDown() async throws {
        await hosting?.tearDown()
        for key in ["debug.hingePosture", "videosDebugKeyboardHeight", "videosUITestOpen"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    // MARK: The Project menu

    func testMenuTilesAndExportRows() async throws {
        let model = try await videosAskEditor(self)
        var chosen: [String] = [], history = 0, deleted = 0
        let actions = actions(choose: { chosen.append($0) }, history: { history += 1 }, delete: { deleted += 1 })
        let menu = model.shellMenu(actions)
        XCTAssertEqual(menu.tiles, [.share, .export, .copy])
        XCTAssertEqual(menu.sections, [.name, .actions, .app, .document])
        XCTAssertEqual(menu.export.map(\.id), ["prores", "mjpeg", "dnxhr", "gif", "wav", "project"].map { "videos.share.\($0)" },
                       "Share is H.264, Export the others")
        XCTAssertTrue(menu.export.allSatisfy(\.enabled))
        XCTAssertNil(menu.exportNote)
        XCTAssertEqual(menu.tilesOff, [])
        XCTAssertEqual(menu.projectRows.map(\.id), ["videos.menu.history"])

        let section = try XCTUnwrap(menu.appSection)
        XCTAssertEqual(section.rows.map(\.id), ["videos.menu.settings"], "nothing to relink")
        XCTAssertEqual(section.rows[0].value, "1280 × 720 · 24 fps")
        XCTAssertEqual(try XCTUnwrap(menu.info)().map(\.value).prefix(2), ["0:06", "1280 × 720 · 24 fps"])
        XCTAssertNotEqual(try XCTUnwrap(menu.info)()[2].value, "–", "the project is on disk")

        section.rows[0].action()
        try await wait { chosen == ["sequence.settings"] }
        menu.projectRows[0].action()
        XCTAssertEqual(history, 1)
        menu.delete?()
        try await wait { deleted == 1 }
        menu.export.last?.action()
        try await wait { model.sharing != nil }
        XCTAssertNil(model.error)
        model.sharing = nil

        model.missingMedia = [.null, .null]
        let relink = try XCTUnwrap(model.shellMenu(actions).appSection?.rows.last)
        XCTAssertEqual(relink.id, "videos.menu.relink")
        relink.action()
        try await wait { model.toolsOpen }
        model.toolsOpen = false
        model.layoutMode = .wide
        XCTAssertTrue(model.shellMenu(actions).projectRows.isEmpty, "wide has History in its inspector")
    }

    func testEmptySequenceDisablesRenders() async throws {
        let model = VideosModel()
        await model.perform {
            model.snapshot = try await model.worker.create(name: "Empty", preset: "landscape", fps: 30)
            model.open = true
            try await model.update()
        }?.value
        try closeAtTeardown(model)
        let menu = model.shellMenu(actions())
        XCTAssertEqual(menu.tilesOff, [.share])
        XCTAssertEqual(menu.exportNote, "Add a clip to export a video")
        XCTAssertEqual(menu.export.filter(\.enabled).map(\.id), ["videos.share.project"], "the project itself always exports")
        XCTAssertTrue(menu.canDelete)
        XCTAssertEqual(menu.appSection?.rows.map(\.enabled), [true])
    }

    /// The name field renames; Copy saves what is open, says which copy it made and leaves the project open.
    func testMenuRenamesAndCopies() async throws {
        let model = try await videosAskEditor(self)
        let menu = model.shellMenu(actions())
        menu.rename(" Harbor ")
        try await wait { model.projectTitle == "Harbor" && !model.busy }
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .videos, name: "Harbor", state: "Saved"))
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        await model.run("sequence.addEdit")?.value
        let clips = model.askVideo, open = model.projectID, library = try await libraryIDs()
        menu.copy?()
        var made: [UUID] = []
        for _ in 0..<500 where made.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            made = try await libraryIDs().subtracting(library).sorted { $0.uuidString < $1.uuidString }
        }
        removeAtTeardown(made)
        try await wait { !model.busy }
        XCTAssertNil(model.error)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(model.projectID, open)
        XCTAssertEqual(model.projectTitle, "Harbor")
        let copy = VideosWorker()
        let project = try await copy.list().first { $0.id == made.first }
        let opened = try await copy.open(XCTUnwrap(project))
        XCTAssertEqual(opened["project"]["name"].text, "Harbor copy")
        XCTAssertEqual(opened["sequence"]["video"].array.map { $0["items"].array.count }, clips.array.map { $0["items"].array.count },
                       "the copy has the last change")
        try await copy.close()
    }

    /// No room for a copy: it says so, and nothing is left in the library.
    func testCopyNeedsRoom() async throws {
        let model = try await videosAskEditor(self)
        let library = try await libraryIDs()
        do {
            _ = try await model.worker.duplicateOpen(name: "Copy", available: 1)
            XCTFail("a copy with no room for it")
        } catch {
            XCTAssertEqual(error.localizedDescription, "This device is out of space or refused the write. Nothing was kept.")
        }
        let after = try await libraryIDs()
        XCTAssertEqual(after, library)
    }

    /// While Ask Senko holds the project, a command that needs it doesn't run (a note says why) and Undo is off.
    func testMenuWaitsForSenko() async throws {
        let model = try await videosAskEditor(self)
        let holder = NSObject()
        XCTAssertTrue(model.holdForAsk(holder))
        var ran = 0
        let menu = model.shellMenu(actions(choose: { _ in ran += 1 }, delete: { ran += 1 }))
        menu.appSection?.rows[0].action()
        menu.delete?()
        menu.export.last?.action()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(ran, 0)
        XCTAssertNil(model.sharing)
        XCTAssertFalse(model.shellCommands.canUndo)
        XCTAssertTrue(model.shellCommands.canClose, "Close stops Senko")
        model.releaseAsk(holder)
        menu.appSection?.rows[0].action()
        try await wait { ran == 1 }
    }

    /// Work that outlasts the wait: a command says so, and doesn't run when the work ends.
    func testMenuSaysWhenTheProjectIsStillBusy() async throws {
        let model = try await videosAskEditor(self)
        model.idleWaitBound = .milliseconds(100)
        var ran = 0
        model.missingMedia = [.null]
        let menu = model.shellMenu(actions(choose: { _ in ran += 1 }, delete: { ran += 1 }))
        let library = try await libraryIDs()
        let rows = [menu.share, menu.copy, menu.delete] + menu.export.map(\.action) + (menu.appSection?.rows.map(\.action) ?? [])
        XCTAssertEqual(rows.count, 11)
        model.busy = true
        for (index, row) in rows.enumerated() {
            model.error = nil
            try XCTUnwrap(row)()
            try await wait { model.error != nil }
            XCTAssertEqual(model.error, Self.stillWorking, "\(index)")
        }
        model.busy = false
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(ran, 0)
        XCTAssertFalse(model.toolsOpen)
        XCTAssertNil(model.sharing)
        XCTAssertNil(model.progress)
        let after = try await libraryIDs()
        XCTAssertEqual(after, library, "nothing is copied")
    }

    private static let stillWorking = "Videos is still working. Try again in a moment."

    // MARK: The bar

    func testCommandsFollowTheEditor() async throws {
        let model = try await videosAskEditor(self)
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .videos, name: "Transport fixture", state: "Saved"))
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let steps = model.askPast.count
        await model.run("sequence.addEdit")?.value
        XCTAssertEqual(model.askPast.count, steps + 1)
        XCTAssertTrue(model.shellCommands.canUndo)
        model.shellCommands.undo()
        try await wait { model.askPast.count == steps && !model.busy }
        XCTAssertTrue(model.shellCommands.canRedo)
        model.shellCommands.redo()
        try await wait { model.askPast.count == steps + 1 && !model.busy }
        model.busy = true
        XCTAssertFalse(model.shellCommands.canUndo)
        XCTAssertEqual(model.shellDocument.state, "Saved", "a playhead move or a query isn't an edit")
        model.busy = false
        model.askLoadVM = { _ in AIChatViewModel() }
        XCTAssertTrue(model.shellCommands.canAsk)
        model.shellCommands.ask()
        XCTAssertTrue(model.shellCommands.askOpen)
        model.minimizeAsk()
        XCTAssertFalse(model.shellCommands.askOpen)
    }

    /// A change that can't be written is taken back by the engine: the reason shows, and what the title calls saved is saved.
    func testAChangeThatCannotBeWrittenLeavesTheTitleSaved() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let folder = try VideosWorker.directory().appendingPathComponent(XCTUnwrap(model.projectID).uuidString).path
        func allowWriting(_ allowed: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: allowed ? 0o755 : 0o555], ofItemAtPath: folder)
        }
        let tracks = model.snapshot["sequence"]["video"]
        try allowWriting(false)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
        await model.run("sequence.addEdit")?.value
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.snapshot["sequence"]["video"], tracks, "taken back")
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .videos, name: "Transport fixture", state: "Saved"))
        try allowWriting(true)
        model.error = nil
        await model.run("sequence.addEdit")?.value
        XCTAssertNil(model.error)
        XCTAssertNotEqual(model.snapshot["sequence"]["video"], tracks)
        XCTAssertEqual(model.shellDocument.state, "Saved")
    }

    /// A voice-over recording: nothing that would end it or needs the editor is on, and the name and Info stay.
    func testRecordingTurnsOffWhatWouldEndIt() async throws {
        let model = try await videosAskEditor(self)
        model.recordingSince = Date()
        defer { model.recordingSince = nil }
        model.missingMedia = [.null]
        XCTAssertFalse(model.shellCommands.canClose)
        XCTAssertFalse(model.shellCommands.canAsk)
        XCTAssertFalse(model.shellCommands.canUndo || model.shellCommands.canRedo)
        let menu = model.shellMenu(actions())
        XCTAssertEqual(menu.tilesOff, [.share, .export, .copy])
        XCTAssertEqual(menu.appSection?.rows.map(\.enabled), [false, false])
        XCTAssertEqual(menu.projectRows.map(\.enabled), [false])
        XCTAssertFalse(menu.canDelete)
        XCTAssertNotNil(menu.info)
        let left = await model.leave()
        XCTAssertFalse(left)
        XCTAssertTrue(model.open)
        XCTAssertNotNil(model.recordingSince, "it goes on")
    }

    /// Close waits for the running work; when that outlasts the wait the editor stays and says why, and the next Close goes.
    func testCloseWaitsForTheRunningWork() async throws {
        let model = try await videosAskEditor(self)
        model.idleWaitBound = .milliseconds(100)
        let (hosting, window) = try await host(model)
        model.busy = true
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("videos.editor.done", in: window)).accessibilityActivate())
        try await wait { model.error != nil }
        XCTAssertEqual(model.error, Self.stillWorking)
        XCTAssertTrue(model.open)
        model.error = nil
        model.idleWaitBound = .seconds(10)
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("videos.editor.done", in: window)).accessibilityActivate())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(model.open, "it waits")
        model.busy = false
        try await wait { !model.open }
        XCTAssertNil(model.error)
    }

    // MARK: A finished file

    /// A file that is ready while History is up is offered once History closes, and closing Share is the end of it.
    func testAFinishedFileWaitsForHistory() async throws {
        let model = try await videosAskEditor(self), file = try finishedFile()
        UserDefaults.standard.set("history", forKey: "videosUITestOpen")
        let (hosting, window) = try await host(model)
        try await wait { hosting.element("videos.history.done", in: window) != nil }
        model.sharing = file
        hosting.settle(window)
        XCTAssertFalse(sharing(in: window), "History keeps its place")
        try closeSheet(in: window)
        try await wait { sharing(in: window) }
        XCTAssertEqual(model.sharing, file)
        XCTAssertNil(hosting.element("videos.history.done", in: window))
        try closeSheet(in: window)
        try await wait { model.sharing == nil && presented(in: window) == nil }
        hosting.settle(window)
        XCTAssertNil(presented(in: window))
    }

    /// The same behind a form: closing it closes only the form.
    func testAFinishedFileWaitsForAForm() async throws {
        let model = try await videosAskEditor(self), file = try finishedFile()
        let settings = try await command("sequence.settings", in: model)
        let (hosting, window) = try await host(model)
        model.selectedCommand = settings
        try await wait { presented(in: window) != nil }
        model.sharing = file
        hosting.settle(window)
        XCTAssertFalse(sharing(in: window))
        try closeSheet(in: window)
        try await wait { sharing(in: window) }
        XCTAssertNil(model.selectedCommand)
        XCTAssertEqual(model.sharing, file)
        // A form asked for now waits its turn.
        model.selectedCommand = settings
        hosting.settle(window)
        XCTAssertTrue(sharing(in: window), "Share stays once it is up")
        try closeSheet(in: window)
        try await wait { model.sharing == nil && presented(in: window) != nil && !sharing(in: window) }
        XCTAssertEqual(model.selectedCommand?.id, settings.id)
        model.selectedCommand = nil
        try await wait { presented(in: window) == nil }
    }

    /// Unfolding takes History's and a form's sheet down; the file behind it isn't lost, and the form goes on in the inspector.
    func testAFinishedFileOutlivesUnfolding() async throws {
        let model = try await videosAskEditor(self), file = try finishedFile()
        let settings = try await command("sequence.settings", in: model)
        for form in [false, true] {
            if form { UserDefaults.standard.removeObject(forKey: "videosUITestOpen") } else { UserDefaults.standard.set("history", forKey: "videosUITestOpen") }
            let (hosting, window) = try await host(model)
            if form { model.selectedCommand = settings }
            try await wait { presented(in: window) != nil }
            model.sharing = file
            hosting.settle(window)
            resize(window, to: Self.wide)
            XCTAssertEqual(model.layoutMode, .wide)
            try await wait { sharing(in: window) }
            hosting.settle(window)
            XCTAssertEqual(model.sharing, file, "form: \(form)")
            XCTAssertEqual(model.selectedCommand?.id, form ? settings.id : nil)
            XCTAssertEqual(model.inspectorTab, form ? .properties : .history)
            try closeSheet(in: window)
            try await wait { model.sharing == nil && presented(in: window) == nil }
            XCTAssertEqual(model.selectedCommand?.id, form ? settings.id : nil, "it isn't in the sheet")
            await hosting.tearDown()
        }
        model.selectedCommand = nil
    }

    /// An alert that is up when the file is ready keeps its place too.
    func testAFinishedFileWaitsForAnAlert() async throws {
        let model = try await videosAskEditor(self), file = try finishedFile()
        let (hosting, window) = try await host(model)
        model.sayStillWorking()
        try await wait { presented(in: window) is UIAlertController }
        model.sharing = file
        hosting.settle(window)
        XCTAssertTrue(presented(in: window) is UIAlertController)
        model.error = nil
        try await wait { sharing(in: window) }
        XCTAssertEqual(model.sharing, file)
        try closeSheet(in: window)
        try await wait { model.sharing == nil && presented(in: window) == nil }
    }

    /// Close while a file is being made: the project stays open to share it, though History was over the editor, and the next
    /// Close goes.
    func testCloseOffersTheFileItWaitedFor() async throws {
        let model = try await videosAskEditor(self)
        UserDefaults.standard.set("history", forKey: "videosUITestOpen")
        let (hosting, window) = try await host(model)
        try await wait { hosting.element("videos.history.done", in: window) != nil }
        model.share(.project)
        XCTAssertTrue(model.busy)
        XCTAssertTrue(try XCTUnwrap(hosting.element("videos.editor.done", in: window)).accessibilityActivate())
        try await wait { sharing(in: window) }
        XCTAssertTrue(model.open)
        XCTAssertNil(model.error)
        XCTAssertNotNil(model.sharing)
        try closeSheet(in: window)
        try await wait { model.sharing == nil && presented(in: window) == nil }
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("videos.editor.done", in: window)).accessibilityActivate())
        try await wait { !model.open }
        XCTAssertNil(model.error)
    }

    /// "Open in new window" asks the same `leave`: it stays for the file once, with a form's sheet out of the way, and never twice.
    func testLeaveStaysOnceForAFile() async throws {
        let model = try await videosAskEditor(self), file = try finishedFile()
        model.selectedCommand = try await command("sequence.settings", in: model)
        model.perform {
            try await Task.sleep(for: .milliseconds(200))
            model.sharing = file
        }
        var left = await model.leave()
        XCTAssertFalse(left)
        XCTAssertTrue(model.open)
        XCTAssertEqual(model.sharing, file)
        XCTAssertNil(model.selectedCommand)
        XCTAssertNil(model.error)
        left = await model.leave()
        XCTAssertTrue(left)
        XCTAssertFalse(model.open)
        XCTAssertNil(model.error)
    }

    /// Nothing one project had up shows over the next: a file to share, the tools, or Ask Senko.
    func testTheNextProjectStartsWithNothingUp() async throws {
        for deletes in [false, true] {
            let model = try await videosAskEditor(self), file = try finishedFile()
            model.askLoadVM = { _ in AIChatViewModel() }
            model.openAsk()
            XCTAssertTrue(model.askOpen)
            model.toolsOpen = true
            model.sharing = file
            if deletes { await model.deleteOpenProject()?.value } else { model.close() }
            try await wait { !model.open && !model.busy }
            XCTAssertNil(model.error)
            await model.perform {
                model.snapshot = try await model.worker.create(name: "Next", preset: "landscape", fps: 30)
                model.open = true
                try await model.update()
            }?.value
            removeAtTeardown([try XCTUnwrap(model.projectID)])
            XCTAssertNil(model.sharing, "deletes: \(deletes)")
            XCTAssertFalse(model.formOpen)
            XCTAssertFalse(model.askOpen)
            XCTAssertNil(model.askHost)
            let (hosting, window) = try await host(model)
            XCTAssertNil(presented(in: window))
            XCTAssertNil(hosting.element("videos.ask.panel", in: window))
            await hosting.tearDown()
        }
    }

    // MARK: Tools

    func testToolsAreTheSixAndTheColumnHasNoMedia() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([])])?.value
        XCTAssertEqual(model.selectedClip, .null)
        var shown: [VideoPanel] = [], chosen: [String] = []
        var actions = actions(show: { shown.append($0) }, choose: { chosen.append($0) })
        let strip = model.shellTools(column: false, actions)
        XCTAssertEqual(strip.map(\.id), ["media", "clip", "split", "effects", "audio", "tools"].map { "videos.tool.\($0)" })
        XCTAssertEqual(model.shellTools(column: true, actions).map(\.id), strip.dropFirst().map(\.id), "the inspector has a Media tab")
        XCTAssertEqual(strip.filter(\.enabled).map(\.id), ["media", "audio", "tools"].map { "videos.tool.\($0)" }, "the rest need a clip")
        XCTAssertTrue(strip.allSatisfy { $0.enabled == ($0.hint == nil) }, "and say so")
        XCTAssertTrue(strip.allSatisfy { !$0.selected })

        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let tools = model.shellTools(column: false, actions)
        XCTAssertTrue(tools.allSatisfy { $0.enabled && $0.hint == nil })
        for id in ["media", "clip", "effects", "audio"] { tools.first { $0.id == "videos.tool.\(id)" }?.action() }
        XCTAssertEqual(shown, [.media, .clip])
        XCTAssertEqual(chosen, ["effects.apply", "mixer.setStrip"])
        tools.last?.action()
        XCTAssertTrue(model.toolsOpen)
        XCTAssertEqual(model.shellTools(column: false, actions).filter(\.selected).map(\.id), ["videos.tool.tools"])
        model.toolsOpen = false

        actions = self.actions(openPanel: .media)
        XCTAssertEqual(model.shellTools(column: false, actions).filter(\.selected).map(\.id), ["videos.tool.media"])
        // Wide has the clip in the inspector's Properties.
        model.inspectorTab = .properties
        XCTAssertEqual(model.shellTools(column: true, self.actions()).filter(\.selected).map(\.id), ["videos.tool.clip"])
        model.inspectorTab = .media
        XCTAssertTrue(model.shellTools(column: true, self.actions()).allSatisfy { !$0.selected })
    }

    /// The context bar is for the selected clip, and goes with the tools while a form is open; in wide, the timeline's own
    /// clip actions wait too. Work that is running turns the tools off as well.
    func testFormLockStillDisablesStripAndClipBar() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        XCTAssertNotNil(hosting.element("videos.context", in: window))
        XCTAssertNil(hosting.element("videos.timeline.split", in: window), "the context bar has it")
        XCTAssertTrue(isOn("videos.tool.audio", in: window))

        let tint = try await command("effects.apply", in: model)
        for column in [false, true] {
            model.selectedCommand = tint
            XCTAssertTrue(model.shellTools(column: column, actions()).allSatisfy { !$0.enabled })
            model.selectedCommand = nil
            model.toolsOpen = true
            XCTAssertTrue(model.shellTools(column: column, actions()).allSatisfy { !$0.enabled }, "Editing tools is a form")
            model.toolsOpen = false
            model.busy = true
            XCTAssertTrue(model.shellTools(column: column, actions()).allSatisfy { !$0.enabled })
            model.busy = false
        }
        resize(window, to: Self.wide)
        XCTAssertEqual(model.layoutMode, .wide)
        XCTAssertNil(hosting.element("videos.context", in: window))
        XCTAssertTrue(isOn("videos.timeline.duplicate", in: window))
        model.selectedCommand = tint
        hosting.settle(window, turns: 12)
        XCTAssertFalse(isOn("videos.timeline.duplicate", in: window))
        XCTAssertFalse(isOn("videos.tool.audio", in: window))
        resize(window, to: Self.phone)
        XCTAssertEqual(model.layoutMode, .compact)
        XCTAssertNil(hosting.element("videos.context", in: window), "the form's sheet covers its place")
        model.selectedCommand = nil
        hosting.settle(window, turns: 16)
        XCTAssertNotNil(hosting.element("videos.context", in: window))
    }

    // MARK: Forms

    /// The mode is the shared rule's for the room under the bar, whatever the shell adds round it (every case of
    /// src/shared/videos/ui/layout-cases.json).
    func testFormFollowsTheSharedCases() throws {
        let bar = ShellMetrics.bar
        for c in try SlidesSharedCases.json("shared/videos/ui/layout-cases.json").array {
            let crease = c["crease"] == .null ? nil : CGFloat(c["crease"].number)
            let layout = VideosShellLayout(size: CGSize(width: c["width"].number, height: c["height"].number + bar),
                                           keyboard: CGFloat(c["keyboard"].number), crease: crease.map { $0 + bar },
                                           accessibility: c["accessibility"].flag)
            let name = c["name"].text
            XCTAssertEqual(layout.mode.rawValue, c["expect"].text, name)
            switch layout.mode {
            case .compact: XCTAssertEqual(layout.form, .compact, name)
            case .wide: XCTAssertEqual(layout.form, .wide, name)
            case .landscape: XCTAssertEqual(layout.form, .landscape, name)
            case .tabletop:
                let split = c["tabletopSplit"].array.map { CGFloat($0.number) + bar }
                XCTAssertEqual(layout.form, .tabletop(upper: split[0], flatTop: split[1]), name)
                XCTAssertEqual(layout.scrolls, c["tabletopFlatScrolls"].flag, name)
            }
        }
    }

    /// Unfolding, half folding and folding again leave the picture playing in the same player.
    func testAFoldGoesOnPlaying() async throws {
        let model = try await videosAskEditor(self)
        // Longer than the folds take on a slow machine.
        await model.perform {
            let matte = try await model.worker.execute("file.newColorMatte", ["color": .string("#2060c0"), "seconds": .integer(60)])["output"]["item"]
            _ = try await model.worker.execute("timeline.place", ["item": matte, "track": .string("V1"), "audio": .bool(false)])
            try await model.update()
        }?.value
        XCTAssertNil(model.error)
        let (_, window) = try await host(model)
        model.togglePlay()
        XCTAssertTrue(model.isPlaying)
        try await wait { model.playback.engine != nil }
        let engine = model.playback.engine
        for (mode, size) in [(VideosLayoutMode.wide, Self.wide), (.tabletop, Self.inner), (.compact, Self.phone)] {
            resize(window, to: size)
            XCTAssertEqual(model.layoutMode, mode)
            XCTAssertTrue(model.isPlaying, "\(mode)")
            XCTAssertTrue(model.playback.engine === engine, "\(mode): the player goes on")
        }
        _ = model.playback.stop()
    }

    /// The monitor is one view in every form: a title being typed on the picture goes on in the same field.
    func testAFoldKeepsATitleBeingTyped() async throws {
        let model = try await videosAskEditor(self)
        let title = try XCTUnwrap(model.overlays.first(where: \.isLayer))
        let (hosting, window) = try await host(model)
        model.beginTitleTyping(VideoTitleTarget(clip: title.clip, layer: try XCTUnwrap(title.layer)), text: "Senko", inline: true)
        hosting.settle(window)
        let field = try XCTUnwrap(titleField(in: window))
        try await wait { field.isFirstResponder }
        for (mode, size) in [(VideosLayoutMode.wide, Self.wide), (.tabletop, Self.inner), (.compact, Self.phone)] {
            resize(window, to: size)
            XCTAssertEqual(model.layoutMode, mode)
            XCTAssertTrue(titleField(in: window) === field, "\(mode)")
            XCTAssertTrue(field.isFirstResponder, "\(mode): the keys stay")
        }
        model.endTitleEditing()
        try await wait { !model.busy }
    }

    /// Where every zone is, form by form (landscape has its own test): flush, in order, none over another, and the timeline with room for its tracks.
    func testZonesInEveryForm() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model)
        func frame(_ id: String, line: UInt = #line) throws -> CGRect {
            try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
        }
        let bar = try frame("videos.editor.done")
        let monitor = try frame("videos.monitor"), timeline = try frame("videos.timeline.panel"), context = try frame("videos.context")
        let strip = try frame("videos.tools")
        XCTAssertEqual(monitor.minX, 0, accuracy: 0.5)
        XCTAssertEqual(monitor.width, Self.phone.width, accuracy: 0.5, "flush with the window")
        XCTAssertEqual(monitor.height, Self.phone.width * 9 / 16, accuracy: 1, "a 16:9 frame, with no surround")
        XCTAssertEqual(monitor.minY, bar.maxY, accuracy: 0.5)
        XCTAssertEqual(timeline.minY - monitor.maxY, StudioShellMetrics.stageBar, accuracy: 0.5, "the viewer's bar")
        XCTAssertEqual(context.midY, timeline.maxY + StudioShellMetrics.contextBar / 2, accuracy: 1)
        XCTAssertEqual(strip.minY, timeline.maxY + StudioShellMetrics.contextBar, accuracy: 1)
        XCTAssertGreaterThanOrEqual(timeline.height, VideosLayout.compactTimelineMin)
        XCTAssertNil(hosting.element("videos.timeline.addMedia", in: window), "the strip has Media")

        resize(window, to: Self.wide)
        let inspector = try frame("videos.inspector"), under = try frame("videos.timeline.panel"), stage = try frame("videos.monitor")
        XCTAssertEqual(inspector.width, StudioShellMetrics.inspector, accuracy: 0.5)
        XCTAssertEqual(under.minY, inspector.maxY, accuracy: 0.5, "the timeline runs under the inspector")
        XCTAssertEqual(under.maxX, Self.wide.width, accuracy: 0.5)
        XCTAssertEqual(under.minX, StudioShellMetrics.column, accuracy: 0.5)
        XCTAssertEqual(stage.maxX, inspector.minX, accuracy: 0.5)
        XCTAssertNotNil(hosting.element("videos.timeline.addMedia", in: window))

        resize(window, to: Self.inner)
        XCTAssertEqual(model.layoutMode, .tabletop)
        let crease = Self.inner.height / 2, gap = VideosLayout.tabletopCreaseGap
        XCTAssertEqual(try frame("videos.monitor").maxY, crease - gap, accuracy: 1)
        XCTAssertGreaterThanOrEqual(try frame("videos.timecode").minY, crease + gap)
    }

    func testZonesInLandscape() async throws {
        let model = try await videosAskEditor(self)
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        let (hosting, window) = try await host(model, size: Self.sideways)
        func frame(_ id: String, line: UInt = #line) throws -> CGRect {
            try XCTUnwrap(hosting.element(id, in: window), id, line: line).accessibilityFrame
        }
        XCTAssertEqual(model.layoutMode, .landscape)
        let left = try frame("videos.monitor"), right = try frame("videos.timeline.panel"), rail = try frame("videos.tools")
        XCTAssertEqual(left.width, Self.sideways.width * 0.42, accuracy: 0.5)
        XCTAssertEqual(right.minX, left.maxX, accuracy: 0.5)
        XCTAssertEqual(right.maxX, rail.minX, accuracy: 0.5)
        XCTAssertEqual(rail.width, StudioShellMetrics.landscapeRail, accuracy: 0.5)
        XCTAssertNotNil(hosting.element("videos.timeline.duplicate", in: window), "no context bar here")
        XCTAssertNil(hosting.element("videos.timeline.addMedia", in: window), "the rail has Media")
        XCTAssertEqual(rail.maxY, Self.sideways.height, accuracy: 0.5)
    }

    /// A passing notice floats over the monitor and moves nothing; a recording takes its own room.
    func testNoticesAndTheRecording() async throws {
        let model = try await videosAskEditor(self)
        let (hosting, window) = try await host(model)
        func monitor() throws -> CGRect { try XCTUnwrap(hosting.element("videos.monitor", in: window)).accessibilityFrame }
        let resting = try monitor()
        model.showSenkoUpdate()
        hosting.settle(window)
        let undo = try XCTUnwrap(hosting.element("videos.editor.senkoBanner.undo", in: window)).accessibilityFrame
        XCTAssertEqual(try monitor().minY, resting.minY, accuracy: 0.5)
        XCTAssertEqual(try monitor().height, resting.height, accuracy: 0.5)
        XCTAssertTrue(resting.contains(undo), "over the picture")
        model.dismissSenkoUpdate()
        model.recordingSince = Date()
        defer { model.recordingSince = nil }
        hosting.settle(window)
        let stop = try XCTUnwrap(hosting.element("videos.editor.recording.stop", in: window)).accessibilityFrame
        XCTAssertGreaterThanOrEqual(try monitor().minY, stop.maxY, "it lasts, so it covers nothing")
        XCTAssertFalse(isOn("videos.editor.done", in: window))
        XCTAssertFalse(isOn("videos.ask", in: window))
    }

    /// Folded beside the Duo's rail: neither the timeline nor Ask Senko's sheet reaches under it, where the shell's ✕ is.
    /// (A surface that does takes the rail's touches, though its paint is clipped away.)
    func testNothingTakesTheRailsTouches() async throws {
        let model = try await videosAskEditor(self)
        UserDefaults.standard.set("partiallyOpen", forKey: "debug.hingePosture")
        let hosting = SlidesHosting()
        self.hosting = hosting
        try await hosting.waitForScene()
        let size = CGSize(width: 466, height: 678), edge = size.width - 84
        let window = hosting.host(VideosEditor(model: model, sideRailOverride: true) {}.environment(\.windowSize, size), width: size.width,
                                  height: size.height, insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84))
        model.askLoadVM = { _ in AIChatViewModel() }
        model.openAsk()
        try await wait { hosting.settle(window); return hosting.element("videos.ask.panel", in: window) != nil }
        for id in ["videos.monitor", "videos.timeline.panel", "videos.ask.panel"] {
            XCTAssertLessThanOrEqual(try XCTUnwrap(hosting.element(id, in: window), id).accessibilityFrame.maxX, edge + 0.5, id)
        }
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(hosting.element("videos.editor.done", in: window)).accessibilityFrame.minX, edge)
        model.closeAsk()
    }

    /// Large text: the picture stays, the viewer's bar and the timeline scroll under it.
    func testLargeTextScrollsTheBarWithTheTimeline() async throws {
        let model = try await videosAskEditor(self)
        let (hosting, window) = try await host(model, typeSize: .accessibility5)
        XCTAssertEqual(model.layoutMode, .compact)
        let monitor = try XCTUnwrap(hosting.element("videos.monitor", in: window)).accessibilityFrame
        XCTAssertLessThanOrEqual(monitor.height, 200.5)
        XCTAssertGreaterThanOrEqual(monitor.height, 120)
        let play = try XCTUnwrap(hosting.element("videos.transport.play", in: window)).accessibilityFrame
        XCTAssertGreaterThanOrEqual(play.minY, monitor.maxY)
        let strip = try XCTUnwrap(hosting.element("videos.tools", in: window)).accessibilityFrame
        XCTAssertLessThanOrEqual(play.maxY, strip.minY, "in reach without scrolling")
    }

    // MARK: Helpers

    private static let phone = CGSize(width: 390, height: 844), wide = CGSize(width: 1000, height: 1100)
    private static let sideways = CGSize(width: 844, height: 390)
    /// The Duo's inner display, whose posture `host` sets half open.
    private static let inner = CGSize(width: 951, height: 669)

    private func actions(show: @escaping (VideoPanel) -> Void = { _ in }, openPanel: VideoPanel? = nil, choose: @escaping (String) -> Void = { _ in },
                         history: @escaping () -> Void = {}, delete: @escaping () -> Void = {}) -> VideosShellActions {
        VideosShellActions(show: show, openPanel: openPanel, choose: choose, history: history, delete: delete)
    }

    private func command(_ id: String, in model: VideosModel) async throws -> VideoCommand {
        try await wait { !model.commands.isEmpty }
        return try XCTUnwrap(model.commands.first { $0.id == id })
    }

    /// The editor in a window with no insets of its own, whatever the device has.
    private func host(_ model: VideosModel, size: CGSize = phone, typeSize: DynamicTypeSize = .large) async throws -> (SlidesHosting, UIWindow) {
        UserDefaults.standard.set("partiallyOpen", forKey: "debug.hingePosture")
        let hosting = SlidesHosting()
        self.hosting = hosting
        try await hosting.waitForScene()
        let editor = VideosEditor(model: model, sideRailOverride: false) {}
        // A window with a phone's size on its side is turned upright on that phone; a square one isn't.
        guard size == Self.sideways else {
            return (hosting, hosting.host(editor, width: size.width, height: size.height, typeSize: typeSize, safeArea: false, insets: .zero))
        }
        let sideways = editor.environment(\.windowSize, size).frame(width: size.width, height: size.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        return (hosting, hosting.host(sideways, width: size.width, height: size.width, typeSize: typeSize, safeArea: false, insets: .zero))
    }

    private func resize(_ window: UIWindow, to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        hosting?.settle(window, turns: 12)
    }

    private func finishedFile() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("Senko".utf8).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    private func presented(in window: UIWindow) -> UIViewController? { window.rootViewController?.presentedViewController }

    /// The system's Share sheet is up.
    private func sharing(in window: UIWindow) -> Bool {
        func has(_ controller: UIViewController) -> Bool { controller is UIActivityViewController || controller.children.contains(where: has) }
        return presented(in: window).map { !$0.isBeingDismissed && has($0) } ?? false
    }

    /// Takes the sheet down as a swipe does: SwiftUI hears of it from UIKit.
    private func closeSheet(in window: UIWindow) throws {
        try XCTUnwrap(presented(in: window)).dismiss(animated: false)
    }

    private func isOn(_ id: String, in window: UIWindow, line: UInt = #line) -> Bool {
        guard let element = hosting?.element(id, in: window) else {
            XCTFail("no \(id)", line: line)
            return false
        }
        return !element.accessibilityTraits.contains(.notEnabled)
    }

    /// The field over a title on the picture, the only one in the editor.
    private func titleField(in window: UIWindow) -> UITextField? {
        func first(_ view: UIView) -> UITextField? { view as? UITextField ?? view.subviews.lazy.compactMap(first).first }
        return first(window)
    }

    private func libraryIDs() async throws -> Set<UUID> { Set(try await VideosWorker().list().map(\.id)) }

    private func removeAtTeardown(_ ids: [UUID]) {
        addTeardownBlock { for id in ids { try? FileManager.default.removeItem(at: VideosWorker.directory().appendingPathComponent(id.uuidString)) } }
    }

    private func closeAtTeardown(_ model: VideosModel) throws {
        XCTAssertNil(model.error)
        let id = try XCTUnwrap(model.projectID)
        addTeardownBlock {
            _ = await model.leave()
            try? FileManager.default.removeItem(at: VideosWorker.directory().appendingPathComponent(id.uuidString))
        }
    }

    private func wait(_ done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<500 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(done(), line: line)
    }
}
