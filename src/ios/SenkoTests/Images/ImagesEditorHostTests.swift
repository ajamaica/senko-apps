import XCTest
import CoreGraphics
@testable import Senko

/// ImagesEditorHost on a real image (phase 4 Task 1): the tools, prompt section and note; the lazy mark and lock; one
/// Undo step per message on every way out; the guarded panel Undo; stale edits; the selection chip rule; senko_picture;
/// the chat's senko-images on the open image; a real chat run. Scenarios ported from ImagesAskModelTests.
/// Android twin: ImagesEditorHostTest.kt.
@MainActor
final class ImagesEditorHostTests: XCTestCase {
    override func setUp() async throws { try requireEnglishStrings() }

    // MARK: Helpers

    private func host(_ editor: ImagesEditorModel, pictures: ImagesPictureGenerator? = nil) throws -> ImagesEditorHost {
        let host = try XCTUnwrap(ImagesEditorHost(editor: editor, pictures: pictures ?? ScriptedImagesPictureGenerator(delay: .milliseconds(5))))
        host.chatSessionID = { Self.chat }
        addTeardownBlock { await host.settled() }
        return host
    }

    private func scripted(_ configure: (inout ScriptedImagesPictureGenerator) -> Void = { _ in }) -> (ScriptedImagesPictureGenerator, ImagesPictureRequests) {
        let requests = ImagesPictureRequests()
        var generator = ScriptedImagesPictureGenerator(delay: .milliseconds(5), requests: requests)
        configure(&generator)
        return (generator, requests)
    }

    private func call(_ host: ImagesEditorHost, _ name: String, _ args: [String: Any]) async -> EditorHostToolResult {
        await host.handle(name: name, argumentsJSON: AgentTranscript.json(args))
    }

    private func edit(_ host: ImagesEditorHost, _ commands: String) async -> EditorHostToolResult {
        await call(host, ImagesAsk.toolName, ["action": "edit", "commands": commands])
    }

    /// The chat session the hosts' panels are attached to (senko-images routing is by session).
    private static let chat = "images-host-chat"

    private static let newLayer = "[{\"id\":\"layer.new.layer\",\"params\":{}}]"
    private static let fill = "[{\"id\":\"layer.new.layer\",\"params\":{}},{\"id\":\"edit.fill\",\"params\":{\"color\":\"#1F4E79\"}}]"

    private func addLayer(_ host: ImagesEditorHost) async -> EditorHostToolResult { await edit(host, Self.newLayer) }

    private func outline(_ host: ImagesEditorHost) async -> EditorHostToolResult {
        await call(host, ImagesAsk.toolName, ["action": "outline"])
    }

    private func picture(_ host: ImagesEditorHost, _ prompt: String, mode: String) async -> EditorHostToolResult {
        await call(host, ImagesAsk.pictureToolName, ["prompt": prompt, "mode": mode])
    }

    private func end(_ host: ImagesEditorHost, _ outcome: EditorMessageOutcome = .completed) async {
        host.endMessage(outcome)
        await host.settled()
    }

    /// Another writer that doesn't go through the host (another device's or another chat's write): one new layer through
    /// the coordinator's agent path.
    private func outside(_ editor: ImagesEditorModel) async throws {
        let current = try await editor.coordinator.current(editor.id)
        _ = try await editor.coordinator.agentEdit(editor.id, revision: current.version.revision, commands: [.init(id: "layer.new.layer")])
    }

    private func select(_ editor: ImagesEditorModel, _ x: Int, _ y: Int, _ width: Int, _ height: Int) async {
        await editor.run("select.rect", ["x": .number(Double(x)), "y": .number(Double(y)), "width": .number(Double(width)),
                                         "height": .number(Double(height))])
        XCTAssertNil(editor.error)
    }

    /// The active canvas's RGBA at (x, y).
    private func pixel(_ editor: ImagesEditorModel, _ x: Int, _ y: Int) -> [UInt8] {
        let offset = (y * editor.snapshot.width + x) * 4
        return Array(editor.snapshot.rgba[offset..<offset + 4])
    }

    /// A squash now fails: no mark is left holding state.
    private func assertNoMark(_ editor: ImagesEditorModel, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await editor.coordinator.runResult(.init(id: "senko.history.squash"), expected: editor.snapshot.version)
            XCTFail("a mark was left", file: file, line: line)
        } catch {}
    }

    // MARK: Surface

    func testToolsAreTheImagesAskTools() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        XCTAssertEqual(host.tools.map(\.name), [ImagesAsk.tool.name, ImagesAsk.pictureTool.name])
        XCTAssertEqual(host.tools.map(\.description), [ImagesAsk.tool.description, ImagesAsk.pictureTool.description])
        XCTAssertEqual(host.tools.map { $0.parameters.keys.sorted() },
                       [ImagesAsk.tool.parameters.keys.sorted(), ImagesAsk.pictureTool.parameters.keys.sorted()])
    }

    func testDocumentRefAndPromptSection() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        XCTAssertEqual(host.projectID, editor.id)
        XCTAssertEqual(host.documentRef.kind, "photos")
        XCTAssertEqual(host.documentRef.id, editor.id.rawValue.uuidString)
        XCTAssertEqual(host.documentRef.name, "Ask")
        let prompt = host.promptSection
        XCTAssertTrue(prompt.hasPrefix("You are inside the user's photo 'Ask'. Change it only with senko_images and senko_picture; "
                                       + "never recreate it as a file or describe edits instead of making them, unless the user asks for a file. "
                                       + "Read before you edit."), prompt)
        XCTAssertTrue(prompt.contains("- outline: ") && prompt.contains("- commands: ") && prompt.contains("- edit: "), prompt)
        XCTAssertTrue(prompt.contains("Use senko_picture to make imagery"), prompt)
        XCTAssertTrue(prompt.contains("stale_revision") && prompt.contains("read it again"), prompt)
        XCTAssertTrue(prompt.contains("Don't save the document's contents to memory unless the user asks."), prompt)
        XCTAssertFalse(prompt.contains("Each request stands alone"), "the chat keeps the conversation now")
        XCTAssertFalse(prompt.contains("in the user's language"), "the chat prompt already says it")
        XCTAssertFalse(prompt.contains("{name}"))
    }

    func testNoImageNoHost() async throws {
        let editor = try await imagesAskEditor(self)
        _ = await editor.close()
        XCTAssertNil(ImagesEditorHost(editor: editor, pictures: ScriptedImagesPictureGenerator()), "the host is for the image open now")
    }

    func testContextNoteHasTheCanvasTheLayerAndTheChip() async throws {
        let editor = try await imagesAskEditor(self, width: 96, height: 64)
        await select(editor, 8, 8, 16, 12)
        let host = try host(editor)
        let active = try XCTUnwrap(editor.snapshot.document?.active)
        var note = await host.contextNote()
        XCTAssertTrue(note.contains("Image: Ask, 96x64 px"), note)
        XCTAssertTrue(note.contains("Active layer: \(active.name) ("), note)
        XCTAssertFalse(note.contains("Selected") || note.contains("Selection:"), "no chip, no selection: \(note)")
        XCTAssertEqual(host.state.contextLine, active.name)
        host.setChip(withSelection: true)
        let chip = try XCTUnwrap(host.state.chip)
        XCTAssertEqual(chip.label, "Selection · 16 × 12 px")
        note = await host.contextNote()
        XCTAssertTrue(note.contains("Selected: Selection · 16 × 12 px"), note)
        XCTAssertTrue(note.contains("Selection: 16x12 px at x 8, y 8"), note)
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
        note = await host.contextNote()
        XCTAssertFalse(note.contains("Selected") || note.contains("Selection:"), "removing the chip drops it: \(note)")
        await editor.run("select.deselect")
        host.setChip(withSelection: true)
        XCTAssertNil(host.state.chip, "no selection, no chip")
    }

    // MARK: Mark, lock and one Undo step

    func testReadingTakesNoLock() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        host.beginMessage()
        let read = await outline(host)
        XCTAssertTrue(read.success, read.text)
        XCTAssertTrue(read.text.contains("\"layers\""), read.text)
        let commands = await call(host, ImagesAsk.toolName, ["action": "commands", "filter": "layer"])
        XCTAssertTrue(commands.success, commands.text)
        XCTAssertEqual(host.marks, 0, "reads never mark")
        XCTAssertEqual(host.holds, 0, "reads never lock")
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        await end(host)
        XCTAssertEqual(host.state.undo, .none, "a message that only read offers no Undo")
        await assertNoMark(editor)
    }

    func testTheFirstEditTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        let one = await addLayer(host)
        XCTAssertTrue(one.success, one.text)
        XCTAssertTrue(one.text.contains("\"ok\":true"), one.text)
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(host.holds, 1)
        XCTAssertTrue(editor.askHolding)
        XCTAssertTrue(editor.busy)
        XCTAssertTrue(host.state.senkoEditing)
        let two = await addLayer(host)
        XCTAssertTrue(two.success, two.text)
        XCTAssertEqual(host.marks, 1, "the mark is taken once per message")
        XCTAssertEqual(host.holds, 1, "the lock is taken once per message")
        await end(host)
        XCTAssertEqual(editor.askLayers.count, layers + 2)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "both batches are one step")
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, .available)
        XCTAssertFalse(editor.agentNotice, "the host's own revisions don't raise the chat's banner")
        await assertNoMark(editor)
    }

    func testThePanelsUndoTakesTheMessageBack() async throws {
        let editor = try await imagesAskEditor(self)
        let rgba = editor.snapshot.rgba, layers = editor.askLayers.map(\.id), steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await edit(host, Self.fill)
        _ = await picture(host, "A mountain", mode: "new")
        await end(host, .failed)
        XCTAssertEqual(host.state.undo, .available, "an error still squashes")
        XCTAssertNotEqual(editor.snapshot.rgba, rgba)
        host.state.onUndo()
        try await slidesAskWait { host.state.undo == .none }
        XCTAssertEqual(editor.askLayers.map(\.id), layers, "one Undo takes the whole message back")
        XCTAssertEqual(editor.snapshot.rgba, rgba)
        XCTAssertEqual(editor.askHistory.count, steps)
    }

    func testTheNextMessageIsItsOwnStep() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        await end(host)
        host.beginMessage()
        let two = await addLayer(host)
        XCTAssertTrue(two.success, "the squash didn't make Senko's own view stale: \(two.text)")
        await end(host)
        XCTAssertEqual(host.marks, 2)
        XCTAssertEqual(editor.askHistory.count, steps + 2)
        await host.undo()
        XCTAssertEqual(editor.askLayers.count, layers + 1, "each message is its own step")
    }

    func testUndoAfterAUserChangeIsUnavailable() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        XCTAssertTrue(host.canUndo)
        editor.busy = true
        XCTAssertFalse(host.canUndo, "the panel's Undo waits while other work runs")
        editor.busy = false
        await editor.run("layer.new.layer")
        let layers = editor.askLayers.count
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(ImagesEditorHost.changedSinceMessage))
        XCTAssertEqual(ImagesEditorHost.changedSinceMessage, "The image changed since, so Undo is off.")
        XCTAssertFalse(host.canUndo)
        host.state.onUndo()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(editor.askLayers.count, layers, "Undo did nothing")
    }

    /// Review Focus 1: before Senko's first change the user edits freely; from it until the message ends, user edits wait;
    /// Undo never takes the user's edit.
    func testAUserEditWhileLockedIsRefused() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        await editor.run("layer.new.layer")
        XCTAssertEqual(editor.askLayers.count, layers + 1, "reading doesn't lock")
        _ = await outline(host)
        let senko = await addLayer(host)
        XCTAssertTrue(senko.success, senko.text)
        await editor.run("layer.new.layer")
        XCTAssertEqual(editor.askLayers.count, layers + 2, "a user command doesn't start while Senko edits")
        await editor.apply(.undo)
        XCTAssertEqual(editor.askLayers.count, layers + 2, "nor does the user's Undo")
        await end(host, .stopped)
        await editor.run("layer.new.layer")
        XCTAssertEqual(editor.askLayers.count, layers + 3, "the user edits again once the message ended")
        await editor.apply(.undo)
        await editor.apply(.undo)
        XCTAssertEqual(editor.askLayers.count, layers + 1, "Undo never removes the user's edit before Senko's")
    }

    func testEveryOutcomeSquashes() async throws {
        let editor = try await imagesAskEditor(self)
        let steps = editor.askHistory.count
        let host = try host(editor)
        for (index, outcome) in [EditorMessageOutcome.completed, .stopped, .failed, .limit].enumerated() {
            host.beginMessage()
            _ = await addLayer(host)
            _ = await addLayer(host)
            await end(host, outcome)
            XCTAssertFalse(editor.busy, "\(outcome)")
            XCTAssertEqual(editor.askHistory.count, steps + index + 1, "\(outcome)")
            XCTAssertEqual(editor.askHistory.last, "Senko Edit", "\(outcome)")
            XCTAssertEqual(host.state.undo, .available, "\(outcome)")
        }
    }

    /// The chat runs a turn's tool calls in parallel: two edits started together run one after the other in the host,
    /// with one mark, no false stale refusal and one Undo step.
    func testConcurrentEditsInOneTurnAreOneStep() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        let args = AgentTranscript.json(["action": "edit", "commands": Self.newLayer])
        let one = Task { await host.handle(name: ImagesAsk.toolName, argumentsJSON: args) }
        let two = Task { await host.handle(name: ImagesAsk.toolName, argumentsJSON: args) }
        let results = [await one.value, await two.value]
        XCTAssertTrue(results.allSatisfy(\.success), results.map(\.text).joined(separator: "\n"))
        await end(host)
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(editor.askLayers.count, layers + 2)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
    }

    /// A pending transform is committed, a name being typed applied and a crop frame dropped before Senko's first change.
    func testTheFirstChangeCommitsPendingWorkFirst() async throws {
        let editor = try await imagesAskEditor(self)
        await editor.run("layer.new.layer")
        await select(editor, 4, 4, 16, 16)
        await editor.run("edit.fill", ["color": .string("#ff0000")])
        await editor.run("select.deselect")
        let layer = try XCTUnwrap(editor.snapshot.document?.activeLayer)
        editor.openTool(.move)
        let target = try XCTUnwrap(editor.transformTarget)
        await editor.finishMove(target, to: CGRect(x: target.rect.minX, y: target.rect.minY, width: target.rect.width * 2,
                                                   height: target.rect.height * 2), angle: 0)
        XCTAssertNotNil(editor.pending)
        let panel = UUID()
        editor.beginLayerRename(layer, name: "Layer", owner: panel)
        editor.layerRenameSource = (panel, { "Sky" })
        let steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        // Senko hasn't read yet: its first edit goes out at the image as it is once the user's work landed.
        let first = await addLayer(host)
        XCTAssertTrue(first.success, first.text)
        XCTAssertNil(editor.pending)
        XCTAssertNil(editor.layerRename)
        XCTAssertEqual(editor.askLayers.first { $0.id == layer }?.name, "Sky")
        await end(host)
        XCTAssertEqual(editor.askHistory.count, steps + 3, "the rename, the transform, then Senko's one step")
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        await host.undo()
        XCTAssertEqual(editor.askHistory.count, steps + 2, "Undo takes back Senko's step only")
        editor.openTool(.crop)
        editor.setCropRect(CGRect(x: 8, y: 8, width: 20, height: 20))
        XCTAssertTrue(editor.cropDirty)
        host.beginMessage()
        _ = await outline(host)
        _ = await addLayer(host)
        await end(host)
        XCTAssertFalse(editor.cropDirty)
        XCTAssertEqual(editor.snapshot.width, 64, "the crop frame was dropped, never applied")
    }

    // MARK: Closing the editor

    /// Review Focus 2: the editor closes mid-message; the message still squashes into one step, the lock goes, the parked
    /// selection comes back, and the image closes.
    func testStoppedWithTheEditorClosingStillSquashesAndReleases() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        _ = await addLayer(host)
        XCTAssertFalse(editor.snapshot.document?.hasSelection ?? true, "chip off: the selection is parked")
        let closing = Task { await editor.close() }
        for _ in 0..<1000 where !editor.closing { await Task.yield() }
        XCTAssertTrue(editor.closing)
        let late = await addLayer(host)
        XCTAssertFalse(late.success, "no change once the editor is closing: \(late.text)")
        host.endMessage(.stopped)
        await host.settled()
        let closed = await closing.value
        XCTAssertTrue(closed)
        XCTAssertTrue(editor.isEnded)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askLayers.count, layers + 2)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "squashed before the image closed")
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the parked selection is back")
        XCTAssertEqual(editor.askAlphaChannels, channels)
        let after = await addLayer(host)
        XCTAssertFalse(after.success)
        XCTAssertTrue(after.text.contains("closed"), after.text)
    }

    // MARK: Stale edits

    /// Another writer moves the image after Senko's read: the edit is refused with re-read guidance; an edit without a
    /// fresh read is refused again (never a blind retry), and the second refusal tells Senko to stop.
    func testAStaleEditIsRefusedWithReReadGuidance() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        await editor.run("layer.new.layer")
        let stale = await addLayer(host)
        XCTAssertFalse(stale.success)
        XCTAssertTrue(stale.text.contains("stale_revision") && stale.text.contains("Read it again with outline"), stale.text)
        XCTAssertFalse(editor.askHolding, "nothing of Senko's landed: the user isn't locked out")
        XCTAssertFalse(host.state.senkoEditing)
        let blind = await addLayer(host)
        XCTAssertFalse(blind.success, "no blind retry: \(blind.text)")
        XCTAssertTrue(blind.text.contains("keeps changing"), blind.text)
        let third = await addLayer(host)
        XCTAssertTrue(third.text.contains("keeps changing"), "no third try: \(third.text)")
        XCTAssertEqual(editor.askLayers.count, layers + 1, "only the user's layer")
        await end(host)
        XCTAssertEqual(host.state.undo, .none)
        await assertNoMark(editor)
        host.beginMessage()
        _ = await outline(host)
        let fresh = await addLayer(host)
        XCTAssertTrue(fresh.success, "a new message starts over after a read: \(fresh.text)")
        await end(host)
    }

    /// A step refused stale with the mark set and nothing of Senko's landed: the mark goes, the lock goes.
    func testAStaleRefusalBeforeAnyChangeLeavesNoMark() async throws {
        let editor = try await imagesAskEditor(self)
        let steps = editor.askHistory.count
        let host = try host(editor)
        let fired = AskTestCounter()
        host.testAfterMark = { [self] in
            guard fired.next() == 0 else { return }
            try await outside(editor)
        }
        host.beginMessage()
        _ = await outline(host)
        let result = await addLayer(host)
        XCTAssertTrue(result.text.contains("stale_revision"), result.text)
        XCTAssertFalse(editor.askHolding)
        await end(host)
        await editor.refresh()
        XCTAssertEqual(editor.askHistory.count, steps + 1, "only the other writer's step")
        XCTAssertEqual(host.state.undo, .none)
        await assertNoMark(editor)
    }

    /// Another writer that bypasses the host lands between two of Senko's steps: nothing is folded and Undo is off.
    func testAnInterleavedWriteIsNotFolded() async throws {
        let editor = try await imagesAskEditor(self)
        let steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        try await outside(editor)
        _ = await outline(host)
        let second = await addLayer(host)
        XCTAssertTrue(second.success, "Senko's step after its re-read landed: \(second.text)")
        await end(host)
        XCTAssertEqual(editor.askHistory.count, steps + 3, "Senko's two steps and the other writer's stay apart")
        XCTAssertEqual(host.state.undo, .unavailable(ImagesEditorHost.changedSinceMessage))
        await assertNoMark(editor)
        XCTAssertFalse(editor.busy)
    }

    /// Senko's own reads between its steps never count as another writer.
    func testOwnReadBetweenSenkoStepsStillFolds() async throws {
        let editor = try await imagesAskEditor(self)
        let steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        _ = await outline(host)
        _ = await addLayer(host)
        await end(host)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(host.state.undo, .available)
        await assertNoMark(editor)
    }

    /// A refused command, a host-only command and a bad batch change nothing and take no lock.
    func testRefusedCommandsChangeNothing() async throws {
        let editor = try await imagesAskEditor(self)
        let revision = editor.snapshot.version.revision
        let host = try host(editor)
        host.beginMessage()
        let save = await edit(host, "[{\"id\":\"file.save\",\"params\":{}}]")
        XCTAssertTrue(save.text.contains("not_allowed") && save.text.contains("file.save"), save.text)
        let squash = await edit(host, "[{\"id\":\"senko.history.squash\"}]")
        XCTAssertTrue(squash.text.contains("not_allowed"), squash.text)
        let bad = await edit(host, "not json")
        XCTAssertTrue(bad.text.contains("invalid"), bad.text)
        let unknown = await call(host, "senko_other", [:])
        XCTAssertTrue(unknown.text.contains("invalid"), unknown.text)
        XCTAssertFalse([save, squash, bad, unknown].contains { $0.success })
        XCTAssertEqual(host.holds, 0)
        await end(host)
        XCTAssertEqual(editor.snapshot.version.revision, revision)
    }

    // MARK: The selection chip

    /// An edit answers with what its commands found, without the host's own parking steps, and the canvas size.
    func testEditAnswersWithItsCommandsResults() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let host = try host(editor)
        host.beginMessage()
        let sampled = await edit(host, "[{\"id\":\"document.sampleColor\",\"params\":{\"x\":1,\"y\":1}}]")
        let answer = try JSONDecoder().decode(ImagesJSON.self, from: Data(sampled.text.utf8))
        guard case .object(let object) = answer, case .array(let results)? = object["results"], case .array(let color)? = results.first else {
            return XCTFail(sampled.text)
        }
        XCTAssertEqual(results.count, 1, "the parking steps' answers are left out")
        XCTAssertEqual(color.count, 4)
        XCTAssertEqual(object["width"], .number(64))
        await end(host)
    }

    /// Chip off, a selection Senko made itself: it reads it and fills it, and the user's own comes back afterwards.
    func testSenkoFillsASelectionItMade() async throws {
        for userSelected in [false, true] {
            let editor = try await imagesAskEditor(self)
            if userSelected { await select(editor, 8, 8, 16, 16) }
            let box = editor.snapshot.document?.selectionBounds
            let (pictures, requests) = scripted()
            let host = try host(editor, pictures: pictures)
            host.beginMessage()
            let refused = await picture(host, "A hat", mode: "selection")
            XCTAssertTrue(refused.text.contains("no_selection"), refused.text)
            let made = await edit(host, "[{\"id\":\"select.rect\",\"params\":{\"x\":20,\"y\":20,\"width\":10,\"height\":10}}]")
            XCTAssertTrue(made.text.contains("\"selection\":[20,20,10,10]"), made.text)
            let filled = await picture(host, "A hat", mode: "selection")
            XCTAssertTrue(filled.success, filled.text)
            XCTAssertEqual(requests.all.count, 1)
            await end(host)
            if userSelected { XCTAssertEqual(editor.snapshot.document?.selectionBounds, box) }
            host.setChip(withSelection: false)
            host.beginMessage()
            let read = await outline(host)
            XCTAssertFalse(read.text.contains("\"selection\""), "only for the message that made it")
            await end(host)
        }
    }

    /// A crop frame the user drew is in the note, also after Senko's first change dropped it, until the message ends.
    func testNoteGivesTheDrawnCropFrame() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        var note = await host.contextNote()
        XCTAssertFalse(note.contains("Crop frame"), note)
        editor.selectedTool = .crop
        editor.crop = ImagesCropDraft(rect: CGRect(x: 4, y: 6, width: 20, height: 10), aspect: nil, angle: 0)
        host.beginMessage()
        let line = "Crop frame the user drew, not applied yet: 20x10 px at x 4, y 6, angle 0.0"
        note = await host.contextNote()
        XCTAssertTrue(note.contains(line), note)
        _ = await addLayer(host)
        XCTAssertFalse(editor.cropDirty)
        note = await host.contextNote()
        XCTAssertTrue(note.contains(line), note)
        _ = await edit(host, "[{\"id\":\"image.crop\",\"params\":{\"x\":4,\"y\":6,\"width\":20,\"height\":10}}]")
        XCTAssertEqual(editor.snapshot.document?.width, 20)
        note = await host.contextNote()
        XCTAssertFalse(note.contains("Crop frame"), "cropped: the frame means nothing now")
        await end(host)
    }

    /// The real registry: without a filter every name fits, grouped; none a batch refuses; a filter gives whole parameters.
    func testCommandListGivesEveryNameThenParameters() async throws {
        let editor = try await imagesAskEditor(self)
        let registered = try await editor.coordinator.commands(editor.id)
        let names = ImagesAsk.commands(registered, filter: nil)
        XCTAssertLessThanOrEqual(names.utf16.count, ImagesAsk.readCap)
        XCTAssertTrue(names.contains("Names only"), String(names.suffix(300)))
        XCTAssertTrue(names.contains("select: ") && names.contains(" subject"), "every group is there")
        XCTAssertFalse(names.contains("setColors") || names.contains("tools: "))
        let shape = ImagesAsk.commands(registered, filter: "Shape create")
        let whole = try XCTUnwrap(registered.first { $0.id == "shape.create" }).params
        XCTAssertGreaterThan(whole.count, 500)
        XCTAssertTrue(shape.contains(String(ImagesAsk.text(.string(whole)).dropFirst().dropLast())), shape)
    }

    /// A selection made while the panel is open goes on the chip, so Senko sees it; one the user removed stays off until
    /// they select again; a message keeps the chip it was sent with and the next one has the selection as it is then.
    func testChipFollowsASelectionMadeWhileThePanelIsOpen() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        host.setChip(withSelection: true)
        XCTAssertNil(host.state.chip)
        await select(editor, 8, 8, 16, 16)
        host.beginMessage()
        XCTAssertEqual(host.state.chip?.label, "Selection · 16 × 16 px")
        let read = await outline(host)
        XCTAssertTrue(read.text.contains("\"selection\":{\"height\":16,\"width\":16,\"x\":8,\"y\":8}"), read.text)
        await select(editor, 4, 4, 20, 10)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(host.state.chip?.label, "Selection · 16 × 16 px", "the running message keeps its chip")
        await end(host)
        XCTAssertEqual(host.state.chip?.label, "Selection · 20 × 10 px")
        host.state.onRemoveChip()
        host.beginMessage()
        XCTAssertNil(host.state.chip, "removed: off until the user selects again")
        await end(host)
        XCTAssertNil(host.state.chip)
        await select(editor, 8, 8, 16, 16)
        try await slidesAskWait(5) { host.state.chip?.label == "Selection · 16 × 16 px" }
        await editor.run("select.deselect")
        try await slidesAskWait(5) { host.state.chip == nil }
    }

    /// `_selectionRule`, chip off: outline leaves the box out; Senko's first edit runs with nothing selected; the user's
    /// selection is parked in a temporary channel and back at the squash, inside the one step.
    func testChipOffParksTheSelectionAndRestoresItAtTheSquash() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, steps = editor.askHistory.count
        let host = try host(editor)
        host.setChip(withSelection: true)
        host.state.onRemoveChip()
        host.beginMessage()
        let read = await outline(host)
        XCTAssertFalse(read.text.contains("\"selection\""), read.text)
        XCTAssertTrue(editor.snapshot.document?.hasSelection == true, "reading parks nothing")
        let filled = await edit(host, Self.fill)
        XCTAssertTrue(filled.success, filled.text)
        XCTAssertFalse(editor.snapshot.document?.hasSelection ?? true, "parked before the first edit")
        XCTAssertEqual(editor.askAlphaChannels, channels + 1, "in a temporary channel")
        let layer = try XCTUnwrap(editor.snapshot.document?.layerBounds?.first { $0.id == editor.snapshot.document?.activeLayer })
        XCTAssertEqual(layer.bounds, [0, 0, 64, 64], "Senko's fill ran with nothing selected")
        await end(host)
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the user's selection is back")
        XCTAssertEqual(editor.askAlphaChannels, channels)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        await host.undo()
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askHistory.count, steps)
        // Chip on: the outline gives the box, and nothing is parked.
        host.setChip(withSelection: true)
        host.beginMessage()
        let seen = await outline(host)
        XCTAssertTrue(seen.text.contains("\"selection\":{\"height\":16,\"width\":16,\"x\":8,\"y\":8}"), seen.text)
        _ = await addLayer(host)
        XCTAssertTrue(editor.snapshot.document?.hasSelection == true)
        await end(host)
    }

    /// The same on Stop: the parked selection is back at the squash.
    func testChipOffSelectionIsRestoredOnStop() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        XCTAssertFalse(editor.snapshot.document?.hasSelection ?? true)
        await end(host, .stopped)
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askAlphaChannels, channels)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(host.state.undo, .available)
    }

    /// Chip off, Senko's first change is a picture: the selection is dropped before the place and back afterwards.
    func testChipOffPictureFirstRestoresSelection() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        let placed = await picture(host, "A mountain", mode: "new")
        XCTAssertTrue(placed.success, placed.text)
        _ = await addLayer(host)
        await end(host)
        XCTAssertNotNil(editor.askLayer(named: "Senko picture"))
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askAlphaChannels, channels)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        await host.undo()
        XCTAssertNil(editor.askLayer(named: "Senko picture"))
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askHistory.count, steps)
    }

    /// Putting the selection back fails: the temporary channel still goes, the steps stay apart, the mark is freed.
    func testFailedRestoreStillDropsTheChannel() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let channels = editor.askAlphaChannels
        let host = try host(editor)
        host.testFailRestore = true
        host.beginMessage()
        _ = await addLayer(host)
        await end(host)
        XCTAssertEqual(editor.askAlphaChannels, channels, "no temporary channel is left")
        XCTAssertEqual(host.state.undo, .unavailable(ImagesEditorHost.changedSinceMessage))
        await assertNoMark(editor)
    }

    /// Another writer after Senko's step: nothing folded, the selection is still put back, and the mark is freed.
    func testForeignWriteRestoresSelectionAndUnmarks() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        try await outside(editor)
        await end(host)
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askAlphaChannels, channels)
        XCTAssertEqual(host.state.undo, .unavailable(ImagesEditorHost.changedSinceMessage))
        await assertNoMark(editor)
    }

    /// Chip off, the picture fails at its place after the selection was parked: History goes back to the mark, so no
    /// empty "Senko Edit" step stays, and the selection and channels are as they were.
    func testChipOffPictureFailureLeavesNoStep() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, history = editor.askHistory
        let host = try host(editor)
        host.testBeforePlace = { throw PhotoCraftSession.BridgeError(code: 5, message: "place refused") }
        host.beginMessage()
        let result = await picture(host, "A mountain", mode: "new")
        XCTAssertTrue(result.text.contains("image_failed") && result.text.contains("place refused"), result.text)
        await end(host)
        XCTAssertEqual(editor.askHistory, history, "no empty Senko Edit step")
        XCTAssertFalse(editor.snapshot.canRedo, "the dropped selection can't be redone")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askAlphaChannels, channels)
        XCTAssertEqual(host.state.undo, .none)
        await assertNoMark(editor)
    }

    /// History trimmed at its limit: the way back to the mark counts Senko's own steps, never past the mark.
    func testChipOffPictureFailureAtHistoryLimitLeavesNoStep() async throws {
        let editor = try await imagesAskEditor(self)
        var length = -1
        for _ in 0..<200 where editor.askHistory.count != length {
            length = editor.askHistory.count
            await editor.run("layer.new.layer", [:])
            XCTAssertNil(editor.error)
        }
        await select(editor, 8, 8, 16, 16)
        let full = editor.askHistory
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, layers = editor.askLayers.map(\.id)
        let host = try host(editor)
        host.testBeforePlace = { throw PhotoCraftSession.BridgeError(code: 5, message: "place refused") }
        host.beginMessage()
        let result = await picture(host, "A mountain", mode: "new")
        XCTAssertTrue(result.text.contains("place refused"), result.text)
        await end(host)
        XCTAssertFalse(editor.askHistory.contains("Senko Edit"), "no empty Senko Edit step: \(editor.askHistory)")
        XCTAssertEqual(editor.askHistory.last, full.last, "back at the mark, not past it")
        XCTAssertEqual(editor.askLayers.map(\.id), layers)
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askAlphaChannels, channels)
        await assertNoMark(editor)
    }

    /// Smart Object contents open over the marked image at the way out can't close: the temporary channel is left for the
    /// editor, which puts the selection back and deletes the channel as soon as the image is active again.
    func testChannelLeftInOpenContentsGoesWhenTheImageIsBack() async throws {
        let editor = try await imagesAskEditor(self, width: 200, height: 150)
        await editor.addImage(try ImagesImportedImage.decode(ScriptedSlidesImageGenerator.png(width: 40, height: 30), name: "Inner.png"))
        let smart = try XCTUnwrap(editor.snapshot.document?.activeLayer)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels
        let host = try host(editor)
        host.testFailClose = true
        host.beginMessage()
        let added = await addLayer(host)
        XCTAssertTrue(added.success, added.text)
        try await editor.askStep(host) { coordinator in
            let next = try await coordinator.run(.init(id: "layer.smartObjects.editContents", params: ["layer": .number(Double(smart))]),
                                                 expected: editor.snapshot.version)
            return ((), next)
        }
        await end(host)
        XCTAssertNotNil(editor.snapshot.document?.contentsParent, "the contents stayed open")
        XCTAssertEqual(editor.askLeftChannel?.channel.hasPrefix("Senko selection "), true)
        await assertNoMark(editor)
        await editor.run("senko.closeContents")
        XCTAssertNil(editor.error)
        try await slidesAskWait(10) { editor.askLeftChannel == nil && !editor.busy }
        XCTAssertNil(editor.snapshot.document?.contentsParent)
        XCTAssertEqual(editor.askAlphaChannels, channels, "no temporary channel is left")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
    }

    // MARK: look

    private func look(_ host: ImagesEditorHost) async -> EditorHostToolResult { await call(host, ImagesAsk.toolName, ["action": "look"]) }

    private func measured(_ result: EditorHostToolResult) throws -> [String: Int] {
        let answer = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.text.utf8)) as? [String: Any], result.text)
        return try XCTUnwrap(answer["look"] as? [String: Int], result.text)
    }

    func testLookShowsThePhotoAndTakesNoLock() async throws {
        let editor = try await imagesAskEditor(self, width: 96, height: 64)
        let host = try host(editor)
        host.beginMessage()
        let result = await look(host)
        XCTAssertTrue(result.success, result.text)
        XCTAssertTrue(try XCTUnwrap(result.imagePNG).starts(with: [0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(result.imageMIME, "image/jpeg")
        XCTAssertNotNil(try measured(result)["brightness"])
        XCTAssertFalse(host.state.senkoEditing, "looking changes nothing")
        await end(host)
        XCTAssertEqual(host.state.undo, .none)
    }

    func testAnEditAnswersWithThePhotoAfterIt() async throws {
        let editor = try await imagesAskEditor(self, width: 96, height: 64)
        let host = try host(editor)
        host.beginMessage()
        let result = await edit(host, Self.fill)
        XCTAssertTrue(result.success, result.text)
        XCTAssertTrue(result.text.contains("\"ok\":true"), result.text)
        XCTAssertEqual(result.imageMIME, "image/jpeg")
        XCTAssertNotNil(result.imagePNG)
        let look = try measured(result)
        XCTAssertEqual([look["red"], look["green"], look["blue"]], [0x1F, 0x4E, 0x79], "the fill, not the photo before it")
        let again = try measured(await self.look(host))
        XCTAssertEqual(again, look)
        await end(host)
    }

    // MARK: senko_picture

    func testSenkoPictureAddsANamedLayerAndReturnsThePicture() async throws {
        let editor = try await imagesAskEditor(self, width: 96, height: 64)
        let (pictures, requests) = scripted()
        let steps = editor.askHistory.count
        let host = try host(editor, pictures: pictures)
        host.beginMessage()
        let result = await picture(host, "A mountain at dawn", mode: "new")
        XCTAssertTrue(result.success, result.text)
        await end(host)
        XCTAssertEqual(requests.all.count, 1)
        XCTAssertNil(requests.all.first?.reference, "a new picture has no reference")
        XCTAssertEqual(requests.all.first?.size, "1536x1024", "the size closest to the canvas's aspect")
        let layer = try XCTUnwrap(editor.askLayer(named: "Senko picture"), "\(editor.askLayers.map(\.name))")
        XCTAssertEqual(layer.kind, "Smart Object")
        XCTAssertTrue(result.text.contains("\"layer\":\(layer.id)") && result.text.contains("\"box\":["), result.text)
        let png = try XCTUnwrap(result.imagePNG, "the picture goes back to the chat")
        XCTAssertTrue(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(ImagesAskRaster.size(png).map { "\($0.0)x\($0.1)" }, "1536x1024")
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(host.state.undo, .available)
    }

    func testFillMasksToSelectionAndKeepsSelection() async throws {
        let editor = try await imagesAskEditor(self, width: 200, height: 150)
        await select(editor, 80, 60, 40, 30)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, steps = editor.askHistory.count
        let plan = ImagesAsk.fillPlan(canvas: (200, 150), selection: [80, 60, 120, 90])
        let outside = (plan.rect[0] + 2, plan.rect[1] + 2)
        let outsideBefore = pixel(editor, outside.0, outside.1), insideBefore = pixel(editor, 100, 75)
        let (pictures, requests) = scripted()
        let host = try host(editor, pictures: pictures)
        host.setChip(withSelection: true)
        host.beginMessage()
        let result = await picture(host, "A red flower", mode: "selection")
        XCTAssertTrue(result.success, result.text)
        XCTAssertNotNil(result.imagePNG)
        await end(host)
        XCTAssertEqual(pixel(editor, outside.0, outside.1), outsideBefore, "the mask hides the picture outside the selection")
        XCTAssertNotEqual(pixel(editor, 100, 75), insideBefore, "the picture shows inside it")
        let request = try XCTUnwrap(requests.all.first)
        XCTAssertEqual(request.size, plan.size)
        XCTAssertNotNil(request.reference)
        let layer = try XCTUnwrap(editor.askLayer(named: "Senko fill"))
        XCTAssertTrue(layer.hasMask, "masked to the selection")
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the user's selection is as it was")
        XCTAssertEqual(editor.askAlphaChannels, channels, "no temporary channel is left")
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(host.state.undo, .available)
    }

    func testFillInsideSmartObjectContents() async throws {
        let editor = try await imagesAskEditor(self, width: 200, height: 150)
        await editor.addImage(try ImagesImportedImage.decode(ScriptedSlidesImageGenerator.png(width: 40, height: 30), name: "Inner.png"))
        let smart = try XCTUnwrap(editor.snapshot.document?.activeLayer)
        await editor.run("layer.smartObjects.editContents", ["layer": .number(Double(smart))])
        XCTAssertNil(editor.error)
        await select(editor, 10, 10, 12, 8)
        let steps = editor.askHistory.count
        let (pictures, requests) = scripted()
        let host = try host(editor, pictures: pictures)
        host.setChip(withSelection: true)
        host.beginMessage()
        let result = await picture(host, "A star", mode: "selection")
        XCTAssertTrue(result.success, result.text)
        await end(host)
        XCTAssertEqual(requests.all.first?.size, ImagesAsk.fillPlan(canvas: (40, 30), selection: [10, 10, 22, 18]).size)
        XCTAssertNotNil(editor.askLayer(named: "Senko fill"))
        XCTAssertNotNil(editor.snapshot.document?.contentsParent, "the contents the user opened stay open")
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(host.state.undo, .available)
    }

    func testPictureRefusalsAndFailuresAddNothing() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.map(\.id), revision = editor.snapshot.version.revision
        // Chip on, nothing selected; then a selection with the chip removed: mode selection is refused, nothing asked for.
        let (pictures, requests) = scripted()
        var host = try host(editor, pictures: pictures)
        host.setChip(withSelection: true)
        host.beginMessage()
        var result = await picture(host, "A hat", mode: "selection")
        XCTAssertTrue(result.text.contains("no_selection"), result.text)
        await end(host)
        await select(editor, 10, 10, 20, 20)
        let selected = editor.snapshot.version.revision
        host.setChip(withSelection: false)
        host.beginMessage()
        result = await picture(host, "A hat", mode: "selection")
        XCTAssertTrue(result.text.contains("no_selection"), result.text)
        await end(host)
        XCTAssertTrue(requests.all.isEmpty, "no picture was asked for")
        // The service fails; no Senko account; a declined consent: nothing added, no lock.
        let (failing, _) = scripted { $0.failure = "quota exceeded" }
        host = try self.host(editor, pictures: failing)
        host.beginMessage()
        result = await picture(host, "A cat", mode: "new")
        XCTAssertTrue(result.text.contains("image_failed") && result.text.contains("quota exceeded"), result.text)
        await end(host)
        host = try self.host(editor, pictures: ManagedImagesPictureGenerator(entry: { nil }))
        host.beginMessage()
        result = await picture(host, "A cat", mode: "new")
        XCTAssertTrue(result.text.contains("image_unavailable"), result.text)
        await end(host)
        let (declining, _) = scripted { $0.consentDeclined = true }
        host = try self.host(editor, pictures: declining)
        host.beginMessage()
        result = await picture(host, "A cat", mode: "new")
        XCTAssertTrue(result.text.contains("consent_declined"), result.text)
        XCTAssertEqual(host.holds, 0, "no lock for a picture that never came")
        await end(host)
        XCTAssertEqual(editor.askLayers.map(\.id), layers)
        XCTAssertEqual(editor.snapshot.version.revision, selected, "nothing but the user's selection changed")
        XCTAssertNotEqual(revision, selected)
        // A failure after the place (the mask step refused): the place is taken back, no half layer remains.
        let history = editor.askHistory
        host = try self.host(editor)
        host.setChip(withSelection: true)
        host.testAfterPlace = { throw PhotoCraftSession.BridgeError(code: 5, message: "mask refused") }
        host.beginMessage()
        result = await picture(host, "A cat", mode: "selection")
        XCTAssertTrue(result.text.contains("image_failed") && result.text.contains("mask refused"), result.text)
        await end(host)
        XCTAssertNil(editor.askLayer(named: "Senko fill"))
        XCTAssertEqual(editor.askLayers.map(\.id), layers)
        XCTAssertEqual(editor.askHistory, history, "no step is left behind")
        XCTAssertFalse(editor.snapshot.canRedo)
        XCTAssertEqual(host.state.undo, .none)
        XCTAssertFalse(editor.busy)
    }

    // MARK: senko-images on the open image

    /// Review Focus 3: the chat's senko-images writes to the open image during a message go through the host: they take
    /// the lock, land inside the message's mark and squash into its one step; a later user change still turns Undo off.
    func testASenkoImagesEditDuringAMessageLandsInTheSameStep() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let host = try host(editor)
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat), "no message, no routing")
        host.beginMessage()
        XCTAssertTrue(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat) === host)
        _ = await addLayer(host)
        let shell = try XCTUnwrap(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat))
        let current = try await editor.coordinator.current(editor.id)
        let version = try await editor.coordinator.agentVersion(editor.id)
        _ = try await shell.agentEdit(revision: current.version.revision, commands: [.init(id: "layer.new.layer")], version: version)
        XCTAssertEqual(host.holds, 1)
        XCTAssertEqual(host.marks, 1)
        let after = await addLayer(host)
        XCTAssertTrue(after.success, "the shell's write is Senko's own: \(after.text)")
        await end(host)
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat), "the message ended")
        XCTAssertEqual(editor.askLayers.count, layers + 3)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "the shell's write is in the message's one step")
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(host.state.undo, .available)
        await editor.run("layer.new.layer")
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(ImagesEditorHost.changedSinceMessage))
    }

    /// A senko-images write as the message's first change takes the lock and the mark; a place lands the same way.
    func testASenkoImagesWriteFirstTakesTheLock() async throws {
        let editor = try await imagesAskEditor(self)
        let steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        let shell = try XCTUnwrap(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat))
        var current = try await editor.coordinator.current(editor.id)
        var version = try await editor.coordinator.agentVersion(editor.id)
        _ = try await shell.agentEdit(revision: current.version.revision, commands: [.init(id: "layer.new.layer")], version: version)
        XCTAssertTrue(editor.askHolding)
        XCTAssertTrue(host.state.senkoEditing)
        await editor.run("layer.new.layer")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try ScriptedSlidesImageGenerator.png(width: 20, height: 20).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        current = try await editor.coordinator.current(editor.id)
        version = try await editor.coordinator.agentVersion(editor.id)
        _ = try await shell.agentPlace(revision: current.version.revision, from: file, version: version)
        await end(host)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "the user's command waited; both writes are one step")
        XCTAssertEqual(host.state.undo, .available)
        // A stale shell write before any change lets the image go again.
        host.beginMessage()
        do {
            _ = try await shell.agentEdit(revision: 1, commands: [.init(id: "layer.new.layer")], version: version)
            XCTFail("a stale write is refused")
        } catch {}
        XCTAssertFalse(editor.askHolding)
        await end(host)
        XCTAssertEqual(host.state.undo, .available, "the previous message's Undo stays")
        await assertNoMark(editor)
    }

    /// Fix round 1 I1, `_selectionRule`: chip off with a selection, a senko-images write as the message's first change runs
    /// with the selection parked (the write read the image just before; it isn't refused for the host's own park), and the
    /// selection is back after `endMessage`, inside the one step.
    func testChipOffParksTheSelectionBeforeASenkoImagesWrite() async throws {
        let editor = try await imagesAskEditor(self)
        await select(editor, 8, 8, 16, 16)
        let box = editor.snapshot.document?.selectionBounds, channels = editor.askAlphaChannels, steps = editor.askHistory.count
        let host = try host(editor)
        host.beginMessage()
        let shell = try XCTUnwrap(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat))
        let current = try await editor.coordinator.current(editor.id)
        let version = try await editor.coordinator.agentVersion(editor.id)
        let fill: [ImagesCommandRequest] = [.init(id: "layer.new.layer"), .init(id: "edit.fill", params: ["color": .string("#1F4E79")])]
        let written = try await shell.agentEdit(revision: current.version.revision, commands: fill, version: version)
        XCTAssertFalse(written.document?.hasSelection ?? true, "the selection is parked during the write")
        XCTAssertEqual(editor.askAlphaChannels, channels + 1, "in a temporary channel")
        let layer = try XCTUnwrap(editor.snapshot.document?.layerBounds?.first { $0.id == editor.snapshot.document?.activeLayer })
        XCTAssertEqual(layer.bounds, [0, 0, 64, 64], "the shell's fill ran with nothing selected")
        await end(host)
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box, "the user's selection is back")
        XCTAssertEqual(editor.askAlphaChannels, channels)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(host.state.undo, .available)
        await host.undo()
        XCTAssertEqual(editor.snapshot.document?.selectionBounds, box)
        XCTAssertEqual(editor.askHistory.count, steps)
    }

    /// Fix round 1: a second host on the same image never takes the routing from a first host whose message is running;
    /// it gets it for its own message once the first one ended, and a host that goes away leaves the registry.
    func testRoutingStaysWithTheRunningMessagesHost() async throws {
        let editor = try await imagesAskEditor(self)
        let first = try host(editor)
        first.beginMessage()
        var second: ImagesEditorHost? = try XCTUnwrap(ImagesEditorHost(editor: editor, pictures: ScriptedImagesPictureGenerator()))
        second?.chatSessionID = { Self.chat }
        XCTAssertTrue(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat) === first, "the newer host doesn't steal the routing")
        await end(first)
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat))
        second?.beginMessage()
        XCTAssertTrue(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat) === second)
        second?.endMessage(.completed)
        await second?.settled()
        XCTAssertEqual(ImagesEditorHost.attachedHosts(for: editor.id).count, 2)
        second = nil
        try await slidesAskWait { ImagesEditorHost.attachedHosts(for: editor.id).count == 1 }
        XCTAssertTrue(ImagesEditorHost.attachedHosts(for: editor.id).first === first, "the host that went away left the registry")
    }

    // MARK: Final review fixes

    /// senko-images `edit` on the image as the shell sends it, through the bridge's routing. `session`: the chat that ran it.
    /// A write that isn't routed reaches the editor as the coordinator's update stream brings it in the app.
    @discardableResult
    private func shellEdit(_ editor: ImagesEditorModel, session: String?) async throws -> ImagesSnapshot {
        let current = try await editor.coordinator.current(editor.id)
        let version = try await editor.coordinator.agentVersion(editor.id)
        let written = try await ImagesOffloadBridge.agentEdit(editor.id, session: session, revision: current.version.revision,
                                                              commands: [.init(id: "layer.new.layer")], version: version,
                                                              worker: editor.coordinator)
        editor.receive(written)
        return written
    }

    /// senko-images `place` on the image as the shell sends it, through the bridge's routing.
    @discardableResult
    private func shellPlace(_ editor: ImagesEditorModel, session: String?) async throws -> ImagesSnapshot {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try ScriptedSlidesImageGenerator.png(width: 20, height: 20).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let current = try await editor.coordinator.current(editor.id)
        let version = try await editor.coordinator.agentVersion(editor.id)
        let written = try await ImagesOffloadBridge.agentPlace(editor.id, session: session, revision: current.version.revision, from: file,
                                                               version: version, worker: editor.coordinator)
        editor.receive(written)
        return written
    }

    /// Final review I1 (as VideosEditorHostTests.testAnotherSessionsRunWhileHeldIsRefusedBusy): another chat's write (or one
    /// with no session) while the host holds the image is refused busy, as the editor's lock refuses the user; with nothing
    /// held it is written as before and stays its own step.
    func testAnotherSessionsWriteWhileHeldIsRefusedBusy() async throws {
        let editor = try await imagesAskEditor(self)
        let steps = editor.askHistory.count, layers = editor.askLayers.count
        let host = try host(editor)
        host.beginMessage()
        XCTAssertFalse(ImagesEditorHost.isHeld(editor.id), "not held before Senko's first change")
        _ = await addLayer(host)
        XCTAssertTrue(ImagesEditorHost.isHeld(editor.id))
        for session in ["another-chat", nil] as [String?] {
            do {
                try await shellEdit(editor, session: session)
                XCTFail("an edit is refused while Senko holds the image")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("busy"), error.localizedDescription)
            }
            do {
                try await shellPlace(editor, session: session)
                XCTFail("a place is refused while Senko holds the image")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("busy"), error.localizedDescription)
            }
        }
        // Reads stay allowed.
        _ = try await editor.coordinator.inspectJSON(editor.id, contents: nil)
        let second = await addLayer(host)
        XCTAssertTrue(second.success, "Senko's own steps still fold: \(second.text)")
        await end(host)
        XCTAssertFalse(ImagesEditorHost.isHeld(editor.id))
        XCTAssertEqual(editor.askLayers.count, layers + 2, "nothing of the refused writes landed")
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        XCTAssertEqual(host.state.undo, .available)
        // Not held: another chat's write goes through as before, its own step, and Undo turns off.
        try await shellEdit(editor, session: "another-chat")
        XCTAssertEqual(editor.askHistory.count, steps + 2)
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(ImagesEditorHost.changedSinceMessage))
    }

    /// Final review I2 (as the Videos host and Android): a host abandoned at the background bound whose stopped message
    /// hasn't ended takes no writes for its chat; a fresh host's message does.
    func testADetachedHostTakesNoWrites() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        host.beginMessage()
        _ = await addLayer(host)
        await host.abandonHold()
        XCTAssertTrue(host.detached)
        XCTAssertNil(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat), "a detached host takes no writes")
        XCTAssertFalse(ImagesEditorHost.isHeld(editor.id))
        let steps = editor.askHistory.count
        try await shellEdit(editor, session: Self.chat)
        XCTAssertEqual(editor.askHistory.count, steps + 1, "the write went to the image as before, not refused as closed")
        await end(host, .stopped)
        let fresh = try self.host(editor)
        fresh.beginMessage()
        XCTAssertTrue(ImagesEditorHost.messageHost(for: editor.id, session: Self.chat) === fresh)
        await end(fresh)
    }

    /// Final review M1: a write routed through the host is Senko's own change in the message: the panel's row reports it,
    /// so the editor's old "Updated by Senko" banner stays down. A write that isn't routed still raises it.
    func testARoutedWriteRaisesNoUpdatedBySenkoBanner() async throws {
        let editor = try await imagesAskEditor(self)
        let host = try host(editor)
        host.beginMessage()
        try await shellEdit(editor, session: Self.chat)
        try await shellPlace(editor, session: Self.chat)
        XCTAssertFalse(editor.agentNotice, "the routed write is the panel's, not the banner's")
        await end(host)
        XCTAssertFalse(editor.agentNotice)
        XCTAssertEqual(editor.askHistory.last, "Senko Edit")
        try await shellEdit(editor, session: "another-chat")
        XCTAssertTrue(editor.agentNotice, "another chat's write still raises the banner")
    }

    // MARK: A real chat run

    func testAChatRunEditsTheImageAsOneStep() async throws {
        let editor = try await imagesAskEditor(self)
        let layers = editor.askLayers.count, steps = editor.askHistory.count
        let host = try host(editor)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        h.seedUserTurn("Add two layers")
        h.vm.attach(host)
        h.provider.script(.reply(AgentScript.tool("t1", ImagesAsk.toolName, ["action": "edit", "commands": Self.newLayer]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t2", ImagesAsk.toolName, ["action": "edit", "commands": Self.newLayer]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.text("Added two layers.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        let request = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(request.toolNames.contains(ImagesAsk.toolName) && request.toolNames.contains(ImagesAsk.pictureToolName))
        XCTAssertTrue(request.systemPrompt?.contains("You are inside the user's photo 'Ask'") == true)
        XCTAssertEqual(editor.askLayers.count, layers + 2)
        XCTAssertEqual(editor.askHistory.count, steps + 1)
        XCTAssertEqual(host.marks, 1)
        XCTAssertFalse(editor.busy)
        XCTAssertEqual(host.state.undo, .available)
        h.vm.detach()
    }
}
