import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Photos on the studio app shell (docs/design/senko-style.md, "Studio app shell"): what the editor puts in the shell's
/// slots, and what a fold leaves alone.
@MainActor
final class ImagesShellTests: XCTestCase {
    private var hosting: SlidesHosting?

    override func setUp() async throws { try requireEnglishStrings() }

    override func tearDown() async throws {
        await hosting?.tearDown()
        for key in ["debug.hingePosture", "imagesDebugKeyboardHeight"] { UserDefaults.standard.removeObject(forKey: key) }
    }

    // MARK: The Project menu

    func testMenuTilesAndOrder() async throws {
        let model = try await imagesAskEditor(self)
        var shared: [String] = []
        let menu = model.shellMenu(actions(share: { shared.append($0) }))
        XCTAssertEqual(menu.tiles, [.share, .export, .copy])
        XCTAssertEqual(menu.sections, [.name, .actions, .app, .document])
        XCTAssertEqual(menu.export.map(\.id), ["png", "jpg", "webp", "tiff", "psd"])
        menu.share?()
        try await wait { shared.count == 1 }
        for row in menu.export { row.action() }
        try await wait { shared.count == 6 }
        XCTAssertEqual(shared, ["png", "png", "jpg", "webp", "tiff", "psd"], "Share is the everyday format; Export lists every format, that one first")
        XCTAssertNotNil(menu.delete)
        let info = try XCTUnwrap(menu.info)()
        XCTAssertEqual(info.count, 3, "size, layers and file size")
        XCTAssertEqual(info[0].value, "64 × 64 px")
        XCTAssertEqual(info[1].value, "1")
        XCTAssertNotEqual(info[2].value, "–", "the project is on disk")
    }

    /// The Image section: Image Size… with the size it has, then every image command, each running what it names.
    func testImageSectionHasTheSizeAndTheImageCommands() async throws {
        let model = try await imagesAskEditor(self, width: 64, height: 32)
        var sizing = 0
        let section = try XCTUnwrap(model.shellMenu(actions(imageSize: { sizing += 1 })).appSection)
        let commands = ImagesCommand.supported.filter { $0.inspector == .image }
        XCTAssertEqual(section.rows.map(\.id), ["images.menu.imageSize"] + commands.map { "images.menu.\($0.id)" })
        XCTAssertEqual(section.rows[0].value, "64 × 32 px")
        section.rows[0].action()
        try await wait { sizing == 1 }
        let turn = try XCTUnwrap(commands.first { $0.title == "Rotate 90° Clockwise" })
        section.rows.first { $0.id == "images.menu.\(turn.id)" }?.action()
        try await wait { model.snapshot.width == 32 && model.snapshot.height == 64 }
    }

    func testHistoryRowOnlyOffWide() async throws {
        let model = try await imagesAskEditor(self)
        for (mode, shows) in [(ImagesLayoutMode.compact, true), (.tabletop, true), (.wide, false)] {
            model.layoutMode = mode
            XCTAssertEqual(model.shellMenu(actions()).projectRows.map(\.id).contains("images.menu.history"), shows, "\(mode)")
        }
    }

    func testSaveRowOnlyWhileUnsaved() async throws {
        let model = try await imagesAskEditor(self)
        XCTAssertTrue(model.snapshot.isSaved)
        XCTAssertEqual(model.shellMenu(actions()).projectRows.map(\.id), ["images.menu.history"])
        XCTAssertEqual(model.shellDocument.state, "Saved")
        await model.run("layer.new.layer")
        XCTAssertFalse(model.snapshot.isSaved)
        XCTAssertEqual(model.shellDocument.state, "Editing…")
        let save = try XCTUnwrap(model.shellMenu(actions()).projectRows.first { $0.id == "images.menu.save" })
        save.action()
        try await wait { model.snapshot.isSaved && !model.busy }
        XCTAssertFalse(model.shellMenu(actions()).projectRows.contains { $0.id == "images.menu.save" })
    }

    /// The name field renames, and Copy says which copy it saved; the open image stays the open one.
    func testMenuRenamesAndCopies() async throws {
        let model = try await imagesAskEditor(self)
        let updates = Task { await model.observe() }
        defer { updates.cancel() }
        let menu = model.shellMenu(actions())
        menu.rename(" Harbor ")
        try await wait { model.snapshot.title == "Harbor" }
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .photos, name: "Harbor", state: "Saved"))
        await model.run("layer.new.layer")
        let layers = model.askLayers.count, open = model.id
        menu.copy?()
        var copy: ImagesProjectID?
        for _ in 0..<200 where copy == nil {
            copy = try await model.coordinator.list().projects.first { $0.title == "Harbor copy" }?.id
            try await Task.sleep(for: .milliseconds(20))
        }
        let copied = try await model.coordinator.inspect(XCTUnwrap(copy))
        XCTAssertEqual(copied.flattenedLayers.count, layers, "the copy has the last change")
        XCTAssertEqual(model.id, open)
        XCTAssertEqual(model.snapshot.title, "Harbor")
        XCTAssertNil(model.error)
    }

    /// While Ask Senko holds the image, a command that needs it doesn't run (a note says why) and Undo is off.
    func testMenuWaitsForSenko() async throws {
        let model = try await imagesAskEditor(self)
        let holder = NSObject()
        XCTAssertTrue(model.holdForAsk(holder))
        var ran = 0
        let menu = model.shellMenu(actions(share: { _ in ran += 1 }, imageSize: { ran += 1 }, delete: { ran += 1 }))
        menu.share?()
        menu.appSection?.rows[0].action()
        menu.delete?()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(ran, 0)
        XCTAssertFalse(model.shellCommands(close: {}).canUndo)
        model.releaseAsk(holder)
        menu.share?()
        try await wait { ran == 1 }
    }

    /// Work that outlasts the wait: a command says so, and doesn't run when the work ends.
    func testMenuSaysWhenTheImageIsStillBusy() async throws {
        let model = try await imagesAskEditor(self)
        model.idleWaitBound = .milliseconds(100)
        var ran = 0
        let menu = model.shellMenu(actions(share: { _ in ran += 1 }, imageSize: { ran += 1 }, delete: { ran += 1 }))
        let version = model.snapshot.version
        let rows = [menu.share, menu.export[0].action, menu.copy, menu.delete] + (menu.appSection?.rows.map(\.action) ?? [])
        XCTAssertGreaterThan(rows.count, 5)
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
        XCTAssertEqual(model.snapshot.version, version)
    }

    /// Copy never copies the last saved file as if it were the image: work that keeps the save from running is said.
    func testCopyNeedsTheImageSaved() async throws {
        let model = try await imagesAskEditor(self)
        await model.run("layer.new.layer")
        let layers = model.askLayers.count
        model.busy = true
        await model.duplicateProject()
        var titles = try await model.coordinator.list().projects.map(\.title)
        XCTAssertEqual(titles, ["Ask"], "nothing is copied")
        XCTAssertEqual(model.error, Self.stillWorking)
        model.busy = false
        model.error = nil
        await model.duplicateProject()
        XCTAssertNil(model.error)
        titles = try await model.coordinator.list().projects.map(\.title)
        XCTAssertEqual(titles.sorted(), ["Ask", "Ask copy"])
        let projects = try await model.coordinator.list().projects
        let copy = try await model.coordinator.inspect(XCTUnwrap(projects.first { $0.title == "Ask copy" }).id)
        XCTAssertEqual(copy.flattenedLayers.count, layers, "the copy has the last change")
    }

    /// Copy that can't save says so after an older save failed too, and leaves a message already there alone.
    func testCopyIsNeverSilentAfterAFailedSave() async throws {
        let model = try await imagesAskEditor(self)
        await model.run("layer.new.layer")
        model.saveFailed = true
        model.busy = true
        await model.duplicateProject()
        XCTAssertEqual(model.error, Self.stillWorking)
        model.error = "The disk is full."
        await model.duplicateProject()
        XCTAssertEqual(model.error, "The disk is full.")
        let titles = try await model.coordinator.list().projects.map(\.title)
        XCTAssertEqual(titles, ["Ask"], "nothing is copied")
        model.busy = false
    }

    private static let stillWorking = "Photos is still working. Try again in a moment."

    // MARK: The bar

    /// Close, when the running work outlasts the wait: the editor stays and says why, and the next Close goes.
    func testCloseSaysWhenTheImageIsStillBusy() async throws {
        let model = try await imagesAskEditor(self)
        model.idleWaitBound = .milliseconds(100)
        var closed = 0
        let (hosting, window) = try await host(model) { closed += 1 }
        model.busy = true
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { model.error != nil }
        XCTAssertEqual(model.error, Self.stillWorking)
        XCTAssertEqual(closed, 0)
        model.error = nil
        model.busy = false
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { closed == 1 }
        XCTAssertNil(model.error)
    }

    /// Close while an export is being made: the editor stays open once to share the file, and the next Close goes.
    func testCloseOffersTheFileItWaitedFor() async throws {
        let model = try await imagesAskEditor(self)
        var closed = 0
        let (hosting, window) = try await host(model) { closed += 1 }
        let menu = model.shellMenu(actions(share: { await model.share($0) }))
        try XCTUnwrap(menu.export.first { $0.id == "psd" }).action()
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { self.sharing(in: window) || closed > 0 }
        // Close looks again every 50 ms.
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(closed, 0, "the file is offered first")
        XCTAssertFalse(model.isEnded)
        let file = try XCTUnwrap(model.sharing)
        XCTAssertEqual(file.url.lastPathComponent, "Ask.psd")
        XCTAssertGreaterThan(try Data(contentsOf: file.url).count, 0)
        XCTAssertNil(model.error)
        try XCTUnwrap(presented(in: window)).dismiss(animated: false)
        try await wait { model.sharing == nil && self.presented(in: window) == nil }
        hosting.settle(window)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path), "written for its share sheet only")
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { closed == 1 }
        XCTAssertNil(model.error)
    }

    /// "Open in new window" asks the same `leave`: it stays for the file once, with a command's settings as they were, and
    /// never twice.
    func testLeaveStaysOnceForAFile() async throws {
        let model = try await imagesAskEditor(self)
        model.openTool(.effects)
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        model.commandSettings?.values["hue"] = "40"
        model.shellMenu(actions(share: { await model.share($0) })).share?()
        var left = await model.leave()
        XCTAssertFalse(left)
        XCTAssertFalse(model.isEnded)
        XCTAssertEqual(model.sharing?.url.lastPathComponent, "Ask.png")
        XCTAssertEqual(model.commandSettings?.values, ["hue": "40"])
        XCTAssertNil(model.error)
        let file = try XCTUnwrap(model.sharing)
        left = await model.leave()
        XCTAssertTrue(left)
        XCTAssertTrue(model.isEnded)
        XCTAssertNil(model.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path), "never offered, so it goes with the editor")
    }

    /// An export asked for while other work runs is waited for too: Close doesn't get in before it.
    func testCloseWaitsForAnExportThatWaitsItsTurn() async throws {
        // Three times, for the order they go in; the engine holds four open images.
        for _ in 0..<3 {
            let model = try await imagesAskEditor(self)
            model.busy = true
            model.shellMenu(actions(share: { await model.share($0) })).share?()
            let leaving = Task { await model.leave() }
            try await Task.sleep(for: .milliseconds(120))
            model.busy = false
            let left = await leaving.value
            XCTAssertFalse(left)
            XCTAssertNotNil(model.sharing)
            model.sharing?.remove()
        }
    }

    /// The export Close waited for fails: the editor stays and says why, and the next Close goes.
    func testCloseSaysWhyTheExportFailed() async throws {
        let model = try await imagesAskEditor(self)
        var closed = 0
        let (hosting, window) = try await host(model) { closed += 1 }
        model.shellMenu(actions(share: { _ in await model.share("nope") })).share?()
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { self.presented(in: window) is UIAlertController || closed > 0 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(closed, 0, "the message is seen first")
        XCTAssertFalse(model.isEnded)
        let alert = try XCTUnwrap(presented(in: window) as? UIAlertController)
        XCTAssertNotNil(alert.message)
        XCTAssertEqual(alert.message, model.error)
        XCTAssertNil(model.sharing)
        alert.dismiss(animated: false)
        model.error = nil
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { closed == 1 }
    }

    /// An export that outlasts Close's wait: the file still comes once the message about it is closed.
    func testAFinishedFileWaitsForAnAlert() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model)
        model.sayStillWorking()
        try await wait { self.presented(in: window) is UIAlertController }
        await model.share("png")
        hosting.settle(window)
        XCTAssertNotNil(model.sharing)
        XCTAssertTrue(presented(in: window) is UIAlertController)
        model.error = nil
        try await wait { self.sharing(in: window) }
        try XCTUnwrap(presented(in: window)).dismiss(animated: false)
        try await wait { model.sharing == nil && self.presented(in: window) == nil }
    }

    /// An export that finishes behind another's share sheet, or before that one could come up: each gets its own, in turn.
    func testEachExportGetsItsShareSheet() async throws {
        let model = try await imagesAskEditor(self)
        let (_, window) = try await host(model)
        func share(_ name: String, behind: String? = nil) async throws {
            try await wait { self.sharing(in: window) && model.sharing?.url.lastPathComponent == name }
            let file = try XCTUnwrap(model.sharing)
            XCTAssertEqual(file.url.lastPathComponent, name)
            if let behind { await model.share(behind) }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
            presented(in: window)?.dismiss(animated: false)
            try await wait { model.sharing?.id != file.id && !FileManager.default.fileExists(atPath: file.url.path) }
        }
        await model.share("psd")
        try await share("Ask.psd", behind: "png")
        try await share("Ask.png")
        model.sayStillWorking()
        try await wait { self.presented(in: window) is UIAlertController }
        await model.share("tiff")
        await model.share("webp")
        model.error = nil
        try await share("Ask.tiff")
        try await share("Ask.webp")
        // A WebP can't keep the resolution: said once its own sheet has gone.
        try await wait { self.presented(in: window) is UIAlertController }
        XCTAssertEqual((presented(in: window) as? UIAlertController)?.message, model.error)
        XCTAssertNil(model.sharing)
    }

    /// What an open command's form says in place is no alert to wait for: the file is shared over it, for Close too.
    func testAFileIsSharedOverAFormsError() async throws {
        let model = try await imagesAskEditor(self)
        var closed = 0
        let (hosting, window) = try await host(model) { closed += 1 }
        open(try await command("image.canvasSize", in: model), in: model)
        model.commandSettings?.values["width"] = "-5"
        await model.applyCommand()
        hosting.settle(window)
        XCTAssertNotNil(model.error)
        XCTAssertNotNil(model.commandSettings)
        XCTAssertNil(presented(in: window), "the form says it")
        model.shellMenu(actions(share: { await model.share($0) })).share?()
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { self.sharing(in: window) || closed > 0 }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(closed, 0)
        XCTAssertNotNil(model.commandSettings)
        try XCTUnwrap(presented(in: window)).dismiss(animated: false)
        try await wait { model.sharing == nil && self.presented(in: window) == nil }
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.editor.done", in: window)).accessibilityActivate())
        try await wait { closed == 1 }
    }

    func testCommandsFollowTheEditor() async throws {
        let model = try await imagesAskEditor(self)
        var closed = 0
        XCTAssertFalse(model.shellCommands(close: {}).canUndo)
        XCTAssertFalse(model.shellCommands(close: {}).canRedo)
        await model.run("layer.new.layer")
        let layers = model.askLayers.count
        let commands = model.shellCommands(close: { closed += 1 })
        XCTAssertTrue(commands.canUndo)
        model.agentNotice = true
        commands.undo()
        try await wait { model.askLayers.count == layers - 1 && !model.busy }
        XCTAssertFalse(model.agentNotice, "Undo puts the notice away")
        XCTAssertTrue(model.shellCommands(close: {}).canRedo)
        model.shellCommands(close: {}).redo()
        try await wait { model.askLayers.count == layers && !model.busy }
        commands.close()
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(commands.askOpen || commands.askWorking)
        model.askLoadVM = { _ in AIChatViewModel() }
        commands.ask()
        XCTAssertTrue(model.shellCommands(close: {}).askOpen)
        model.minimizeAsk()
        XCTAssertFalse(model.shellCommands(close: {}).askOpen)
    }

    func testSaveFailureIsAnErrorInTheTitle() async throws {
        let model = try await imagesAskEditor(self)
        model.saveFailed = true
        XCTAssertEqual(model.shellDocument, ShellDocument(app: .photos, name: "Ask", state: "Not saved", stateIsError: true))
    }

    // MARK: Tools and panel

    func testToolsKeepTheirIds() async throws {
        let model = try await imagesAskEditor(self)
        model.openTool(.paint)
        for compact in [true, false] {
            let tools = model.shellTools(compact: compact)
            XCTAssertEqual(tools.map(\.id), ImagesTool.visible(compact: compact).map { "images.tool.\($0.id.rawValue)" })
            XCTAssertEqual(tools.map(\.symbol), ImagesTool.visible(compact: compact).map(\.symbol))
            XCTAssertEqual(tools.filter(\.selected).map(\.id), ["images.tool.paint"])
        }
        let brush = try XCTUnwrap(model.shellTools(compact: true).first(where: \.selected))
        brush.action()
        XCTAssertNil(model.selectedTool, "the open tool's tile puts it away")
        model.shellTools(compact: true).first { $0.id == "images.tool.layers" }?.action()
        XCTAssertEqual(model.selectedTool, .layers)
    }

    func testMoveAndCropAreContextBarsNotPanels() async throws {
        let model = try await imagesAskEditor(self)
        XCTAssertNil(model.shellPanel(room: .replacesWorkspace), "no tool, no panel")
        for tool in ImagesTool.visible(compact: true) {
            model.openTool(tool.id)
            let panel = model.shellPanel(room: .fromStage(limit: 200))
            if tool.id == .move || tool.id == .crop {
                XCTAssertNil(panel, tool.id.rawValue)
            } else {
                XCTAssertEqual(panel?.id, "images.inspector.\(tool.id.rawValue)")
                XCTAssertEqual(panel?.room, .fromStage(limit: 200))
                panel?.close()
                XCTAssertNil(model.selectedTool, "Close puts the tool away")
            }
        }
    }

    // MARK: A command's settings

    func testACommandIsACommandPanel() async throws {
        let model = try await imagesAskEditor(self)
        model.openTool(.effects)
        let blur = try await command("filter.blur.gaussianBlur", in: model)
        open(blur, in: model)
        let panel = try XCTUnwrap(model.shellPanel(room: .fromStage(limit: 200)))
        guard case let .command(canApply, _) = panel.kind else { return XCTFail("Cancel and Apply, not Close") }
        XCTAssertTrue(canApply)
        XCTAssertEqual(panel.title, "Gaussian blur")
        XCTAssertEqual(panel.room, .fromStage(limit: 200))
        XCTAssertEqual(model.selectedTool, .effects, "the tool stays the chosen one")
    }

    func testCancelRestoresThePreview() async throws {
        let model = try await imagesAskEditor(self, background: "#b04530")
        model.openTool(.commands)
        model.commandSearch = "hue"
        let version = model.snapshot.version
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        try await wait { model.stagedImage != nil }
        try commandPanel(model).panel.close()
        XCTAssertNil(model.selectedCommand)
        XCTAssertNil(model.stagedImage, "the canvas shows the image as it is")
        XCTAssertEqual(model.snapshot.version, version, "nothing is recorded")
        XCTAssertEqual(model.shellPanel(room: .replacesWorkspace)?.id, "images.inspector.commands", "back on More")
        XCTAssertEqual(model.commandSearch, "hue", "with its search")
    }

    func testApplyCommits() async throws {
        let model = try await imagesAskEditor(self, background: "#b04530")
        model.openTool(.effects)
        let steps = model.askHistory.count, before = model.snapshot.rgba
        open(try await command("image.adjustments.invert", in: model), in: model)
        try commandPanel(model).apply()
        try await wait { model.selectedCommand == nil }
        XCTAssertNil(model.error)
        XCTAssertEqual(model.askHistory.count, steps + 1, "one step")
        XCTAssertNotEqual(model.snapshot.rgba, before)
        XCTAssertNil(model.stagedImage)
        XCTAssertEqual(model.shellPanel(room: .replacesWorkspace)?.id, "images.inspector.effects", "back on Effects")
    }

    /// Wide: the form is in the inspector's Properties, under a header with its title, Cancel and Apply. No sheet.
    func testWideShowsTheFormInProperties() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model)
        resize(window, to: Self.wide, hosting)
        XCTAssertEqual(model.layoutMode, .wide)
        model.openTool(.effects)
        // From History: opening a command brings Properties back.
        let blur = try await command("filter.blur.gaussianBlur", in: model)
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.panel.tab.history", in: window)).accessibilityActivate())
        hosting.settle(window)
        XCTAssertNil(hosting.element("images.command.filter.blur.gaussianBlur", in: window), "History shows")
        open(blur, in: model)
        hosting.settle(window, turns: 16)
        XCTAssertNil(window.rootViewController?.presentedViewController, "no sheet")
        XCTAssertNil(hosting.element("images.inspector.settings", in: window), "no panel in place")
        let preview = try XCTUnwrap(hosting.element("images.panel.preview", in: window), "Properties has the form").accessibilityFrame
        XCTAssertGreaterThan(preview.minX, Self.wide.width / 2)
        for id in ["studio.panel.cancel", "studio.panel.apply"] {
            let button = try XCTUnwrap(hosting.element(id, in: window), id).accessibilityFrame
            XCTAssertGreaterThan(button.minX, Self.wide.width / 2, "\(id) is in the inspector's header")
            XCTAssertLessThanOrEqual(button.maxY, preview.minY + 0.5, id)
        }
        XCTAssertNotNil(hosting.element("images.panel.layers", in: window), "Layers stays under it")
        XCTAssertTrue(try XCTUnwrap(hosting.element("studio.panel.cancel", in: window)).accessibilityActivate())
        hosting.settle(window)
        XCTAssertNil(model.selectedCommand)
        XCTAssertNotNil(hosting.element("images.command.filter.blur.gaussianBlur", in: window), "Effects' list again")
    }

    /// The strip: another tool, or the open one's own tile, cancels the command first and then does what it says.
    func testAToolTapClosesTheCommand() async throws {
        let model = try await imagesAskEditor(self)
        let hue = try await command("image.adjustments.hueSaturation", in: model)
        for (tile, tool) in [("paint", ImagesTool.Inspector.paint), ("effects", nil)] {
            model.openTool(.effects)
            open(hue, in: model)
            _ = try commandPanel(model)
            try await wait { model.stagedImage != nil }
            model.shellTools(compact: true).first { $0.id == "images.tool.\(tile)" }?.action()
            XCTAssertNil(model.selectedCommand, tile)
            XCTAssertNil(model.stagedImage, tile)
            XCTAssertEqual(model.selectedTool, tool, tile)
        }
    }

    /// Changed settings: what would leave them behind or close them is off, for VoiceOver too, until Cancel or Apply. Close,
    /// Ask Senko, Share, Export and Copy stay.
    func testChangedSettingsTurnOffWhatWouldLoseThem() async throws {
        let model = try await imagesAskEditor(self)
        await model.run("layer.new.layer")
        await model.run("layer.new.layer")
        await model.apply(.undo)
        model.agentNotice = true
        let (hosting, window) = try await host(model)
        model.openTool(.effects)
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        let settings = try XCTUnwrap(model.commandSettings)
        func check(_ on: Bool, _ what: String, line: UInt = #line) throws {
            hosting.settle(window)
            XCTAssertEqual(model.formChangeWaits, !on, what, line: line)
            let commands = model.shellCommands(close: {}), menu = model.shellMenu(actions())
            XCTAssertEqual([commands.canUndo, commands.canRedo], [on, on], what, line: line)
            XCTAssertTrue(commands.canClose && commands.canAsk, what, line: line)
            XCTAssertEqual(Set(try XCTUnwrap(menu.appSection).rows.map(\.enabled)), [on], what, line: line)
            XCTAssertEqual(menu.projectRows.map(\.enabled), [on, true], "\(what): History, then Save", line: line)
            XCTAssertEqual(menu.tilesOff, [], what, line: line)
            for compact in [true, false] {
                XCTAssertEqual(Set(model.shellTools(compact: compact).map(\.enabled)), [on], what, line: line)
            }
            for id in ["images.undo", "images.redo", "images.tool.effects", "images.tool.layers", "images.bar.add", "images.bar.layer",
                       "images.agentNotice.undo"] {
                let element = try XCTUnwrap(hosting.element(id, in: window), id, line: line)
                XCTAssertEqual(!element.accessibilityTraits.contains(.notEnabled), on, "\(what): \(id)", line: line)
            }
        }
        try check(true, "as they opened")
        settings.preview.toggle()
        try check(true, "Preview is no value")
        settings.values["hue"] = "40"
        // The notice goes after a while on its own.
        model.agentNotice = true
        try check(false, "a value")
        settings.values["hue"] = " "
        try check(true, "emptied again")
        settings.values["hue"] = "4x"
        try check(false, "a value that can't be read is typed all the same")
        let version = model.snapshot.version
        model.shellTools(compact: true).first { $0.id == "images.tool.paint" }.map { XCTAssertFalse($0.enabled) }
        model.pencil(.palette)
        XCTAssertTrue(model.commandSettings === settings, "the Pencil opens no tool over them either")
        XCTAssertEqual(model.snapshot.version, version)
        XCTAssertFalse(settings.isStale)
        model.cancelCommand()
        model.agentNotice = true
        try check(true, "Cancel")
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        model.commandSettings?.values["hue"] = "40"
        XCTAssertTrue(model.formChangeWaits)
        await model.applyCommand()
        XCTAssertNil(model.commandSettings)
        XCTAssertFalse(model.formChangeWaits)
        XCTAssertTrue(model.shellCommands(close: {}).canUndo, "and Undo takes the command back")
    }

    /// Unfolded, History is beside the settings: its rows are off with the rest, and so is Layers' Add, which would open
    /// Layers or Text in their place.
    func testChangedSettingsTurnOffTheInspectorsHistory() async throws {
        let model = try await imagesAskEditor(self)
        await model.run("layer.new.layer")
        let (hosting, window) = try await host(model)
        resize(window, to: Self.wide, hosting)
        model.openTool(.effects)
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        hosting.settle(window)
        XCTAssertTrue(try XCTUnwrap(hosting.element("images.panel.tab.history", in: window)).accessibilityActivate())
        for on in [true, false] {
            model.commandSettings?.values["hue"] = on ? nil : "40"
            hosting.settle(window)
            let row = try XCTUnwrap(hosting.element("images.history.row.0", in: window))
            XCTAssertEqual(row.accessibilityRespondsToUserInteraction, on)
            let add = try XCTUnwrap(hosting.element("images.layers.add", in: window))
            XCTAssertEqual(!add.accessibilityTraits.contains(.notEnabled), on)
        }
        let version = model.snapshot.version
        await model.jumpHistory(to: 0)
        XCTAssertEqual(model.snapshot.version, version)
        model.commandSettings?.values["hue"] = nil
        await model.jumpHistory(to: 0)
        XCTAssertNotEqual(model.snapshot.version, version)
    }

    /// A layer's own adjustment opens with its values: only others are a change.
    func testALayersAdjustmentIsUnchangedAsItOpens() async throws {
        let model = try await imagesAskEditor(self)
        for (kind, params) in [("hueSaturation", ["hue": ImagesJSON.number(20)]), ("levels", ["gamma": .number(2)])] {
            await model.run("layer.newAdjustmentLayer.\(kind)", params)
            XCTAssertNil(model.error)
            XCTAssertEqual(model.snapshot.document?.active?.adjustmentKind, kind)
            let original = try await command("layer.newAdjustmentLayer.\(kind)", in: model)
            open(.init(id: "layer.setAdjustment", label: original.label, menu: original.menu, params: original.params, enabled: true,
                       disabledReason: nil, journal: true), in: model)
            let settings = try XCTUnwrap(model.commandSettings), values = settings.values, tone = settings.toneParameters
            XCTAssertFalse(tone.isEmpty, kind)
            XCTAssertFalse(model.formChangeWaits, kind)
            if settings.tone == nil { settings.values["hue"] = "30" } else { settings.toneParameters["gamma"] = .number(3) }
            XCTAssertTrue(model.formChangeWaits, kind)
            settings.values = values
            settings.toneParameters = tone
            XCTAssertFalse(model.formChangeWaits, "\(kind): put back")
            model.cancelCommand()
        }
    }

    /// A fold moves the form between the panel and the inspector, and the inspector's History hides it: what is typed, the
    /// preview and the image it is for stay.
    func testFoldKeepsACommandsSettings() async throws {
        let model = try await imagesAskEditor(self, background: "#b04530")
        let (hosting, window) = try await host(model)
        model.openTool(.effects)
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        let settings = try XCTUnwrap(model.commandSettings)
        settings.values["hue"] = "40"
        settings.values["lightness"] = "12.5"
        try await wait { model.stagedImage != nil }
        for (mode, size) in Self.folds {
            resize(window, to: size, hosting)
            XCTAssertEqual(model.layoutMode, mode)
            XCTAssertTrue(model.commandSettings === settings, "\(mode)")
            XCTAssertEqual(settings.values, ["hue": "40", "lightness": "12.5"], "\(mode)")
            XCTAssertNotNil(model.stagedImage, "\(mode): the preview stays")
            XCTAssertTrue(settings.canApply, "\(mode)")
            XCTAssertNotNil(hosting.element("images.panel.preview", in: window), "\(mode): the form shows")
            XCTAssertNotNil(hosting.element("studio.panel.apply", in: window), "\(mode)")
            XCTAssertEqual(hosting.element("images.inspector.settings", in: window) != nil, mode != .wide, "\(mode)")
            guard mode == .wide else { continue }
            for tab in ["history", "properties"] {
                XCTAssertTrue(try XCTUnwrap(hosting.element("images.panel.tab.\(tab)", in: window)).accessibilityActivate())
                hosting.settle(window)
                XCTAssertNotNil(model.stagedImage, tab)
                XCTAssertTrue(model.commandSettings === settings, tab)
            }
        }
        let version = model.snapshot.version
        try commandPanel(model).apply()
        try await wait { model.selectedCommand == nil }
        XCTAssertNotEqual(model.snapshot.version, version)
    }

    /// Apply that fails leaves the settings open with one message, in view, and no alert, then or after Cancel.
    func testWhatWentWrongStaysInThePanel() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model)
        model.openTool(.commands)
        open(try await command("image.canvasSize", in: model), in: model)
        let settings = try XCTUnwrap(model.commandSettings), version = model.snapshot.version
        for (width, fromEngine) in [("wide", false), ("-5", true)] {
            settings.values["width"] = width
            try commandPanel(model).apply()
            try await wait { fromEngine ? model.error != nil && !model.busy : settings.validation != nil }
            hosting.settle(window, turns: 16)
            XCTAssertTrue(model.commandSettings === settings, width)
            XCTAssertEqual(model.snapshot.version, version, width)
            XCTAssertNil(window.rootViewController?.presentedViewController, "\(width): no alert")
            let message = try XCTUnwrap(fromEngine ? model.error : settings.validation)
            let shown = hosting.elements(in: window).filter { $0.isAccessibilityElement && $0.accessibilityLabel == message }
            XCTAssertEqual(Set(shown.map { $0.accessibilityFrame.minY }).count, 1, "\(width): one message")
            let panel = try XCTUnwrap(hosting.element("images.inspector.settings", in: window)).accessibilityFrame
            let apply = try XCTUnwrap(hosting.element("studio.panel.apply", in: window)).accessibilityFrame
            let frame = try XCTUnwrap(shown.first).accessibilityFrame
            XCTAssertGreaterThanOrEqual(frame.minY, apply.maxY - 0.5, "\(width): in view under the header")
            XCTAssertLessThanOrEqual(frame.maxY, panel.maxY + 0.5, "\(width): in view")
        }
        try commandPanel(model).panel.close()
        hosting.settle(window, turns: 16)
        XCTAssertNil(model.error)
        XCTAssertNil(window.rootViewController?.presentedViewController, "and not said again after Cancel")
    }

    func testCancelWaitsForTheRunningCommand() async throws {
        let model = try await imagesAskEditor(self, background: "#b04530")
        model.openTool(.effects)
        open(try await command("image.adjustments.invert", in: model), in: model)
        let settings = try XCTUnwrap(model.commandSettings), steps = model.askHistory.count
        try commandPanel(model).apply()
        for _ in 0..<1000 where !settings.applying { await Task.yield() }
        XCTAssertTrue(settings.applying)
        XCTAssertFalse(try commandPanel(model).canApply)
        try commandPanel(model).panel.close()
        XCTAssertTrue(model.commandSettings === settings, "nothing to cancel any more")
        try await wait { model.selectedCommand == nil }
        XCTAssertEqual(model.askHistory.count, steps + 1)
    }

    func testAskSenkoAndCloseCancelTheCommand() async throws {
        let model = try await imagesAskEditor(self)
        model.askLoadVM = { _ in AIChatViewModel() }
        model.openTool(.effects)
        let hue = try await command("image.adjustments.hueSaturation", in: model)
        open(hue, in: model)
        try await wait { model.stagedImage != nil }
        model.openAsk(withSelection: true)
        XCTAssertNil(model.selectedCommand)
        XCTAssertNil(model.stagedImage)
        XCTAssertEqual(model.selectedTool, .effects)
        model.closeAsk()
        open(hue, in: model)
        let closed = await model.close()
        XCTAssertTrue(closed)
        XCTAssertNil(model.selectedCommand)
    }

    /// An edit from elsewhere (Undo, Layers beside the form): the settings stay, say so, and can't be applied.
    func testAnotherEditMakesTheSettingsStale() async throws {
        let model = try await imagesAskEditor(self)
        model.openTool(.effects)
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        let settings = try XCTUnwrap(model.commandSettings)
        try await wait { model.stagedImage != nil }
        await model.run("layer.new.layer")
        XCTAssertTrue(model.commandSettings === settings)
        XCTAssertTrue(settings.isStale)
        XCTAssertFalse(try commandPanel(model).canApply)
        settings.values["hue"] = "20"
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(model.stagedImage, "nothing is previewed on another image")
    }

    /// Adjust's pending values land before the settings open, which are then for the image with them.
    func testOpeningACommandLandsWhatWasPending() async throws {
        let model = try await imagesAskEditor(self, background: "#b04530")
        model.openTool(.adjustments)
        model.setAdjust(.brightness, to: 40, final: true)
        XCTAssertTrue(model.adjust.isPending)
        let steps = model.askHistory.count
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        XCTAssertFalse(try commandPanel(model).canApply, "not before they land")
        let settings = try XCTUnwrap(model.commandSettings)
        try await wait { settings.canApply }
        XCTAssertEqual(model.askHistory.count, steps + 1)
        XCTAssertEqual(settings.version, model.snapshot.version)
        XCTAssertFalse(settings.isStale)
    }

    /// The other tools' limit, also when the command was opened from Layers, which has more.
    func testACommandHasTheOtherToolsRoom() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model)
        let layout = ImagesShellLayout(size: CGSize(width: 390, height: 844), bottomInset: 0, crease: nil, accessibility: false)
        guard case let .fromStage(limit) = layout.panelRoom(.effects), case let .fromStage(layers) = layout.panelRoom(.layers)
        else { return XCTFail("compact") }
        XCTAssertGreaterThan(layers, limit)
        model.openTool(.layers)
        open(try await command("image.adjustments.hueSaturation", in: model), in: model)
        hosting.settle(window, turns: 16)
        let strip = try XCTUnwrap(hosting.element("images.tools", in: window)).accessibilityFrame
        let panel = try XCTUnwrap(hosting.element("images.inspector.settings", in: window)).accessibilityFrame
        XCTAssertEqual(strip.minY - panel.minY, limit, accuracy: 1)
    }

    /// Curves' chart takes drags for its points, so it never fills the panel: a row's height is left to scroll by.
    func testTheCurveLeavesRoomToScroll() {
        let margins = SenkoSpace.s8 * 2
        for room in [200, 240, 280] as [CGFloat] {
            XCTAssertEqual(room - ImagesToneControls.chartHeight(room: room) - margins, SenkoControl.hitArea, accuracy: 0.5, "\(room)")
        }
        XCTAssertEqual(ImagesToneControls.chartHeight(room: 700), 220, "the inspector has room for all of it")
        XCTAssertGreaterThanOrEqual(ImagesToneControls.chartHeight(room: 60), SenkoControl.hitArea * 2, "never too low to use")
    }

    /// Back from a command, its list is where it was picked, in the panel and in the inspector.
    func testCancelComesBackToTheRow() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model)
        _ = try await command("filter.blur.gaussianBlur", in: model)
        for size in [CGSize(width: 390, height: 844), Self.wide] {
            resize(window, to: size, hosting)
            model.openTool(nil)
            model.openTool(.effects)
            hosting.settle(window, turns: 16)
            let last = try XCTUnwrap(model.commands.last { $0.id.hasPrefix("filter.") && $0.listable && $0.enabled })
            let visible = {
                let row = try XCTUnwrap(hosting.element("images.command.\(last.id)", in: window), last.id).accessibilityFrame
                let scroll = try XCTUnwrap(self.views(UIScrollView.self, in: window).first {
                    $0.contentSize.height > $0.bounds.height + 200 && $0.bounds.height > 60
                }, "the list scrolls")
                return scroll.convert(scroll.bounds, to: window).insetBy(dx: 0, dy: -1).contains(CGPoint(x: row.midX, y: row.midY))
            }
            XCTAssertFalse(try visible(), "a list opens at its top")
            open(last, in: model)
            hosting.settle(window, turns: 16)
            model.cancelCommand()
            hosting.settle(window, turns: 16)
            XCTAssertTrue(try visible(), "\(size)")
            // A list that shows the row from its top stays there, its search field whole.
            model.openTool(.commands)
            model.commandSearch = "hueSat"
            hosting.settle(window, turns: 16)
            let hue = "images.command.image.adjustments.hueSaturation"
            let before = try XCTUnwrap(hosting.element(hue, in: window)).accessibilityFrame.minY
            open(try await command("image.adjustments.hueSaturation", in: model), in: model)
            hosting.settle(window, turns: 16)
            model.cancelCommand()
            hosting.settle(window, turns: 16)
            XCTAssertEqual(try XCTUnwrap(hosting.element(hue, in: window)).accessibilityFrame.minY, before, accuracy: 0.5, "\(size)")
            model.commandSearch = ""
        }
    }

    // MARK: Typing beside the keyboard

    /// Unfolded, with the keyboard over the lower half: the field being typed in is whole between the header and the
    /// keyboard, because Layers steps aside. It comes back when the typing ends.
    func testWideKeyboardLeavesTheCommandsFieldInView() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model, size: Self.inner, keyboard: true, posture: "fullyOpen")
        XCTAssertEqual(model.layoutMode, .wide)
        model.openTool(.commands)
        open(try await command("image.canvasSize", in: model), in: model)
        hosting.settle(window, turns: 16)
        XCTAssertNotNil(hosting.element("images.layers.add", in: window), "Layers shows until something is typed")
        let field = try input("images.panel.param.height", at: 1, in: window)
        try await focus(field, hosting, window)
        let header = try XCTUnwrap(hosting.element("studio.panel.apply", in: window)).accessibilityFrame.maxY
        try assertWhole(field, under: header, in: window)
        XCTAssertNil(hosting.element("images.layers.add", in: window), "Layers steps aside whole")
        field.resignFirstResponder()
        hosting.settle(window, turns: 16)
        XCTAssertNotNil(hosting.element("images.layers.add", in: window), "and comes back")
    }

    func testWideKeyboardLeavesTheTextToolsFieldInView() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model, size: Self.inner, keyboard: true, posture: "fullyOpen")
        model.openTool(.text)
        hosting.settle(window, turns: 16)
        let field = try input("images.text.input", at: 0, in: window)
        try await focus(field, hosting, window)
        let tabs = try XCTUnwrap(hosting.element("images.panel.tab.properties", in: window)).accessibilityFrame.maxY
        try assertWhole(field, under: tabs, in: window)
        XCTAssertNil(hosting.element("images.layers.add", in: window), "Layers steps aside whole")
        field.resignFirstResponder()
        hosting.settle(window, turns: 16)
        XCTAssertNotNil(hosting.element("images.layers.add", in: window), "and comes back")
    }

    /// A layer's name is typed in Layers, so Layers stays, whatever Properties has open.
    func testWideKeyboardKeepsLayersForARename() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model, size: Self.inner, keyboard: true, posture: "fullyOpen")
        model.openTool(.text)
        hosting.settle(window)
        let field = try await rename(in: window, model, hosting)
        try await focus(field, hosting, window)
        XCTAssertNotNil(hosting.element("images.layers.add", in: window))
        try assertWhole(field, under: shellBar(in: window).maxY, in: window)
    }

    /// A layer's name half typed when Properties' field is tapped: Layers steps aside with the name still open, so nothing
    /// lands in the image under the command (or the Text tool), and both can still be applied.
    func testWideKeyboardLeavesARenameOpenUnderProperties() async throws {
        for text in [false, true] {
            let model = try await imagesAskEditor(self)
            let (hosting, window) = try await host(model, size: Self.inner, keyboard: true, posture: "fullyOpen")
            model.openTool(text ? .text : .commands)
            if !text { open(try await command("image.canvasSize", in: model), in: model) }
            hosting.settle(window, turns: 16)
            let name = try await rename(in: window, model, hosting)
            try await focus(name, hosting, window)
            name.selectAll(nil)
            name.insertText("Sky")
            hosting.settle(window)
            let version = model.snapshot.version
            let field = try input(text ? "images.text.input" : "images.panel.param.width", at: 0, in: window)
            try await focus(field, hosting, window)
            try await Task.sleep(for: model.layerRenameGrace * 3)
            hosting.settle(window)
            XCTAssertNil(hosting.element("images.layers.add", in: window), "Layers steps aside, text: \(text)")
            XCTAssertNotNil(model.layerRename, "the rename is still open, text: \(text)")
            XCTAssertEqual(model.snapshot.version, version, "and nothing ran, text: \(text)")
            if text {
                XCTAssertEqual(model.toolVersion, model.snapshot.version)
            } else {
                XCTAssertEqual(model.commandSettings?.canApply, true)
            }
            field.resignFirstResponder()
            hosting.settle(window, turns: 16)
            XCTAssertNotNil(hosting.element("images.layers.add", in: window), "Layers is back, text: \(text)")
            XCTAssertEqual(try? textField(in: window).text, "Sky", "text: \(text)")
            let steps = model.askHistory.count
            if text {
                model.text = "Hello"
                await model.commitText()
            } else {
                model.commandSettings?.values["width"] = "100"
                await model.applyCommand()
                XCTAssertNil(model.commandSettings)
            }
            XCTAssertNil(model.error, "text: \(text)")
            XCTAssertEqual(model.askHistory.count, steps + 1, "it can be applied, text: \(text)")
            await hosting.tearDown()
        }
    }

    /// A command's title too long for its row in the inspector keeps to the reading start, under the buttons.
    func testALongCommandTitleStartsAtTheInspectorsLeading() async throws {
        let hosting = SlidesHosting()
        self.hosting = hosting
        try await hosting.waitForScene()
        let title = AppLocalized("Brightness and contrast"), width: CGFloat = 320
        let panel = StudioPanel(id: "panel", title: "Brightness and contrast", kind: .command(canApply: true, apply: {}),
                                room: .replacesWorkspace, close: {})
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let window = hosting.host(VStack(spacing: 0) {
                StudioPanelHeader(panel: panel) { ImagesPanelTitle(tool: nil, title: panel.title) }.imagesPanelHeaderPlace()
                Spacer(minLength: 0)
            }.environment(\.layoutDirection, direction), width: width, safeArea: false, insets: .zero)
            let text = try XCTUnwrap(hosting.elements(in: window).first { $0.isAccessibilityElement && $0.accessibilityLabel == title })
                .accessibilityFrame
            let apply = try XCTUnwrap(hosting.element("studio.panel.apply", in: window)).accessibilityFrame
            XCTAssertGreaterThanOrEqual(text.minY, apply.maxY - 0.5, "two rows")
            if direction == .leftToRight {
                XCTAssertEqual(text.minX, SenkoSpace.s20, accuracy: 0.5)
            } else {
                XCTAssertEqual(text.maxX, width - SenkoSpace.s20, accuracy: 0.5)
            }
        }
    }

    /// Half open, the flat half under the keyboard: the canvas gives way and the field is whole above it.
    func testTabletopKeyboardLeavesTheCommandsFieldInView() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model, size: Self.inner, keyboard: true)
        XCTAssertEqual(model.layoutMode, .tabletop)
        model.openTool(.commands)
        open(try await command("image.canvasSize", in: model), in: model)
        hosting.settle(window, turns: 16)
        let field = try input("images.panel.param.height", at: 1, in: window)
        try await focus(field, hosting, window)
        let header = try XCTUnwrap(hosting.element("studio.panel.apply", in: window)).accessibilityFrame.maxY
        try assertWhole(field, under: header, in: window)
    }

    /// A tool or Ask Senko tapped while Apply runs: Apply was asked for, so it lands, and the tap does its thing. When the
    /// command fails, the form is gone, so the alert says why.
    func testATapWhileApplyRunsLetsItLand() async throws {
        let taps: [(String, (ImagesEditorModel) -> Void, (ImagesEditorModel) -> Bool)] = [
            ("tool", { $0.openTool(.paint) }, { $0.selectedTool == .paint }),
            ("Ask Senko", { $0.openAsk(withSelection: false) }, { $0.askOpen }),
        ]
        for (name, tap, done) in taps {
            for fails in [false, true] {
                let model = try await imagesAskEditor(self, background: "#b04530")
                model.askLoadVM = { _ in AIChatViewModel() }
                let (hosting, window) = try await host(model)
                model.openTool(.commands)
                open(try await command(fails ? "image.canvasSize" : "image.adjustments.invert", in: model), in: model)
                let settings = try XCTUnwrap(model.commandSettings), steps = model.askHistory.count
                if fails { settings.values["width"] = "-5" }
                try commandPanel(model).apply()
                for _ in 0..<1000 where !settings.applying { await Task.yield() }
                XCTAssertTrue(settings.applying, name)
                tap(model)
                XCTAssertNil(model.selectedCommand, name)
                XCTAssertTrue(done(model), name)
                try await wait { !settings.applying && (fails ? model.error != nil : model.askHistory.count == steps + 1) }
                XCTAssertTrue(done(model), "\(name): still open")
                hosting.settle(window, turns: 16)
                let alert = window.rootViewController?.presentedViewController as? UIAlertController
                XCTAssertEqual(alert?.message, fails ? model.error : nil, "\(name), fails: \(fails)")
                alert?.dismiss(animated: false)
                model.error = nil
                model.closeAsk()
                hosting.settle(window)
            }
        }
    }

    // MARK: The form

    func testFormFollowsTheLayoutMode() {
        let phone = ImagesShellLayout(size: CGSize(width: 390, height: 763), bottomInset: 34, crease: nil, accessibility: false)
        XCTAssertEqual(phone.mode, .compact)
        XCTAssertEqual(phone.form, .compact)
        XCTAssertFalse(phone.keyboardUp)
        let pad = ImagesShellLayout(size: CGSize(width: 1024, height: 700), bottomInset: 20, crease: nil, accessibility: false)
        XCTAssertEqual(pad.form, .wide)
        XCTAssertEqual(ImagesShellLayout(size: CGSize(width: 1024, height: 700), bottomInset: 20, crease: nil, accessibility: true).form, .compact)
        // The bar is part of the shell now: the thresholds are still those of the editor under it.
        XCTAssertEqual(ImagesShellLayout(size: CGSize(width: 800, height: 527), bottomInset: 0, crease: nil, accessibility: false).form, .compact)
        XCTAssertEqual(ImagesShellLayout(size: CGSize(width: 800, height: 528), bottomInset: 0, crease: nil, accessibility: false).form, .wide)
        // A keyboard never turns a wide window compact.
        let typing = ImagesShellLayout(size: CGSize(width: 1024, height: 400), bottomInset: 320, crease: nil, accessibility: false)
        XCTAssertEqual(typing.form, .wide)
        XCTAssertTrue(typing.keyboardUp)
    }

    /// On a fold the stage ends at the crease. The keyboard over the flat half pushes that up until the flat half keeps 220.
    func testTabletopGivesWayToTheKeyboard() {
        let flat = ImagesShellLayout(size: CGSize(width: 951, height: 649), bottomInset: 20, crease: 334, accessibility: false)
        XCTAssertEqual(flat.form, .tabletop(upper: 334, flatTop: 334))
        XCTAssertEqual(flat.panelRoom(.paint), .replacesWorkspace, "the panel has the flat half to itself")
        let typing = ImagesShellLayout(size: CGSize(width: 951, height: 369), bottomInset: 300, crease: 334, accessibility: false)
        XCTAssertEqual(typing.form, .tabletop(upper: 149, flatTop: 149))
        XCTAssertTrue(flat.showsCanvasBar(.layers))
        XCTAssertFalse(typing.showsCanvasBar(.layers), "the canvas's bar leaves its room to the panel typed in")
        XCTAssertEqual(typing.layersRowsMax, ImagesLayersPanel.rowHeight, "one row, so the field being typed in is in view")
        let tall = ImagesShellLayout(size: CGSize(width: 951, height: 700), bottomInset: 300, crease: 334, accessibility: false)
        XCTAssertEqual(tall.form, .tabletop(upper: 334, flatTop: 334), "room enough above the keyboard")
    }

    /// Today's limits, header included, and the canvas's 30 % whatever the panel asks for.
    func testPanelLimits() {
        for height in [300, 430, 620, 763, 1100] as [CGFloat] {
            let layout = ImagesShellLayout(size: CGSize(width: 390, height: height), bottomInset: 0, crease: nil, accessibility: false)
            let editor = height - ShellMetrics.bar
            XCTAssertEqual(layout.panelRoom(.layers), .fromStage(limit: ImagesLayersPanel.phoneMaxHeight(editor: editor, strip: 64, window: height)))
            XCTAssertEqual(layout.panelRoom(.paint),
                           .fromStage(limit: ImagesLayersPanel.panelHeader + max(88, min(280, editor * 0.42 - 48))))
            XCTAssertEqual(layout.stageMinHeight, editor * 0.3, accuracy: 0.01)
        }
        // iPhone Duo folded: the home indicator is part of the window's height.
        let duo = ImagesShellLayout(size: CGSize(width: 382, height: 644), bottomInset: 34, crease: nil, accessibility: false)
        XCTAssertEqual(duo.panelRoom(.layers), .fromStage(limit: 678 * 0.45 - 16))
    }

    // MARK: The store

    func testDuplicateLeavesTheOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let store = ImagesStore(root: root), coordinator = ImagesCoordinator(store: store), owner = UUID()
        let original = try await coordinator.create(title: "Harbor", width: 24, height: 16, owner: owner).version.project
        try await coordinator.close(original, owner: owner)
        let files = try Self.files(in: root)

        let copy = try store.duplicate(original)
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(try store.load(copy).title, "Harbor copy")
        XCTAssertEqual(try store.load(original).title, "Harbor")
        let after = try Self.files(in: root)
        for (name, bytes) in files { XCTAssertEqual(after[name], bytes, "\(name) is as it was") }
        XCTAssertEqual(after.count, files.count * 2)
        let opened = try await coordinator.open(copy, owner: owner)
        XCTAssertEqual(opened.title, "Harbor copy")
        XCTAssertEqual([opened.width, opened.height], [24, 16])
        try await coordinator.close(copy, owner: owner)

        // The longest name still takes " copy".
        try await coordinator.rename(original, title: String(repeating: "a", count: 120))
        let long = try store.load(store.duplicate(original)).title
        XCTAssertEqual(long, String(repeating: "a", count: 115) + " copy")
    }

    private static func files(in root: URL) throws -> [String: Data] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .reduce(into: [:]) { $0[$1.lastPathComponent] = try Data(contentsOf: $1) }
    }

    // MARK: A fold

    func testFoldKeepsTheToolAndZoom() async throws {
        let model = try await imagesAskEditor(self)
        let (hosting, window) = try await host(model)
        model.openTool(.paint)
        hosting.settle(window)
        // After the brush's options have taken their room, which keeps the scale by changing the zoom.
        model.zoom = 2
        hosting.settle(window)
        XCTAssertEqual(model.layoutMode, .compact)
        XCTAssertNotNil(hosting.element("images.inspector.paint", in: window), "the Brush panel is open")
        let canvas = try canvas(in: window)
        for (mode, size) in Self.folds {
            resize(window, to: size, hosting)
            XCTAssertEqual(model.layoutMode, mode)
            XCTAssertEqual(model.selectedTool, .paint, "\(mode)")
            XCTAssertEqual(model.zoom, 2, accuracy: 0.001, "\(mode)")
            XCTAssertTrue(try self.canvas(in: window) === canvas, "\(mode): the same canvas")
            XCTAssertEqual(hosting.element("images.inspector.paint", in: window) != nil, mode != .wide, "\(mode)")
            XCTAssertEqual(hosting.element("images.panel.tab.properties", in: window) != nil, mode == .wide, "\(mode)")
            XCTAssertNotNil(hosting.element("images.panel.brush.mode", in: window), "\(mode): the brush's settings are open")
        }
    }

    /// A layer's name being typed goes from the panel to the inspector and back with what was typed, and commits nothing.
    func testFoldKeepsARenameInProgress() async throws {
        let model = try await imagesAskEditor(self)
        model.layerRenameGrace = .milliseconds(100)
        let (hosting, window) = try await host(model)
        model.openTool(.layers)
        hosting.settle(window)
        let revision = model.snapshot.version.revision
        let field = try await rename(in: window, model, hosting)
        field.selectAll(nil)
        field.insertText("Sky")
        for (mode, size) in Self.folds {
            resize(window, to: size, hosting)
            try await Task.sleep(for: .milliseconds(250))
            hosting.settle(window)
            XCTAssertEqual(model.layoutMode, mode)
            XCTAssertEqual(model.selectedTool, .layers, "\(mode)")
            XCTAssertNotNil(model.layerRename, "\(mode): still renaming")
            XCTAssertEqual(try textField(in: window).text, "Sky", "\(mode)")
            XCTAssertEqual(model.snapshot.version.revision, revision, "\(mode): nothing is committed")
        }
        model.cancelLayerRename()
    }

    /// Compact again last: a panel that had to wait for the inspector to go comes back too.
    private static let folds: [(ImagesLayoutMode, CGSize)] = [
        (.wide, CGSize(width: 800, height: 1100)), (.compact, CGSize(width: 390, height: 844)),
        (.tabletop, CGSize(width: 951, height: 669)), (.compact, CGSize(width: 390, height: 844)),
    ]

    // MARK: Helpers

    private static let wide = CGSize(width: 800, height: 1100)
    /// The Duo's inner display, and an on-screen keyboard over it.
    private static let inner = CGSize(width: 951, height: 669), keyboard: CGFloat = 300
    /// How tall `host`'s stand-in keyboard is: less by what the device keeps above the shell, so the shell has the same room
    /// on every one.
    private var keyboardHeight = keyboard

    /// Starts typing the active layer's name, by its row.
    private func rename(in window: UIWindow, _ model: ImagesEditorModel, _ hosting: SlidesHosting) async throws -> UITextField {
        let layer = try XCTUnwrap(model.snapshot.document?.activeLayer)
        var found: NSObject?
        try await wait {
            hosting.settle(window)
            found = hosting.elements(in: window).first {
                SlidesHosting.identifier($0) == "images.layers.row.\(layer)" && $0.isAccessibilityElement
            }
            return found != nil
        }
        XCTAssertTrue(try XCTUnwrap(found).accessibilityActivate())
        hosting.settle(window)
        return try textField(in: window)
    }

    /// The text input `id`, else the `index`th on screen from the top.
    private func input(_ id: String, at index: Int, in window: UIWindow, line: UInt = #line) throws -> UIView {
        let inputs = (views(UITextField.self, in: window) + views(UITextView.self, in: window))
            .sorted { $0.convert($0.bounds, to: window).minY < $1.convert($1.bounds, to: window).minY }
        return try XCTUnwrap(inputs.first { $0.accessibilityIdentifier == id } ?? (inputs.count > index ? inputs[index] : nil),
                             "\(id) in \(inputs.count)", line: line)
    }

    /// Focuses `field` without the simulator's own keyboard: the editor's stand-in is there instead.
    private func focus(_ field: UIView, _ hosting: SlidesHosting, _ window: UIWindow, line: UInt = #line) async throws {
        (field as? UITextField)?.inputView = UIView()
        (field as? UITextView)?.inputView = UIView()
        XCTAssertTrue(field.becomeFirstResponder(), line: line)
        // As the real keyboard does once it is up. The scroll to the field is a task: it runs while the test waits, not while
        // it settles.
        NotificationCenter.default.post(name: UIResponder.keyboardDidShowNotification, object: nil)
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(50))
            hosting.settle(window, turns: 4)
        }
        XCTAssertTrue(field.isFirstResponder, "the focus stays", line: line)
    }

    /// `field`'s well is whole under `top`, above the keyboard and inside what scrolls it.
    private func assertWhole(_ field: UIView, under top: CGFloat, in window: UIWindow, line: UInt = #line) throws {
        let text = field.convert(field.bounds, to: window)
        let well = text.insetBy(dx: 0, dy: min(0, (text.height - SenkoControl.hitArea) / 2))
        var scroll = field.superview
        while let view = scroll, !(view is UIScrollView && !(view is UITextView)) { scroll = view.superview }
        let clip = try XCTUnwrap(scroll, "it scrolls", line: line)
        let seen = clip.convert(clip.bounds, to: window)
        let numbers = "field \(well), its scroll view \(seen), header to \(top), keyboard from \(window.bounds.maxY - keyboardHeight)"
        XCTAssertGreaterThanOrEqual(well.minY, max(top, seen.minY) - 0.5, numbers, line: line)
        XCTAssertLessThanOrEqual(well.maxY, min(window.bounds.maxY - keyboardHeight, seen.maxY) + 0.5, numbers, line: line)
    }

    /// The engine's command `id`, as Effects and More list it.
    private func command(_ id: String, in model: ImagesEditorModel) async throws -> ImagesRegisteredCommand {
        model.commands = try await model.coordinator.commands(model.id)
        return try XCTUnwrap(model.commands.first { $0.id == id }, id)
    }

    private func open(_ command: ImagesRegisteredCommand, in model: ImagesEditorModel) { model.openCommand(command) }

    /// The panel of the open command and its Apply.
    private func commandPanel(_ model: ImagesEditorModel, line: UInt = #line) throws -> (panel: StudioPanel, canApply: Bool, apply: () -> Void) {
        let panel = try XCTUnwrap(model.shellPanel(room: .replacesWorkspace), line: line)
        guard case let .command(canApply, apply) = panel.kind else {
            XCTFail("\(panel.id) isn't a command's panel", line: line)
            throw CancellationError()
        }
        return (panel, canApply, apply)
    }

    private func presented(in window: UIWindow) -> UIViewController? { window.rootViewController?.presentedViewController }

    /// The system's Share sheet is up.
    private func sharing(in window: UIWindow) -> Bool {
        func has(_ controller: UIViewController) -> Bool { controller is UIActivityViewController || controller.children.contains(where: has) }
        return presented(in: window).map { !$0.isBeingDismissed && has($0) } ?? false
    }

    private func actions(share: @escaping @MainActor (String) async -> Void = { _ in }, imageSize: @escaping () -> Void = {},
                         delete: @escaping () -> Void = {}) -> ImagesShellActions {
        ImagesShellActions(share: share, imageSize: imageSize, history: {}, delete: delete)
    }

    private func wait(_ done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(done(), "timed out", line: line)
    }

    /// The editor in a phone's window, half open: only a window with the inner display's room and shape has a crease. No
    /// insets and no side rail, whatever device runs the test. `keyboard`: while something is typed the editor's own stand-in
    /// is up, for no real one rises here.
    private func host(_ model: ImagesEditorModel, size: CGSize = CGSize(width: 390, height: 844), keyboard: Bool = false,
                      posture: String = "partiallyOpen", onClose: @escaping () -> Void = {}) async throws -> (SlidesHosting, UIWindow) {
        UserDefaults.standard.set(posture, forKey: "debug.hingePosture")
        let hosting = SlidesHosting()
        self.hosting = hosting
        try await hosting.waitForScene()
        let window = hosting.host(ImagesEditorView(model: model, sideRailOverride: false, onClose: onClose), width: size.width, height: size.height,
                                  safeArea: false, insets: .zero)
        if keyboard {
            keyboardHeight = Self.keyboard - (try shellBar(in: window).minY)
            UserDefaults.standard.set(Double(keyboardHeight), forKey: "imagesDebugKeyboardHeight")
        }
        return (hosting, window)
    }

    /// The shell's own bar, wherever the device puts it: Close is as tall.
    private func shellBar(in window: UIWindow, line: UInt = #line) throws -> CGRect {
        let bar = try XCTUnwrap(hosting?.element("images.editor.done", in: window), line: line).accessibilityFrame
        XCTAssertEqual(bar.height, ShellMetrics.bar, accuracy: 0.5, line: line)
        return bar
    }

    private func resize(_ window: UIWindow, to size: CGSize, _ hosting: SlidesHosting) {
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        hosting.settle(window, turns: 12)
    }

    private func canvas(in window: UIWindow) throws -> UIView {
        try XCTUnwrap(views(ImagesCanvasTouchSurface.TouchView.self, in: window).first, "the canvas")
    }

    private func textField(in window: UIWindow) throws -> UITextField {
        try XCTUnwrap(views(UITextField.self, in: window).first { $0.accessibilityIdentifier == "images.layers.rename" }
                      ?? views(UITextField.self, in: window).first, "the layer's name field")
    }

    private func views<V: UIView>(_ type: V.Type, in view: UIView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { views(type, in: $0) }
    }
}
