import XCTest
@testable import Senko

/// SlidesEditorHost on a real deck (phase 3 Task 2): the tools, prompt section and note; the lazy mark and lock; one Undo
/// step per message on every way out; the guarded panel Undo; stale edits; senko_image; two decks; a real chat run.
/// Scenarios ported from SlidesAskModelTests, SlidesAskHistoryTests and SlidesAskImageTests.
/// Android twin: SlidesEditorHostTest.kt.
@MainActor
final class SlidesEditorHostTests: XCTestCase {
    private var hosting: SlidesHosting!

    override func setUp() async throws {
        try requireEnglishStrings()
        hosting = SlidesHosting()
    }

    override func tearDown() async throws { await hosting.tearDown() }

    // MARK: Helpers

    private func host(_ model: DeckModel, images: SlidesImageGenerator = ScriptedSlidesImageGenerator()) throws -> SlidesEditorHost {
        try XCTUnwrap(SlidesEditorHost(deck: model, images: images))
    }

    private func call(_ host: SlidesEditorHost, _ name: String, _ args: [String: Any]) async -> EditorHostToolResult {
        await host.handle(name: name, argumentsJSON: AgentTranscript.json(args))
    }

    /// An edit batch adding a text box holding `text`.
    private func add(_ host: SlidesEditorHost, _ text: String, y: Int = 40) async -> EditorHostToolResult {
        let commands = "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"\(text)\",\"rect\":[40,\(y),300,50]}}]"
        return await call(host, SlidesAsk.toolName, ["action": "edit", "commands": commands])
    }

    private func outline(_ host: SlidesEditorHost) async -> EditorHostToolResult {
        await call(host, SlidesAsk.toolName, ["action": "outline"])
    }

    private func end(_ host: SlidesEditorHost, _ outcome: EditorMessageOutcome = .completed) async {
        host.endMessage(outcome)
        await host.settled()
    }

    /// Another writer (the chat's senko-slides shell command) adds a text box through DeckWorker.
    private func outside(_ id: UUID, _ text: String) async throws {
        let rect = DeckValue.array([400.0, 300.0, 200.0, 50.0].map { DeckValue.number($0) })
        let op = DeckValue.object(["id": .string("insert.textBox"), "params": .object(["text": .string(text), "rect": rect])])
        _ = try await DeckWorker.shared.edit([op], projectID: id)
    }

    private func pictures(_ model: DeckModel, slide: Int) async throws -> [DeckValue] {
        let read = try await model.worker.query("slide.inspect", ["index": .number(Double(slide))], projectID: model.snapshot?.projectID)
        return read["shapes"].array.filter { $0["kind"].text == "picture" }
    }

    // MARK: Surface

    func testToolsAreTheSlidesAskTools() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        XCTAssertEqual(host.tools.map(\.name), [SlidesAsk.tool.name, SlidesAsk.imageTool.name])
        XCTAssertEqual(host.tools.map(\.description), [SlidesAsk.tool.description, SlidesAsk.imageTool.description])
        XCTAssertEqual(host.tools.map { $0.parameters.keys.sorted() },
                       [SlidesAsk.tool.parameters.keys.sorted(), SlidesAsk.imageTool.parameters.keys.sorted()])
    }

    func testDocumentRefAndPromptSection() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        let id = try XCTUnwrap(model.snapshot?.projectID)
        XCTAssertEqual(host.documentRef.kind, "slides")
        XCTAssertEqual(host.documentRef.id, id.uuidString)
        XCTAssertEqual(host.documentRef.name, "Ribbon")
        let prompt = host.promptSection
        XCTAssertTrue(prompt.hasPrefix("You are inside the user's presentation 'Ribbon'. Change it only with senko_slides and senko_image; "
                                       + "never recreate it as a file or describe edits instead of making them, unless the user asks for a file. "
                                       + "Read before you edit."), prompt)
        XCTAssertTrue(prompt.contains("- outline: ") && prompt.contains("- edit: ") && prompt.contains("senko_image"), prompt)
        XCTAssertTrue(prompt.contains("stale_revision") && prompt.contains("read it again"), prompt)
        XCTAssertTrue(prompt.contains("Don't save the document's contents to memory unless the user asks."), prompt)
        XCTAssertFalse(prompt.contains("Each request stands alone"), "the chat keeps the conversation now")
        XCTAssertFalse(prompt.contains("{name}"))
    }

    func testContextNoteHasTheSlideAndTheChip() async throws {
        let model = try await hosting.model(textBox: true)
        let host = try host(model)
        var note = await host.contextNote()
        XCTAssertTrue(note.contains("Presentation: Ribbon"), note)
        XCTAssertTrue(note.contains("Slide 1 of 1"), note)
        XCTAssertFalse(note.contains("Selected"), note)
        XCTAssertEqual(host.state.contextLine, "Slide 1 of 1")
        host.setChip(withSelection: true)
        let chip = try XCTUnwrap(host.state.chip)
        XCTAssertTrue(chip.label.hasSuffix("Slide 1"), chip.label)
        note = await host.contextNote()
        XCTAssertTrue(note.contains("Selected: \(chip.label)") && note.contains(", id ") && note.contains(": \"Text\""), note)
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
        note = await host.contextNote()
        XCTAssertFalse(note.contains("Selected"), "removing the chip drops it: \(note)")
        host.setChip(withSelection: true)
        host.setChip(withSelection: false)
        XCTAssertNil(host.state.chip, "the top bar and the ribbon open with no chip")
    }

    // MARK: Mark, lock and one Undo step

    func testAnEditTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        let read = await outline(host)
        XCTAssertTrue(read.success, read.text)
        XCTAssertEqual(host.marks, 0, "reads never mark")
        XCTAssertEqual(host.holds, 0, "reads never lock")
        XCTAssertFalse(model.busy)
        XCTAssertFalse(host.state.senkoEditing)
        let one = await add(host, "One")
        XCTAssertTrue(one.success, one.text)
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(host.holds, 1)
        XCTAssertTrue(model.askHolding)
        XCTAssertTrue(host.state.senkoEditing)
        let two = await add(host, "Two", y: 120)
        XCTAssertTrue(two.success, two.text)
        XCTAssertEqual(host.marks, 1, "the mark is taken once per message")
        XCTAssertEqual(host.holds, 1, "the lock is taken once per message")
        await end(host)
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, .available)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        await model.command("edit.undo")
        XCTAssertTrue(Set(slidesAskTexts(model)).isDisjoint(with: ["One", "Two"]), "one Undo takes both back")
    }

    func testTheNextMessageEditsWithoutAReadAndIsItsOwnStep() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "One")
        await end(host)
        host.beginMessage()
        let two = await add(host, "Two", y: 120)
        XCTAssertTrue(two.success, "the squash didn't make Senko's own view stale: \(two.text)")
        await end(host)
        XCTAssertEqual(host.marks, 2)
        await host.undo()
        XCTAssertFalse(slidesAskTexts(model).contains("Two"))
        XCTAssertTrue(slidesAskTexts(model).contains("One"), "each message is its own step")
    }

    func testThePanelsUndoTakesTheMessageBack() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "One")
        _ = await add(host, "Two", y: 120)
        await end(host, .failed)
        XCTAssertEqual(host.state.undo, .available, "an error still squashes")
        host.state.onUndo()
        try await slidesAskWait { host.state.undo == .none }
        XCTAssertTrue(Set(slidesAskTexts(model)).isDisjoint(with: ["One", "Two"]))
    }

    func testUndoAfterAUserChangeIsUnavailable() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "Senko")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        await model.insertTextBox("Mine")
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(SlidesEditorHost.changedSinceMessage))
        XCTAssertEqual(SlidesEditorHost.changedSinceMessage, "The deck changed since, so Undo is off.")
        host.state.onUndo()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(slidesAskTexts(model).contains("Senko") && slidesAskTexts(model).contains("Mine"), "Undo did nothing")
    }

    /// Review Focus 1: before Senko's first change the user edits freely; from it until the message ends, user edits wait.
    func testAUserEditWhileLockedIsRefused() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        _ = await outline(host)
        await model.insertTextBox("Before")
        XCTAssertTrue(slidesAskTexts(model).contains("Before"), "reading doesn't lock")
        _ = await outline(host)
        let senko = await add(host, "Senko")
        XCTAssertTrue(senko.success, senko.text)
        XCTAssertFalse(model.enabled("edit.undo"), "the user's Undo waits")
        await model.insertTextBox("Mine")
        XCTAssertFalse(slidesAskTexts(model).contains("Mine"), "a user command doesn't start while Senko edits")
        await end(host, .stopped)
        await model.insertTextBox("After")
        XCTAssertTrue(slidesAskTexts(model).contains("After"))
        let undo = try await model.worker.query("document.inspect", projectID: model.snapshot?.projectID)["undo"]
        XCTAssertNotEqual(undo, .string("Senko edit"), "the user's step is its own")
        await model.command("edit.undo")
        await model.command("edit.undo")
        XCTAssertFalse(slidesAskTexts(model).contains("Senko"))
        XCTAssertTrue(slidesAskTexts(model).contains("Before"), "Undo never removes the user's edit before Senko's")
    }

    /// Review Focus 2: the editor closes mid-message; the message still squashes into one step and lets the deck go.
    func testStoppedWithTheDeckClosingStillSquashesAndReleases() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let project = try XCTUnwrap(model.projects.first { $0.id == id })
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "One")
        _ = await add(host, "Two", y: 120)
        let closing = Task { await model.back() }
        for _ in 0..<1000 where !model.closing { await Task.yield() }
        XCTAssertTrue(model.closing)
        host.endMessage(.stopped)
        await closing.value
        await host.settled()
        XCTAssertNil(model.snapshot, "the deck closed")
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(host.state.senkoEditing)
        await model.open(project)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"), "squashed before the deck closed")
        try await slidesAskWait(5) { host.state.undo == .available }
        await model.command("edit.undo")
        XCTAssertTrue(Set(slidesAskTexts(model)).isDisjoint(with: ["One", "Two"]))
    }

    func testEveryOutcomeSquashes() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        for (index, outcome) in [EditorMessageOutcome.completed, .stopped, .failed, .limit].enumerated() {
            host.beginMessage()
            _ = await add(host, "A\(index)", y: 40 + index * 60)
            _ = await add(host, "B\(index)", y: 70 + index * 60)
            await end(host, outcome)
            XCTAssertFalse(model.busy, "\(outcome)")
            let label = try await slidesAskUndoLabel(model)
            XCTAssertEqual(label, .string("Senko edit"), "\(outcome)")
        }
        await model.command("edit.undo")
        XCTAssertFalse(slidesAskTexts(model).contains("A3") || slidesAskTexts(model).contains("B3"))
        XCTAssertTrue(slidesAskTexts(model).contains("B2"))
    }

    /// Fix round 1 I1: the chat runs a turn's tool calls in parallel. Two edits started together run one after the other
    /// in the host: one mark, no false stale refusal, one Undo step.
    func testConcurrentEditsInOneTurnAreOneStep() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        _ = await outline(host)
        // Both calls start before either runs, as ToolCallExecutor's task group starts them.
        let calls = ["One": 40, "Two": 120].map { text, y in
            let args = AgentTranscript.json(["action": "edit",
                                             "commands": "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"\(text)\",\"rect\":[40,\(y),300,50]}}]"])
            return Task { await host.handle(name: SlidesAsk.toolName, argumentsJSON: args) }
        }
        var results: [EditorHostToolResult] = []
        for call in calls { results.append(await call.value) }
        XCTAssertTrue(results.allSatisfy(\.success), results.map(\.text).joined(separator: "\n"))
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(host.holds, 1)
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        await host.undo()
        XCTAssertTrue(Set(slidesAskTexts(model)).isDisjoint(with: ["One", "Two"]), "one Undo takes both back")
    }

    /// Fix round 1 M1: the next message starts before the last one's squash ran; that squash still takes its own step.
    func testTheNextMessageStartingEarlyDoesntLoseTheSquash() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "One")
        _ = await add(host, "Two", y: 120)
        host.endMessage(.completed)
        host.beginMessage()
        await host.settled()
        XCTAssertFalse(model.busy)
        XCTAssertEqual(host.state.undo, .available)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
    }

    /// Fix round 1 M6: the host's model now shows another deck; the host's edits are refused, and the other deck is untouched.
    func testAHostWhoseModelShowsAnotherDeckRefusesEdits() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        await model.create("Other")
        XCTAssertNotEqual(model.snapshot?.projectID, host.projectID)
        host.beginMessage()
        let result = await add(host, "Senko")
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.text.contains("\"closed\"") && result.text.contains("isn't open"), result.text)
        XCTAssertEqual(host.holds, 0)
        await end(host)
        XCTAssertFalse(slidesAskTexts(model).contains("Senko"))
        XCTAssertFalse(model.busy)
    }

    /// Fix round 1 M7: no deck, no host.
    func testNoDeckNoHost() {
        XCTAssertNil(SlidesEditorHost(deck: DeckModel()))
    }

    // MARK: Stale revisions

    /// Fix round 1 M3: a stale edit with nothing of Senko's landed lets the deck go again; the user isn't locked out.
    func testAStaleFirstEditLetsTheDeckGo() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let host = try host(model)
        host.beginMessage()
        _ = await outline(host)
        try await outside(id, "Chat")
        let stale = await add(host, "Senko")
        XCTAssertTrue(stale.text.contains("stale_revision"), stale.text)
        XCTAssertFalse(model.askHolding)
        XCTAssertFalse(model.busy)
        XCTAssertFalse(host.state.senkoEditing)
        await model.insertTextBox("Mine")
        XCTAssertTrue(slidesAskTexts(model).contains("Mine"), "the user edits again")
        await end(host)
    }

    /// Review Focus 5: a user change between Senko's read and edit is refused stale with re-read guidance; a blind retry
    /// is refused again; after a read the edit lands, and the other writer's step stays its own.
    func testAStaleEditIsRefusedWithReReadGuidance() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let host = try host(model)
        host.beginMessage()
        _ = await outline(host)
        try await outside(id, "Chat")
        let stale = await add(host, "Senko")
        XCTAssertFalse(stale.success)
        XCTAssertTrue(stale.text.contains("stale_revision") && stale.text.contains("Read it again"), stale.text)
        let blind = await add(host, "Senko")
        XCTAssertFalse(blind.success, "never retried blindly")
        XCTAssertTrue(blind.text.contains("stale_revision"), blind.text)
        _ = await outline(host)
        let retry = await add(host, "Senko")
        XCTAssertTrue(retry.success, retry.text)
        await end(host)
        XCTAssertTrue(slidesAskTexts(model).contains("Chat") && slidesAskTexts(model).contains("Senko"))
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        await model.command("edit.undo")
        XCTAssertFalse(slidesAskTexts(model).contains("Senko"))
        XCTAssertTrue(slidesAskTexts(model).contains("Chat"), "the other writer's step was never merged")
    }

    /// The lazy mark: another writer's step before Senko's first change is never merged into "Senko edit".
    func testTheMarkWaitsForTheFirstChange() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let host = try host(model)
        host.beginMessage()
        try await outside(id, "Chat")
        _ = await outline(host)
        _ = await add(host, "Senko")
        await end(host)
        XCTAssertEqual(host.state.undo, .available)
        await host.undo()
        XCTAssertFalse(slidesAskTexts(model).contains("Senko"))
        XCTAssertTrue(slidesAskTexts(model).contains("Chat"), "the earlier step stays its own")
    }

    /// Another writer after Senko's last change, before the squash: nothing merged, and the panel's Undo is off.
    func testAnOutsideEditBeforeTheSquashKeepsStepsApart() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "Senko")
        try await outside(id, "Chat")
        await end(host)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertNotEqual(label, .string("Senko edit"), "the squash was refused")
        XCTAssertEqual(host.state.undo, .unavailable(SlidesEditorHost.changedSinceMessage))
    }

    /// Final review I1: a message that only moved between slides adds no undo step, so the panel offers no Undo (the
    /// deck's Undo would take back the user's step before it); the same when that squash fails. Android twin:
    /// aSlideGoOnlyMessageOffersNoUndo.
    func testASlideGoOnlyMessageOffersNoUndo() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        await model.command("slide.new", ["at": .number(1)])
        await model.command("slide.go", ["index": .number(0)])
        await model.insertTextBox("Mine")
        let before = try await slidesAskUndoLabel(model)
        let host = try host(model)
        host.beginMessage()
        let go = await call(host, SlidesAsk.toolName, ["action": "edit", "commands": "[{\"id\":\"slide.go\",\"params\":{\"index\":1}}]"])
        XCTAssertTrue(go.success, go.text)
        XCTAssertEqual(model.currentSlide, 1)
        await end(host)
        XCTAssertEqual(host.state.undo, .none)
        XCTAssertFalse(host.canUndo)
        host.state.onUndo()
        try await Task.sleep(for: .milliseconds(200))
        await model.command("slide.go", ["index": .number(0)])
        XCTAssertTrue(slidesAskTexts(model).contains("Mine"), "the user's step is intact")
        let after = try await slidesAskUndoLabel(model)
        XCTAssertEqual(after, before)

        // The same with the squash failing (another writer's step lands before it): still no Undo.
        host.beginMessage()
        _ = await outline(host)
        _ = await call(host, SlidesAsk.toolName, ["action": "edit", "commands": "[{\"id\":\"slide.go\",\"params\":{\"index\":1}}]"])
        try await outside(id, "Chat")
        await end(host)
        XCTAssertEqual(host.state.undo, .none)
        XCTAssertFalse(host.canUndo)
    }

    /// Final review I1: a failed squash with more than one step of Senko's on the deck never offers Undo for the whole
    /// message (the deck's Undo would take back only its last step).
    func testAFailedMultiStepSquashOffersNoUndo() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let host = try host(model)
        host.beginMessage()
        _ = await add(host, "One")
        _ = await add(host, "Two", y: 120)
        try await outside(id, "Chat")
        await end(host)
        XCTAssertEqual(host.state.undo, .unavailable(SlidesEditorHost.changedSinceMessage))
        XCTAssertFalse(host.canUndo, "the panel's Undo can't claim two steps")
        host.state.onUndo()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(slidesAskTexts(model).contains("Chat"), "Undo did nothing")
    }

    /// Final review I2: `read` takes the slide and the revision in one worker call. A user edit landing right after the
    /// read leaves `seen` at what Senko read, so the next edit is refused stale. Android twin: the read race test.
    func testAnEditAfterAReadThatRacedAUserEditIsRefusedStale() async throws {
        let model = try await hosting.model()
        let id = try XCTUnwrap(model.snapshot?.projectID)
        let host = try host(model)
        host.testAfterRead = { [self] in try? await outside(id, "Chat") }
        host.beginMessage()
        let read = await call(host, SlidesAsk.toolName, ["action": "read", "slide": 1])
        XCTAssertTrue(read.success, read.text)
        XCTAssertFalse(read.text.contains("Chat"), "Senko read the slide before the other writer's step")
        host.testAfterRead = nil
        let edit = await add(host, "Senko")
        XCTAssertFalse(edit.success, "the edit goes out at the revision Senko read")
        XCTAssertTrue(edit.text.contains("stale_revision"), edit.text)
        await end(host)
    }

    // MARK: senko_image

    func testSenkoImageLandsOnTheSlideAndReturnsThePicture() async throws {
        let model = try await hosting.model()
        await model.command("slide.new", ["at": .number(1)])
        await model.command("slide.go", ["index": .number(1)])
        XCTAssertEqual(model.currentSlide, 1)
        let requests = SlidesAskImageRequests()
        let host = try host(model, images: ScriptedSlidesImageGenerator(requests: requests))
        host.beginMessage()
        let result = await call(host, SlidesAsk.imageToolName, ["prompt": "A mountain", "slide": 1])
        XCTAssertTrue(result.success, result.text)
        let png = try XCTUnwrap(result.imagePNG)
        XCTAssertTrue(png.starts(with: [0x89, 0x50, 0x4E, 0x47]), "the picture goes back as PNG")
        XCTAssertEqual(requests.all.map(\.prompt), ["A mountain"])
        XCTAssertEqual(requests.all.map(\.size), ["1536x1024"])
        let answer = try JSONDecoder().decode(DeckValue.self, from: Data(result.text.utf8))
        XCTAssertEqual(answer["slide"].number, 1)
        XCTAssertEqual(answer["box"].array.count, 4)
        let onFirst = try await pictures(model, slide: 0)
        XCTAssertEqual(onFirst.map(\.["id"]), [answer["id"]])
        XCTAssertEqual(host.holds, 1)
        _ = await add(host, "Caption")
        await end(host)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        await model.command("edit.undo")
        let afterUndo = try await pictures(model, slide: 0)
        XCTAssertEqual(afterUndo, [], "the picture and the caption go with one Undo")
    }

    func testAFailedPictureInsertsNothingAndDoesntLock() async throws {
        let model = try await hosting.model()
        let host = try host(model, images: ScriptedSlidesImageGenerator(failure: "[credits_exhausted] No picture credits left."))
        host.beginMessage()
        let result = await call(host, SlidesAsk.imageToolName, ["prompt": "A mountain"])
        XCTAssertFalse(result.success)
        XCTAssertNil(result.imagePNG)
        XCTAssertTrue(result.text.contains("image_failed") && result.text.contains("Nothing was added"), result.text)
        XCTAssertEqual(host.holds, 0)
        XCTAssertEqual(host.marks, 0)
        let unavailable = try await self.host(model, images: ManagedSlidesImageGenerator(entry: { nil }))
            .handle(name: SlidesAsk.imageToolName, argumentsJSON: #"{"prompt":"x"}"#)
        XCTAssertTrue(unavailable.text.contains("image_unavailable"), unavailable.text)
        await end(host)
        let onSlide = try await pictures(model, slide: 0)
        XCTAssertEqual(onSlide, [])
        XCTAssertEqual(host.state.undo, .none)
    }

    /// A Stop while the picture is made: the picture that arrives anyway is never inserted, and was asked for once.
    func testStopWhileAPictureIsGeneratingInsertsNothing() async throws {
        let model = try await hosting.model()
        let gate = SlidesAskGate()
        let images = GatedImages(gate: gate)
        let host = try host(model, images: images)
        host.beginMessage()
        _ = await add(host, "Before")
        let running = Task { await self.call(host, SlidesAsk.imageToolName, ["prompt": "A mountain"]) }
        try await slidesAskWait { images.requests.all.count == 1 }
        running.cancel()
        host.endMessage(.stopped)
        gate.open()
        let result = await running.value
        await host.settled()
        XCTAssertTrue(result.text.contains("stopped"), result.text)
        let onSlide = try await pictures(model, slide: 0)
        XCTAssertEqual(onSlide, [], "the late picture was not inserted")
        XCTAssertEqual(images.requests.all.map(\.prompt), ["A mountain"])
        XCTAssertFalse(model.busy)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        XCTAssertEqual(host.state.undo, .available)
    }

    // MARK: Two decks

    /// Review Focus 4: two open decks, two hosts; each edits only its own deck.
    func testTwoHostsEditOnlyTheirOwnDecks() async throws {
        let first = try await hosting.model()
        let second = try await hosting.model()
        let a = try host(first), b = try host(second)
        XCTAssertNotEqual(a.documentRef, b.documentRef)
        a.beginMessage(); b.beginMessage()
        _ = await add(a, "Alpha")
        _ = await add(b, "Beta")
        await end(a); await end(b)
        XCTAssertTrue(slidesAskTexts(first).contains("Alpha") && !slidesAskTexts(first).contains("Beta"))
        XCTAssertTrue(slidesAskTexts(second).contains("Beta") && !slidesAskTexts(second).contains("Alpha"))
        XCTAssertEqual(a.state.undo, .available)
        XCTAssertEqual(b.state.undo, .available)
    }

    // MARK: A real chat run

    func testAChatRunEditsTheDeckAsOneStep() async throws {
        let model = try await hosting.model()
        let host = try host(model)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        h.seedUserTurn("Add two boxes")
        h.vm.attach(host)
        let one = "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"One\",\"rect\":[40,40,300,50]}}]"
        let two = "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"Two\",\"rect\":[40,120,300,50]}}]"
        h.provider.script(.reply(AgentScript.tool("t1", SlidesAsk.toolName, ["action": "edit", "commands": one]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t2", SlidesAsk.toolName, ["action": "edit", "commands": two]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.text("Added two boxes.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        let request = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(request.toolNames.contains(SlidesAsk.toolName) && request.toolNames.contains(SlidesAsk.imageToolName))
        XCTAssertTrue(request.systemPrompt?.contains("You are inside the user's presentation 'Ribbon'") == true)
        XCTAssertEqual(Set(slidesAskTexts(model)).intersection(["One", "Two"]), ["One", "Two"])
        XCTAssertEqual(host.marks, 1)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(host.state.undo, .available)
        let label = try await slidesAskUndoLabel(model)
        XCTAssertEqual(label, .string("Senko edit"))
        h.vm.detach()
    }
}
