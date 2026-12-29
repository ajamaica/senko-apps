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

    /// A copy has its own media: with the project it was made from deleted, nothing in it is missing.
    func testACopyKeepsItsMedia() async throws {
        let model = VideosModel()
        await model.perform {
            model.snapshot = try await model.worker.create(name: "Original", preset: "landscape", fps: 30)
            model.open = true
            try await model.update()
        }?.value
        let original = try XCTUnwrap(model.projectID)
        removeAtTeardown([original])
        let picture = FileManager.default.temporaryDirectory.appendingPathComponent("copied-\(UUID().uuidString).png")
        addTeardownBlock { try? FileManager.default.removeItem(at: picture) }
        try UIGraphicsImageRenderer(size: CGSize(width: 64, height: 36)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        }.write(to: picture)
        model.importMedia(picture)
        try await wait { !model.busy && model.transferLabel == nil && model.snapshot["sequence"]["durationFrames"].int > 0 }
        XCTAssertNil(model.error)
        let library = try await libraryIDs()
        await model.duplicateProject()?.value
        let made = try await libraryIDs().subtracting(library)
        removeAtTeardown(Array(made))
        await model.deleteOpenProject()?.value
        XCTAssertFalse(model.open)
        try FileManager.default.removeItem(at: picture)

        let copy = VideosWorker(), projects = try await copy.list()
        XCTAssertFalse(projects.contains { $0.id == original }, "the original is gone")
        let opened = try await copy.open(XCTUnwrap(projects.first { made.contains($0.id) }))
        XCTAssertGreaterThan(opened["sequence"]["durationFrames"].int, 0)
        let missing = try await copy.host(["op": .string("offline")]).array
        XCTAssertEqual(missing, [])
        try await copy.close()
    }

    /// Info's size is read off the main thread, once for a project as it is: "–" until it is there, and again after an edit.
    func testInfoReadsTheSizeOnce() async throws {
        let model = try await videosAskEditor(self)
        let info = try XCTUnwrap(model.shellMenu(actions()).info), folder = try VideosWorker.directory().appendingPathComponent(XCTUnwrap(model.projectID).uuidString)
        XCTAssertEqual(info()[2].value, "–", "not listed while the menu draws")
        try await wait { info()[2].value != "–" }
        XCTAssertEqual(info()[2].value, VideosWorker.size(of: folder).formatted(.byteCount(style: .file)))
        let extra = folder.appendingPathComponent("assets/extra.bin")
        try FileManager.default.createDirectory(at: extra.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 3_000_000).write(to: extra)
        let before = info()[2].value
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(info()[2].value, before, "the same project isn't listed again")
        await model.run("timeline.select", ["clips": .array([.integer(model.askMatte)])])?.value
        await model.run("sequence.addEdit")?.value
        XCTAssertEqual(info()[2].value, before, "the last size, until the new one is there")
        try await wait { info()[2].value != before }
        XCTAssertEqual(info()[2].value, VideosWorker.size(of: folder).formatted(.byteCount(style: .file)))
    }

    /// A rename waits for a voice-over to end; the bar has the new name at once, and never the old one again.
    func testAWaitingRenameShowsItsName() async throws {
        let model = try await videosAskEditor(self), old = model.projectTitle
        model.recordingSince = Date()
        model.shellMenu(actions()).rename("Harbor")
        try await wait { model.shellDocument.name == "Harbor" }
        XCTAssertEqual(model.projectTitle, old, "the project waits")
        model.recordingSince = nil
        for _ in 0..<500 where model.projectTitle != "Harbor" || model.busy {
            XCTAssertEqual(model.shellDocument.name, "Harbor")
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(model.projectTitle, "Harbor")
        XCTAssertEqual(model.shellDocument.name, "Harbor")

        // The project closes with a name still waiting: the next one never shows it.
        model.recordingSince = Date()
        model.shellMenu(actions()).rename("Lost")
        try await wait { model.shellDocument.name == "Lost" }
        model.recordingSince = nil
        model.open = false
        XCTAssertNotEqual(model.shellDocument.name, "Lost")
        model.open = true
        try await model.update()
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
        let actions = actions(show: { shown.append($0) }, choose: { chosen.append($0) })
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

        model.openPanel = .media
        XCTAssertEqual(model.shellTools(column: false, actions).filter(\.selected).map(\.id), ["videos.tool.media"])
        model.openPanel = nil
        // Wide has the clip in the inspector's Properties.
        model.inspectorTab = .properties
        XCTAssertEqual(model.shellTools(column: true, self.actions()).filter(\.selected).map(\.id), ["videos.tool.clip"])
        model.inspectorTab = .media
        XCTAssertTrue(model.shellTools(column: true, self.actions()).allSatisfy { !$0.selected })
    }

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

    private func actions(show: @escaping (VideoPanel) -> Void = { _ in }, choose: @escaping (String) -> Void = { _ in },
                         history: @escaping () -> Void = {}, delete: @escaping () -> Void = {}) -> VideosShellActions {
        VideosShellActions(show: show, choose: choose, history: history, delete: delete)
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

    /// Taps a control; `settles`: and lets the window catch up.
    private func press(_ id: String, in window: UIWindow, settles: Bool = true, line: UInt = #line) throws {
        XCTAssertTrue(try XCTUnwrap(hosting?.element(id, in: window), id, line: line).accessibilityActivate(), id, line: line)
        if settles { hosting?.settle(window) }
    }

    /// The panel's or the inspector's header has this title.
    private func titled(_ title: String, in window: UIWindow) -> Bool {
        hosting?.elements(in: window).contains { $0.accessibilityLabel == title && $0.accessibilityTraits.contains(.header) } ?? false
    }

    /// A keyboard this tall comes up over the window (the editor reads the seam as it lays out).
    private func keyboard(_ height: CGFloat, in window: UIWindow) {
        UserDefaults.standard.set(Double(height), forKey: "videosDebugKeyboardHeight")
        let size = window.bounds.size
        resize(window, to: CGSize(width: size.width, height: size.height - 1))
        resize(window, to: size)
    }

    private func views<Kind: UIView>(_ kind: Kind.Type, in view: UIView) -> [Kind] {
        (view as? Kind).map { [$0] } ?? [] + view.subviews.flatMap { views(kind, in: $0) }
    }

    /// The text field with this identifier, or the one inside the element that has it.
    private func field(_ id: String, in window: UIWindow) -> UITextField? {
        let all = fields(in: window)
        if let named = all.first(where: { $0.accessibilityIdentifier == id }) { return named }
        guard let frame = hosting?.element(id, in: window)?.accessibilityFrame else { return nil }
        return all.first { frame.insetBy(dx: -1, dy: -1).contains($0.convert($0.bounds, to: window)) }
    }

    private func fields(in view: UIView) -> [UITextField] { views(UITextField.self, in: view) }

    /// The form or list on top.
    private func formList(in window: UIWindow) -> UICollectionView? {
        views(UICollectionView.self, in: window).last { view in !view.isHidden && view.bounds.height > 0 }
    }

    /// Lets the main queue's work run as well (what the focus and the keyboard set going), which `settle` can't in a test.
    private func catchUp(_ window: UIWindow) async throws {
        try await Task.sleep(for: .milliseconds(100))
        hosting?.settle(window)
    }

    /// Scrolls the form on top until this row is there.
    private func reveal(_ id: String, in window: UIWindow) {
        guard let hosting, let list = formList(in: window) else { return }
        for step in 0..<20 where hosting.element(id, in: window) == nil {
            list.contentOffset.y = CGFloat(step) * 40 - list.adjustedContentInset.top
            hosting.settle(window, turns: 2)
        }
    }

    /// VoiceOver can get to a control: nothing over it hides what it holds.
    private func reachable(_ id: String, in window: UIWindow) -> Bool {
        func walk(_ object: NSObject, _ depth: Int) -> Bool {
            guard depth < 60, !object.accessibilityElementsHidden else { return false }
            if SlidesHosting.identifier(object) == id { return true }
            let views = (object as? UIView)?.subviews ?? [], held = object.accessibilityElements ?? []
            return views.contains { walk($0, depth + 1) } || held.contains { ($0 as? NSObject).map { walk($0, depth + 1) } ?? false }
        }
        return walk(window, 0)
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
