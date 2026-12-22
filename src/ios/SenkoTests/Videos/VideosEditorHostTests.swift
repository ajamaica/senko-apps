import XCTest
@testable import Senko

/// VideosEditorHost on the real engine (phase 4 Task 3): the tool, prompt section and note; the lazy mark and lock; one
/// "Senko Edit" step per message on every way out; the panel's Undo guarded by History's fingerprint; stale and
/// interleaved writers; the transport while Senko edits; the chat's senko-videos on the open project; a real chat run.
/// Scenarios ported from VideosAskModelTests. Android twin: VideosEditorHostTest.kt.
@MainActor
final class VideosEditorHostTests: XCTestCase {
    override func setUp() async throws { try requireEnglishStrings() }

    // MARK: Helpers

    /// The chat session the hosts' panels are attached to (senko-videos routing is by session).
    private static let chat = "videos-host-chat"

    private func host(_ editor: VideosModel, scope: VideosAskScope? = nil) throws -> VideosEditorHost {
        let host = try XCTUnwrap(VideosEditorHost(editor: editor, scope: scope))
        host.chatSessionID = { Self.chat }
        addTeardownBlock { await host.settled() }
        return host
    }

    private func call(_ host: VideosEditorHost, _ args: [String: Any]) async -> EditorHostToolResult {
        await host.handle(name: VideosAsk.toolName, argumentsJSON: AgentTranscript.json(args))
    }

    private func edit(_ host: VideosEditorHost, _ commands: String) async -> EditorHostToolResult {
        await call(host, ["action": "edit", "commands": commands])
    }

    private func effect(_ host: VideosEditorHost, _ clip: Int64, _ effect: String) async -> EditorHostToolResult {
        await edit(host, "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(clip)],\"effect\":\"\(effect)\"}}]")
    }

    private func outline(_ host: VideosEditorHost) async -> EditorHostToolResult { await call(host, ["action": "outline"]) }

    private static let deselect = "[{\"id\":\"timeline.select\",\"params\":{\"clips\":[]}}]"

    private func end(_ host: VideosEditorHost, _ outcome: EditorMessageOutcome = .completed) async {
        host.endMessage(outcome)
        await host.settled()
    }

    /// The editor's snapshot as the engine holds it now.
    private func reload(_ editor: VideosModel) async {
        editor.snapshot = (try? await editor.worker.inspect()) ?? editor.snapshot
    }

    /// No History mark is left: a squash finds nothing to combine.
    private func assertNoMark(_ editor: VideosModel, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await editor.worker.historySquash()
            XCTFail("a mark was left", file: file, line: line)
        } catch {}
        await reload(editor)
    }

    /// senko-videos `run` on the fixture project as the chat's shell sends it (inspect for the version, then run), through
    /// the bridge's routing. `session`: the chat that ran it.
    private func shellRun(_ editor: VideosModel, session: String?, _ id: String, _ params: [String: VideoJSON]) async throws -> VideoJSON {
        let project = try await videosAskFixtureProject(editor)
        let inspected = try JSONDecoder().decode(VideoJSON.self, from: VideoSession.agent(["inspect", project.id.uuidString], library: VideosWorker.directory()))
        let version = inspected["version"].text.isEmpty ? inspected["output"]["version"] : inspected["version"]
        let request = try String(decoding: VideoJSON.object(["version": version, "id": .string(id), "params": .object(params)]).data(), as: UTF8.self)
        let reply = try await VideosOffloadBridge.dispatch(["run", project.id.uuidString, request], session: session)
        return try JSONDecoder().decode(VideoJSON.self, from: reply.data)
    }

    private func shellMatte(_ editor: VideosModel, session: String? = chat) async throws -> VideoJSON {
        try await shellRun(editor, session: session, "file.newColorMatte", ["color": .string("#2040c0"), "seconds": .integer(1)])
    }

    // MARK: Surface

    func testToolIsTheVideosAskTool() async throws {
        let editor = try await videosAskEditor(self)
        let host = try host(editor)
        XCTAssertEqual(host.tools.map(\.name), [VideosAsk.tool.name])
        XCTAssertEqual(host.tools.map(\.description), [VideosAsk.tool.description])
        XCTAssertEqual(host.tools.map { $0.parameters.keys.sorted() }, [VideosAsk.tool.parameters.keys.sorted()])
    }

    func testDocumentRefAndPromptSection() async throws {
        let editor = try await videosAskEditor(self)
        let project = try await videosAskFixtureProject(editor)
        let host = try host(editor)
        XCTAssertEqual(editor.projectID, project.id)
        XCTAssertEqual(host.projectID, project.id)
        XCTAssertEqual(host.documentRef.kind, "videos")
        XCTAssertEqual(host.documentRef.id, project.id.uuidString)
        XCTAssertEqual(host.documentRef.name, "Transport fixture")
        let prompt = host.promptSection
        XCTAssertTrue(prompt.hasPrefix("You are inside the user's video project 'Transport fixture'. Change it only with senko_videos; "
                                       + "never recreate it as a file or describe edits instead of making them, unless the user asks for a file. "
                                       + "Read before you edit."), prompt)
        XCTAssertTrue(prompt.contains("- outline: ") && prompt.contains("- commands: ") && prompt.contains("- edit: "), prompt)
        XCTAssertTrue(prompt.contains("Scope line") && prompt.contains("don't delete clips, titles or tracks beyond it"), prompt)
        XCTAssertTrue(prompt.contains("can't make new media"), prompt)
        XCTAssertTrue(prompt.contains("stale_revision") && prompt.contains("read it again"), prompt)
        XCTAssertTrue(prompt.contains("one step the user can undo"), prompt)
        XCTAssertTrue(prompt.contains("Don't save the document's contents to memory unless the user asks."), prompt)
        XCTAssertFalse(prompt.contains("Each request stands alone"), "the chat keeps the conversation now")
        XCTAssertFalse(prompt.contains("in the user's language"), "the chat prompt already says it")
        XCTAssertFalse(prompt.contains("{name}"))
    }

    func testNoProjectNoHost() async throws {
        let editor = VideosModel()
        XCTAssertNil(VideosEditorHost(editor: editor, scope: nil), "the host is for the project open now")
    }

    func testContextNoteHasTheTitleTheScopeAndTheTimecode() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        XCTAssertNil(host.state.chip)
        XCTAssertEqual(host.state.contextLine, "Transport fixture · Whole sequence · 00:00:00:12")
        var note = await host.contextNote()
        XCTAssertTrue(note.hasPrefix("Project: Transport fixture\n"), note)
        XCTAssertTrue(note.contains("Playhead: 00:00:00:12 (frame 12)\n"), note)
        XCTAssertTrue(note.contains("Scope: the whole sequence\n"), note)
        XCTAssertTrue(note.contains("- clip \(matte), V1, "), note)
        XCTAssertFalse(note.contains("Request:"), note)
        host.setScope(.clip(id: matte, name: "Color Matte"))
        XCTAssertEqual(host.state.chip?.label, "Clip · Color Matte")
        XCTAssertEqual(host.state.contextLine, "Transport fixture · 00:00:00:12")
        note = await host.contextNote()
        XCTAssertTrue(note.contains("Scope: the selected clip Color Matte (id \(matte))\n"), note)
        host.setScope(.range(in: 24, out: 72))
        XCTAssertEqual(host.state.chip?.label, "In–Out · 0:01–0:03")
        note = await host.contextNote()
        XCTAssertTrue(note.contains("Scope: the in/out range, frames 24-72\n"), note)
        host.state.onRemoveChip()
        XCTAssertNil(host.state.chip)
        note = await host.contextNote()
        XCTAssertTrue(note.contains("Scope: the whole sequence\n"), note)
        host.setScope(.sequence)
        XCTAssertNil(host.state.chip, "the whole sequence is no chip")
        let scoped = try XCTUnwrap(VideosEditorHost(editor: editor, scope: .clip(id: matte, name: "Color Matte")))
        XCTAssertEqual(scoped.state.chip?.label, "Clip · Color Matte")
    }

    /// The chip follows the selection while the panel is open; one the user removed stays off until they select again, and a
    /// running message keeps the one it was sent with.
    func testTheChipFollowsTheSelection() async throws {
        let editor = try await videosAskEditor(self)
        let clips = editor.askVideo.array.compactMap { $0["items"].array.first?["clip"].int }
        XCTAssertEqual(clips.count, 2)
        let host = try host(editor)
        func select(_ ids: [Int64]) async throws {
            editor.snapshot = try await editor.worker.execute("timeline.select", ["clips": .array(ids.map(VideoJSON.integer))])
            for _ in 0..<5 { await Task.yield() }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNil(host.scope)
        try await select([clips[0]])
        XCTAssertEqual(host.state.chip?.label, "Clip · Color Matte")
        try await select(clips)
        XCTAssertEqual(host.scope?.clipIDs, clips)
        XCTAssertEqual(host.state.chip?.label, "Clip · Color Matte +1")
        let note = await host.contextNote()
        XCTAssertTrue(note.contains("Scope: the 2 selected clips: "), note)
        host.state.onRemoveChip()
        editor.snapshot = try await editor.worker.inspect()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(host.state.chip, "removed: it stays off while the selection is the same")
        try await select([clips[1]])
        XCTAssertEqual(host.scope?.clipIDs, [clips[1]])
        host.beginMessage()
        try await select([])
        XCTAssertEqual(host.scope?.clipIDs, [clips[1]], "a running message keeps its chip")
        await end(host)
        XCTAssertNil(host.state.chip, "nothing is selected any more")
    }

    /// Senko's commands work on the clips the Scope line names, never on something else the user has selected, and leave that
    /// selection as it was.
    func testBatchesStartWithTheScopesClips() async throws {
        let editor = try await videosAskEditor(self)
        let clips = editor.askVideo.array.compactMap { $0["items"].array.first?["clip"].int }
        editor.snapshot = try await editor.worker.execute("timeline.select", ["clips": .array([.integer(clips[1])])])
        let host = try host(editor)
        host.beginMessage()
        let refused = await edit(host, #"[{"id":"edit.clear","params":{}}]"#)
        XCTAssertFalse(refused.success && refused.text.contains("\"changed\":true"), "nothing is selected with the chip off: \(refused.text)")
        await end(host)
        host.setScope(.clip(id: clips[0], name: "Color Matte"))
        host.beginMessage()
        let cleared = await edit(host, #"[{"id":"edit.clear","params":{}}]"#)
        XCTAssertTrue(cleared.success, cleared.text)
        await end(host)
        let left = editor.askVideo.array.flatMap { $0["items"].array.map { $0["clip"].int } }
        XCTAssertEqual(left, [clips[1]], "only the clip the request was about is gone")
        XCTAssertEqual(editor.snapshot["sequence"]["selection"].array.map(\.int), [clips[1]], "the user's selection stays")
    }

    /// Times in frames or seconds land where they say; a bare number and an unknown parameter are refused with the reason.
    func testTimesAndParameterNamesAreChecked() async throws {
        let editor = try await videosAskEditor(self)
        let host = try host(editor)
        host.beginMessage()
        let marker = await edit(host, #"[{"id":"markers.add","params":{"target":"program","time":{"frame":48},"name":"A"}},{"id":"markers.add","params":{"target":"program","time":{"seconds":3},"name":"B"}}]"#)
        XCTAssertTrue(marker.success, marker.text)
        let read = await outline(host)
        XCTAssertTrue(read.text.contains(", frame 48: A\n") && read.text.contains(", frame 72: B\n"), read.text)
        let bare = await edit(host, #"[{"id":"markers.add","params":{"target":"program","time":48}}]"#)
        XCTAssertFalse(bare.success)
        XCTAssertTrue(bare.text.contains("is a time"), bare.text)
        let unknown = await edit(host, #"[{"id":"markers.add","params":{"target":"program","titel":"A"}}]"#)
        XCTAssertFalse(unknown.success)
        XCTAssertTrue(unknown.text.contains("no parameter") && unknown.text.contains("comment"), unknown.text)
        await end(host)
    }

    func testInspectReadsAClipAndAnEffect() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        let clip = await call(host, ["action": "inspect", "clip": matte])
        XCTAssertTrue(clip.success, clip.text)
        XCTAssertTrue(clip.text.contains("\"clip\":\(matte)") && clip.text.contains("\"opacity\""), clip.text)
        let effect = await call(host, ["action": "inspect", "effect": "gaussian_blur"])
        XCTAssertTrue(effect.success && effect.text.contains("\"params\":["), effect.text)
        let missing = await call(host, ["action": "inspect", "clip": 9_999])
        XCTAssertFalse(missing.success)
        XCTAssertTrue(missing.text.contains("There is no such clip. Use inspect with a clip id"), missing.text)
        XCTAssertEqual(host.holds, 0, "reads never lock")
        await end(host)
    }

    // MARK: The lock and one step

    func testReadingAndPlaybackTakeNoLock() async throws {
        let editor = try await videosAskEditor(self)
        let host = try host(editor)
        host.beginMessage()
        let read = await outline(host)
        XCTAssertTrue(read.success, read.text)
        XCTAssertTrue(read.text.hasPrefix("Project: Transport fixture\n"), read.text)
        let commands = await call(host, ["action": "commands", "filter": "effects"])
        XCTAssertTrue(commands.success, commands.text)
        XCTAssertEqual(host.marks, 0, "reads never mark")
        XCTAssertEqual(host.holds, 0, "reads never lock")
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        editor.togglePlay()
        XCTAssertTrue(editor.isPlaying, "playback runs while Senko reads")
        editor.togglePlay()
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        await end(host)
        XCTAssertEqual(host.state.undo, .none, "a message that only read offers no Undo")
        await assertNoMark(editor)
    }

    func testTheFirstEditTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, serial = editor.askSerial, video = editor.askVideo, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        let one = await effect(host, matte, "tint")
        XCTAssertTrue(one.success, one.text)
        XCTAssertTrue(one.text.contains("\"ok\":true"), one.text)
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(host.holds, 1)
        XCTAssertTrue(editor.askHolding)
        XCTAssertTrue(editor.busy)
        XCTAssertTrue(host.state.senkoEditing)
        let two = await effect(host, matte, "gaussian_blur")
        XCTAssertTrue(two.success, two.text)
        XCTAssertEqual(host.marks, 1, "the mark is taken once per message")
        XCTAssertEqual(host.holds, 1, "the lock is taken once per message")
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "both batches are one step")
        XCTAssertEqual(editor.askSerial, serial + 3, "two batches and the squash")
        XCTAssertNotEqual(editor.askVideo, video)
        XCTAssertFalse(editor.snapshot["project"]["dirty"].flag, "saved")
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(host.state.undo, .available)
        XCTAssertFalse(editor.senkoUpdate, "the host's own edits show no chat banner")
        await assertNoMark(editor)
    }

    func testThePanelsUndoTakesTheMessageBack() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, video = editor.askVideo, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        _ = await effect(host, matte, "gaussian_blur")
        await end(host, .failed)
        XCTAssertEqual(host.state.undo, .available, "an error still squashes")
        // A selection after the message moves the revision, not History: Undo stays.
        await editor.run("timeline.select", ["clips": .array([])])?.value
        XCTAssertTrue(host.canUndo, "a selection is no edit")
        XCTAssertEqual(host.state.undo, .available)
        host.state.onUndo()
        try await slidesAskWait { host.state.undo == .none && !editor.busy }
        XCTAssertEqual(editor.askPast, past, "one Undo takes the whole message back")
        XCTAssertEqual(editor.askVideo.array.map { $0["items"].array.map { $0["effects"] } },
                       video.array.map { $0["items"].array.map { $0["effects"] } }, "the effects are as before")
        XCTAssertFalse(host.canUndo)
    }

    func testNoChangeLeavesNoStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, serial = editor.askSerial
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        await end(host)
        XCTAssertEqual(editor.askPast, past)
        XCTAssertEqual(editor.askSerial, serial)
        XCTAssertEqual(host.state.undo, .none)
        // Only editor state moves (a selection): a revision, still no History step and no Undo.
        host.beginMessage()
        let deselect = await edit(host, Self.deselect)
        XCTAssertTrue(deselect.success, deselect.text)
        XCTAssertTrue(deselect.text.contains("\"changed\":false"), deselect.text)
        await end(host)
        XCTAssertEqual(editor.askPast, past)
        XCTAssertEqual(editor.askSerial, serial)
        XCTAssertEqual(host.state.undo, .none)
        XCTAssertFalse(editor.askHolding)
        await assertNoMark(editor)
    }

    func testEveryOutcomeSquashes() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        let effects = ["tint", "gaussian_blur", "tint", "gaussian_blur"]
        for (index, outcome) in [EditorMessageOutcome.completed, .stopped, .failed, .limit].enumerated() {
            host.beginMessage()
            _ = await outline(host)
            _ = await effect(host, matte, effects[index])
            _ = await edit(host, Self.deselect)
            await end(host, outcome)
            XCTAssertFalse(editor.busy, "\(outcome)")
            XCTAssertEqual(editor.askPast, past + Array(repeating: "Senko Edit", count: index + 1), "\(outcome)")
            XCTAssertEqual(host.state.undo, .available, "\(outcome)")
        }
        await assertNoMark(editor)
    }

    /// The chat runs a turn's tool calls in parallel: two edits started together run one after the other in the host,
    /// with one mark, no false stale refusal and one Undo step.
    func testConcurrentEditsInOneTurnAreOneStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        let tint = AgentTranscript.json(["action": "edit", "commands": "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(matte)],\"effect\":\"tint\"}}]"])
        let blur = AgentTranscript.json(["action": "edit", "commands": "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(matte)],\"effect\":\"gaussian_blur\"}}]"])
        let one = Task { await host.handle(name: VideosAsk.toolName, argumentsJSON: tint) }
        let two = Task { await host.handle(name: VideosAsk.toolName, argumentsJSON: blur) }
        let results = [await one.value, await two.value]
        XCTAssertTrue(results.allSatisfy(\.success), "\(results.map(\.text))")
        await end(host)
        XCTAssertEqual(host.marks, 1)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertEqual(host.state.undo, .available)
    }

    /// Review Focus 1: before Senko's first change the user edits freely; from it until the message ends, user edits,
    /// History jumps and editing keys wait; Undo never takes the user's edit.
    func testAUserEditWhileLockedIsRefused() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let razor: [String: VideoJSON] = ["time": .integer(96 * editor.ticksPerFrame), "track": .string("V1")]
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        await editor.run("timeline.razor", razor)?.value
        XCTAssertEqual(editor.askPast.count, past.count + 1, "reading doesn't lock: \(editor.askPast)")
        _ = await outline(host)
        let senko = await effect(host, matte, "tint")
        XCTAssertTrue(senko.success, senko.text)
        XCTAssertTrue(editor.historyLocked)
        XCTAssertTrue(editor.editingBlocked, "editing keys wait")
        let revision = editor.snapshot["revision"]
        XCTAssertNil(editor.run("timeline.razor", ["time": .integer(48 * editor.ticksPerFrame), "track": .string("V1")]),
                     "a user command doesn't start while Senko edits")
        editor.jumpHistory(to: 0)
        editor.run("edit.undo")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(editor.snapshot["revision"], revision, "no edit, jump or undo while Senko edits")
        await end(host, .stopped)
        XCTAssertFalse(editor.historyLocked)
        let user = editor.askPast
        XCTAssertEqual(user.count, past.count + 2, "\(user)")
        XCTAssertEqual(user.last, "Senko Edit")
        await editor.run("timeline.razor", ["time": .integer(48 * editor.ticksPerFrame), "track": .string("V1")])?.value
        XCTAssertEqual(editor.askPast.count, past.count + 3, "the user edits again once the message ended")
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
        XCTAssertEqual(VideosEditorHost.changedSinceMessage, "The video changed since, so Undo is off.")
        host.state.onUndo()
        try await Task.sleep(for: .milliseconds(200))
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        XCTAssertEqual(editor.askPast.count, past.count + 3, "the panel's Undo did nothing")
        XCTAssertEqual(Array(editor.askPast.prefix(past.count + 1)), Array(user.prefix(past.count + 1)), "the user's first cut stays")
    }

    /// Another holder (the old card, another host) has the editor: Senko's edit is refused busy at once.
    func testAnEditWhileAnotherHolderHasTheEditorIsRefusedBusy() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        let other = NSObject()
        XCTAssertTrue(editor.holdForAsk(other))
        host.beginMessage()
        let refused = await effect(host, matte, "tint")
        XCTAssertFalse(refused.success)
        XCTAssertTrue(refused.text.contains("\"code\":\"busy\""), refused.text)
        XCTAssertEqual(host.holds, 0)
        editor.releaseAsk(host)
        XCTAssertTrue(editor.askHolding, "another owner can't release the hold")
        editor.releaseAsk(other)
        XCTAssertFalse(editor.askHolding)
        await end(host)
    }

    /// The first change commits what Undo would drop first (a title being typed, the open form, playback), and a playhead
    /// committed by that pause doesn't make Senko's own read stale.
    func testTheFirstChangePausesPlaybackWithoutGoingStale() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        editor.togglePlay()
        XCTAssertTrue(editor.isPlaying)
        try await Task.sleep(for: .milliseconds(300))
        let tinted = await effect(host, matte, "tint")
        XCTAssertTrue(tinted.success, tinted.text)
        XCTAssertFalse(editor.isPlaying, "the first change paused playback")
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
    }

    // MARK: Another writer, stale

    /// Another writer (not through the host) after Senko's step: Senko's next edit is refused and told to stop, nothing
    /// is folded, the other writer's step stays on top and the panel's Undo is off.
    func testOutsideWriterKeepsTheStepsSeparate() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        try await videosAskOutsideEdit(editor)
        let refused = await effect(host, matte, "gaussian_blur")
        XCTAssertFalse(refused.success)
        XCTAssertTrue(refused.text.contains("stale_revision") && refused.text.contains("Stop editing"), refused.text)
        await end(host)
        XCTAssertEqual(editor.askPast.count, past.count + 2, "\(editor.askPast)")
        XCTAssertEqual(Array(editor.askPast.prefix(past.count + 1)), past + ["Senko Edit"], "Senko's own step stays its own")
        XCTAssertNotEqual(editor.askPast.last, "Senko Edit", "the other writer's step stays on top")
        XCTAssertFalse(host.canUndo)
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
        XCTAssertFalse(editor.busy)
        await assertNoMark(editor)
        let before = editor.askPast
        await host.undo()
        XCTAssertEqual(editor.askPast, before, "Undo did nothing")
    }

    /// Another writer's step seen at an outline: Senko's next edit is refused before it is sent.
    func testOutsideWriterSeenAtOutlineRefusesTheNextEdit() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        try await videosAskOutsideEdit(editor)
        _ = await outline(host)
        let refused = await effect(host, matte, "gaussian_blur")
        XCTAssertFalse(refused.success)
        XCTAssertEqual(host.batchesSent, 1, "the second edit never went out")
        await end(host)
        XCTAssertEqual(editor.askPast.count, past.count + 2, "\(editor.askPast)")
        XCTAssertNotEqual(editor.askPast.last, "Senko Edit", "no Senko step on top of the other writer's")
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
        await assertNoMark(editor)
    }

    /// Another writer while Senko's mark holds no step of its own (a selection-only batch): the mark and the lock are
    /// dropped, the edit is refused stale, and the retry after a re-read lands as one step on top of the other writer's.
    func testOutsideWriterBeforeOwnStepsDropsTheMarkAndRetries() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await edit(host, Self.deselect)
        try await videosAskOutsideEdit(editor)
        _ = await outline(host)
        let refused = await effect(host, matte, "tint")
        XCTAssertFalse(refused.success)
        XCTAssertTrue(refused.text.contains("stale_revision") && refused.text.contains("retry once"), refused.text)
        XCTAssertFalse(editor.askHolding, "the user isn't locked out by a change that never landed")
        _ = await outline(host)
        let tinted = await effect(host, matte, "tint")
        XCTAssertTrue(tinted.success, tinted.text)
        XCTAssertEqual(host.batchesSent, 2, "the refused edit never went out")
        await end(host)
        XCTAssertEqual(editor.askPast.count, past.count + 2, "\(editor.askPast)")
        XCTAssertEqual(editor.askPast.last, "Senko Edit")
        XCTAssertEqual(host.state.undo, .available)
        await assertNoMark(editor)
    }

    /// Another writer after Senko's read and before its first edit: the edit is refused with re-read guidance; an edit
    /// without a fresh read is refused again (never a blind retry), and that second refusal tells Senko to stop.
    func testAStaleEditIsRefusedWithReReadGuidance() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        try await videosAskOutsideEdit(editor)
        let first = await effect(host, matte, "tint")
        XCTAssertFalse(first.success)
        XCTAssertTrue(first.text.contains("stale_revision") && first.text.contains("Read it again with outline"), first.text)
        XCTAssertFalse(editor.askHolding)
        let blind = await effect(host, matte, "tint")
        XCTAssertFalse(blind.success, "no blind retry")
        XCTAssertTrue(blind.text.contains("Stop editing"), blind.text)
        await end(host)
        XCTAssertEqual(editor.askPast.count, past.count + 1, "only the other writer's step")
        await assertNoMark(editor)
        // The next message reads again and edits.
        host.beginMessage()
        _ = await outline(host)
        let tinted = await effect(host, matte, "tint")
        XCTAssertTrue(tinted.success, tinted.text)
        await end(host)
        XCTAssertEqual(editor.askPast.last, "Senko Edit")
    }

    /// The chat agent writes after the message and the editor hasn't seen it yet: the panel's Undo reads History first,
    /// so it never undoes the agent's step.
    func testPanelUndoAfterAnUnseenOutsideWriteKeepsTheirStep() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await end(host)
        XCTAssertTrue(host.canUndo)
        try await videosAskOutsideEdit(editor)
        XCTAssertTrue(host.canUndo, "the editor hasn't seen the agent's step")
        let agent = try await editor.worker.inspect()["history"]["past"].array.map(\.text)
        await host.undo()
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        XCTAssertEqual(editor.askPast, agent, "the agent's step stays")
        XCTAssertFalse(host.canUndo)
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
    }

    /// Two messages, then the second is undone by hand: the panel's Undo is off; the first message's step stays.
    func testHeaderUndoAfterTwoMessagesTurnsUndoOff() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await end(host)
        let afterFirst = editor.askVideo
        host.beginMessage()
        _ = await outline(host)
        _ = await effect(host, matte, "gaussian_blur")
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit", "Senko Edit"])
        XCTAssertTrue(host.canUndo)
        await editor.run("edit.undo")?.value
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertFalse(host.canUndo, "an undo since the message turns the panel's Undo off")
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
        await host.undo()
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "the first message's step stays")
        XCTAssertEqual(editor.askVideo, afterFirst)
    }

    func testHistoryJumpAfterTwoMessagesTurnsUndoOff() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await end(host)
        let afterFirst = editor.askVideo
        host.beginMessage()
        _ = await outline(host)
        _ = await effect(host, matte, "gaussian_blur")
        await end(host)
        editor.jumpHistory(to: past.count + 1)
        _ = await VideoPlaybackFixture.wait(10) { !editor.busy && editor.askPast.count == past.count + 1 }
        XCTAssertFalse(host.canUndo)
        await host.undo()
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertEqual(editor.askVideo, afterFirst)
    }

    /// An undo then a redo is the same History again: the panel's Undo comes back and takes back only the second message.
    func testUndoThenRedoBringsUndoBack() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await end(host)
        let afterFirst = editor.askVideo
        host.beginMessage()
        _ = await outline(host)
        _ = await effect(host, matte, "gaussian_blur")
        await end(host)
        await editor.run("edit.undo")?.value
        XCTAssertFalse(host.canUndo)
        await editor.run("edit.redo")?.value
        XCTAssertTrue(host.canUndo, "the same History again")
        try await slidesAskWait { host.state.undo == .available }
        await host.undo()
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertEqual(editor.askVideo, afterFirst)
        XCTAssertEqual(host.state.undo, .none)
    }

    /// Another writer's undo mid-message, right after Senko's own step, over an earlier message's "Senko Edit": the serial
    /// and the top label still match, the counts don't; Senko's next edit is refused and nothing is folded.
    func testOutsideUndoMidMessageFoldsNothing() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await end(host)
        let afterFirst = editor.askVideo
        host.beginMessage()
        _ = await outline(host)
        _ = await effect(host, matte, "gaussian_blur")
        _ = try await editor.worker.execute("edit.undo", [:])
        _ = await outline(host)
        let refused = await effect(host, matte, "tint")
        XCTAssertFalse(refused.success, refused.text)
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "the first message's step stays, nothing folded on it")
        XCTAssertEqual(editor.askVideo, afterFirst)
        XCTAssertFalse(host.canUndo)
        await assertNoMark(editor)
    }

    func testSquashRefusedKeepsSteps() async throws {
        let editor = try await videosAskEditor(self)
        try await editor.setHistoryLimitForTesting(1)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        _ = await effect(host, matte, "gaussian_blur")
        await end(host)
        XCTAssertEqual(editor.askPast, ["Senko Edit"], "the trimmed History keeps Senko's last step, unfolded")
        XCTAssertFalse(host.canUndo, "no single-step Undo")
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
        XCTAssertFalse(editor.busy)
        await assertNoMark(editor)
    }

    /// Mask tracking pushes History from a background job: Senko's next steps still count as its own.
    func testAfterABackgroundPushTheMessageStillSquashes() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        await editor.perform(edits: true) {
            editor.snapshot = try await editor.worker.execute("masks.add", ["clip": .integer(matte), "shape": .string("rectangle"), "effect": .string("opacity"),
                                                                             "center": .array([.integer(640), .integer(360)]), "size": .array([.integer(200), .integer(120)])])
            try await editor.update()
        }?.value
        editor.trackMask(["clip": .integer(matte), "effect": .string("opacity"), "mask": .integer(0), "frames": .integer(3)])
        try await slidesAskWait(30) { !editor.busy }
        XCTAssertEqual(editor.askPast.last, "Track Mask", "\(editor.askPast)")
        let past = editor.askPast
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        _ = await effect(host, matte, "tint")
        _ = await effect(host, matte, "gaussian_blur")
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "Senko's steps fold into one")
        XCTAssertEqual(host.state.undo, .available)
    }

    // MARK: Refusals

    func testAFailedBatchLeavesNoPartialEdit() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, serial = editor.askSerial, video = editor.askVideo, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        let result = await edit(host, "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(matte)],\"effect\":\"tint\"}},{\"id\":\"effects.nope\",\"params\":{}}]")
        XCTAssertFalse(result.success)
        XCTAssertTrue(result.text.contains("Nothing was changed:"), result.text)
        XCTAssertTrue(result.text.contains("Command index:1 (effects.nope)"), result.text)
        XCTAssertTrue(result.text.contains("\"code\":\"edit_failed\""), result.text)
        await end(host)
        XCTAssertEqual(editor.askPast, past)
        XCTAssertEqual(editor.askSerial, serial)
        XCTAssertEqual(editor.askVideo, video, "the first command's tint did not stay")
        XCTAssertEqual(host.state.undo, .none)
        await assertNoMark(editor)
    }

    func testRefusedIdsNeverReachTheEngine() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, revision = editor.snapshot["revision"]
        let host = try host(editor)
        host.beginMessage()
        for id in ["project.rename", "record.start", "multicam.switch", "edit.purge", "file.save", "edit.undo", "senko.x", "history.jump"] {
            let result = await edit(host, "[{\"id\":\"\(id)\",\"params\":{\"name\":\"X\"}}]")
            XCTAssertFalse(result.success)
            XCTAssertTrue(result.text.contains("\"code\":\"not_allowed\"") && result.text.contains(id), result.text)
        }
        let bad = await edit(host, "not json")
        XCTAssertTrue(bad.text.contains("\"code\":\"invalid\""), bad.text)
        let other = await host.handle(name: "senko_other", argumentsJSON: "{}")
        XCTAssertTrue(other.text.contains("Use senko_videos"), other.text)
        await end(host)
        XCTAssertEqual(host.batchesSent, 0)
        XCTAssertEqual(host.holds, 0)
        XCTAssertEqual(editor.askPast, past)
        XCTAssertEqual(editor.snapshot["revision"], revision)
    }

    // MARK: The transport while Senko edits

    /// Review Focus 4: play and the ruler stay live while Senko holds the editor; the playhead they leave waits
    /// uncommitted and commits at the release.
    func testTransportStaysLiveWhileSenkoEdits() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        XCTAssertTrue(editor.askHolding)
        let revision = try await editor.worker.inspect()["revision"]
        editor.scrub(to: 40)
        let scrubbed = await VideoPlaybackFixture.wait(10) { editor.scrubImage != nil }
        XCTAssertTrue(scrubbed, "the ruler renders while Senko edits")
        editor.endScrub(at: 40)
        XCTAssertEqual(editor.pendingPlayhead, 40, "the commit waits for the release")
        editor.togglePlay()
        XCTAssertTrue(editor.isPlaying, "Play starts while Senko edits")
        try await Task.sleep(for: .milliseconds(300))
        editor.togglePlay()
        XCTAssertFalse(editor.isPlaying)
        let parked = try XCTUnwrap(editor.pendingPlayhead)
        let midRun = try await editor.worker.inspect()["revision"]
        XCTAssertEqual(midRun, revision, "no playhead write reached the engine mid-message")
        await end(host)
        let committed = await VideoPlaybackFixture.wait(10) { !editor.busy && editor.pendingPlayhead == nil }
        XCTAssertTrue(committed)
        XCTAssertEqual(editor.snapshot["sequence"]["playhead"].int / editor.ticksPerFrame, parked, "committed at the release")
    }

    /// Scrubbing between two of Senko's edits doesn't make the second one stale: still one "Senko Edit".
    func testScrubBetweenEditsKeepsOneStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        editor.scrub(to: 30)
        _ = await VideoPlaybackFixture.wait(5) { editor.scrubImage != nil }
        editor.endScrub(at: 30)
        let blurred = await effect(host, matte, "gaussian_blur")
        XCTAssertTrue(blurred.success, blurred.text)
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        _ = await VideoPlaybackFixture.wait(10) { !editor.busy && editor.pendingPlayhead == nil }
        XCTAssertEqual(editor.snapshot["sequence"]["playhead"].int / editor.ticksPerFrame, 30)
    }

    /// Playing while Senko edits: Senko's change stops playback (its picture is stale), and the frame waits for the release.
    func testSenkosChangeStopsPlayback() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        editor.togglePlay()
        XCTAssertTrue(editor.isPlaying)
        try await Task.sleep(for: .milliseconds(200))
        _ = await effect(host, matte, "gaussian_blur")
        XCTAssertFalse(editor.isPlaying, "Senko's change stopped playback")
        XCTAssertNotNil(editor.pendingPlayhead, "its frame waits for the release")
        await end(host)
        let committed = await VideoPlaybackFixture.wait(10) { !editor.busy && editor.pendingPlayhead == nil }
        XCTAssertTrue(committed)
    }

    // MARK: Closing mid-edit

    /// Review Focus 2: the editor closing (Done, the background past the bound) while Senko holds it squashes the message
    /// into its one step now and lets go; the message's own end finds nothing left; the host never holds again; the
    /// panel's Undo is guarded as usual.
    func testCloseMidEditSquashesAndReleases() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        _ = await effect(host, matte, "gaussian_blur")
        XCTAssertTrue(editor.askHolding)
        await host.abandonHold()
        XCTAssertTrue(host.detached)
        XCTAssertFalse(editor.askHolding)
        XCTAssertFalse(editor.busy)
        XCTAssertFalse(host.state.senkoEditing)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "squashed before the editor let go")
        XCTAssertFalse(editor.snapshot["project"]["dirty"].flag, "and saved")
        XCTAssertEqual(host.state.undo, .available)
        await assertNoMark(editor)
        let late = await effect(host, matte, "tint")
        XCTAssertFalse(late.success, "a detached host never holds again: \(late.text)")
        XCTAssertTrue(late.text.contains("closed"), late.text)
        await end(host, .stopped)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertFalse(editor.askHolding)
        // Nothing held: abandoning is a no-op.
        await host.abandonHold()
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
    }

    // MARK: The chat's senko-videos on the open project

    /// Review Focus 3: a senko-videos run from the panel's own chat during a message goes through the host: it lands in
    /// the message's one step, and a later user change still turns Undo off.
    func testASenkoVideosRunDuringAMessageLandsInTheSameStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let id = try XCTUnwrap(editor.projectID)
        let host = try host(editor)
        XCTAssertNil(VideosEditorHost.messageHost(for: id, session: Self.chat), "no message, no routing")
        host.beginMessage()
        XCTAssertTrue(VideosEditorHost.messageHost(for: id, session: Self.chat) === host)
        XCTAssertNil(VideosEditorHost.messageHost(for: id, session: "another-chat"))
        XCTAssertNil(VideosEditorHost.messageHost(for: id, session: nil))
        _ = await effect(host, matte, "tint")
        let posts = VideosAskPosts()
        let observer = NotificationCenter.default.addObserver(forName: .senkoVideosChanged, object: nil, queue: nil) { _ in posts.count += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let reply = try await shellMatte(editor)
        XCTAssertNotEqual(reply["projectId"], .null, "the shell reads the engine's answer: \(reply)")
        XCTAssertEqual(host.holds, 1)
        XCTAssertEqual(host.marks, 1)
        _ = await outline(host)
        let after = await effect(host, matte, "gaussian_blur")
        XCTAssertTrue(after.success, "the shell's write is Senko's own: \(after.text)")
        await end(host)
        XCTAssertNil(VideosEditorHost.messageHost(for: id, session: Self.chat), "the message ended")
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "the shell's write is in the message's one step")
        XCTAssertEqual(host.state.undo, .available)
        XCTAssertEqual(posts.count, 0, "the routed write posts no change notice")
        await editor.run("timeline.razor", ["time": .integer(48 * editor.ticksPerFrame), "track": .string("V1")])?.value
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
    }

    /// A senko-videos run as the message's first change takes the lock and the mark; the user's edit then waits.
    func testASenkoVideosRunFirstTakesTheLock() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast
        let host = try host(editor)
        host.beginMessage()
        _ = try await shellMatte(editor)
        XCTAssertTrue(editor.askHolding)
        XCTAssertTrue(host.state.senkoEditing)
        XCTAssertNil(editor.run("timeline.razor", ["time": .integer(48 * editor.ticksPerFrame), "track": .string("V1")]), "the user's edit waits")
        _ = try await shellMatte(editor)
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"], "both writes are one step")
        XCTAssertEqual(host.state.undo, .available)
        await host.undo()
        _ = await VideoPlaybackFixture.wait(5) { !editor.busy }
        XCTAssertEqual(editor.askPast, past)
        await assertNoMark(editor)
    }

    /// Another chat's write (or one with no session) while the host holds the project is refused busy, as the editor's
    /// lock refuses the user; with nothing held it is written as before and stays its own step.
    func testAnotherSessionsRunWhileHeldIsRefusedBusy() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        for session in ["another-chat", nil] as [String?] {
            do {
                _ = try await shellMatte(editor, session: session)
                XCTFail("refused while Senko holds the project")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("busy"), error.localizedDescription)
            }
        }
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertEqual(host.state.undo, .available)
        // Not held: another chat's write goes through as before, its own step, and Undo turns off.
        _ = try await shellMatte(editor, session: "another-chat")
        await reload(editor)
        XCTAssertEqual(editor.askPast.count, past.count + 2)
        try await slidesAskWait { host.state.undo != .available }
        XCTAssertEqual(host.state.undo, .unavailable(VideosEditorHost.changedSinceMessage))
    }

    /// A second host on the same project never takes the routing from a first host whose message is running; a host
    /// that goes away leaves the registry.
    func testRoutingStaysWithTheRunningMessagesHost() async throws {
        let editor = try await videosAskEditor(self)
        let id = try XCTUnwrap(editor.projectID)
        let first = try host(editor)
        first.beginMessage()
        var second: VideosEditorHost? = try XCTUnwrap(VideosEditorHost(editor: editor, scope: nil))
        second?.chatSessionID = { Self.chat }
        XCTAssertTrue(VideosEditorHost.messageHost(for: id, session: Self.chat) === first, "the newer host doesn't steal the routing")
        await end(first)
        XCTAssertNil(VideosEditorHost.messageHost(for: id, session: Self.chat))
        second?.beginMessage()
        XCTAssertTrue(VideosEditorHost.messageHost(for: id, session: Self.chat) === second)
        second?.endMessage(.completed)
        await second?.settled()
        XCTAssertEqual(VideosEditorHost.attachedHosts(for: id).count, 2)
        second = nil
        try await slidesAskWait { VideosEditorHost.attachedHosts(for: id).count == 1 }
        XCTAssertTrue(VideosEditorHost.attachedHosts(for: id).first === first, "the host that went away left the registry")
    }

    // MARK: Fix round 1

    /// I1: a playhead the release commits (the user played during the message) is view state: the next message's edit
    /// without a read isn't refused stale.
    func testAPlayheadCommittedAtTheReleaseDoesNotMakeTheNextEditStale() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        editor.togglePlay()
        XCTAssertTrue(editor.isPlaying)
        try await Task.sleep(for: .milliseconds(300))
        editor.togglePlay()
        XCTAssertNotNil(editor.pendingPlayhead, "the playhead waits for the release")
        await end(host)
        let committed = await VideoPlaybackFixture.wait(10) { !editor.busy && editor.pendingPlayhead == nil }
        XCTAssertTrue(committed)
        let squashed = editor.askSerial
        host.beginMessage()
        let blurred = await effect(host, matte, "gaussian_blur")
        XCTAssertTrue(blurred.success, blurred.text)
        XCTAssertEqual(host.staleRefusals, 0)
        XCTAssertEqual(host.batchesSent, 2)
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit", "Senko Edit"])
        XCTAssertGreaterThan(editor.askSerial, squashed)
    }

    /// I1: a real user edit between messages still refuses Senko's edit without a read.
    func testAUserEditBetweenMessagesStillRefusesStale() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await end(host)
        await editor.run("timeline.razor", ["time": .integer(48 * editor.ticksPerFrame), "track": .string("V1")])?.value
        host.beginMessage()
        let refused = await effect(host, matte, "gaussian_blur")
        XCTAssertFalse(refused.success)
        XCTAssertTrue(refused.text.contains("stale_revision"), refused.text)
        XCTAssertEqual(host.staleRefusals, 1)
        await end(host)
        await assertNoMark(editor)
    }

    /// M4: Senko edits right after its own routed senko-videos run, without an outline: not refused against its own write.
    func testAnEditAfterARoutedRunIsNotStale() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await outline(host)
        _ = try await shellMatte(editor)
        let tinted = await effect(host, matte, "tint")
        XCTAssertTrue(tinted.success, tinted.text)
        XCTAssertEqual(host.staleRefusals, 0)
        await end(host)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
    }

    /// M3: after another writer's step on top of Senko's own, a routed run is refused (nothing more lands on it).
    func testARoutedRunAfterAForeignStepIsRefused() async throws {
        let editor = try await videosAskEditor(self)
        let matte = editor.askMatte
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        try await videosAskOutsideEdit(editor)
        _ = await outline(host)
        let count = try await editor.worker.inspect()["history"]["past"].array.count
        do {
            _ = try await shellMatte(editor)
            XCTFail("refused after another writer's step")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Stop editing"), error.localizedDescription)
        }
        let after = try await editor.worker.inspect()["history"]["past"].array.count
        XCTAssertEqual(after, count, "nothing landed")
        await end(host)
        await assertNoMark(editor)
    }

    /// M1: a host that abandoned its hold no longer takes its session's runs: they go to the engine as their own step.
    func testADetachedHostDoesNotTakeRuns() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let id = try XCTUnwrap(editor.projectID)
        let host = try host(editor)
        host.beginMessage()
        _ = await effect(host, matte, "tint")
        await host.abandonHold()
        XCTAssertNil(VideosEditorHost.messageHost(for: id, session: Self.chat))
        XCTAssertFalse(VideosEditorHost.isHeld(id))
        _ = try await shellMatte(editor)
        await reload(editor)
        XCTAssertEqual(editor.askPast.count, past.count + 2, "\(editor.askPast)")
        XCTAssertEqual(Array(editor.askPast.prefix(past.count + 1)), past + ["Senko Edit"])
        await end(host, .stopped)
    }

    // MARK: A real chat run

    func testAChatRunEditsTheProjectAsOneStep() async throws {
        let editor = try await videosAskEditor(self)
        let past = editor.askPast, matte = editor.askMatte
        let host = try host(editor)
        let h = AgentLoopHarness()
        await h.start()
        addTeardownBlock { await h.stop() }
        h.seedUserTurn("Tint and blur the background")
        h.vm.attach(host)
        let tint = "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(matte)],\"effect\":\"tint\"}}]"
        let blur = "[{\"id\":\"effects.apply\",\"params\":{\"clips\":[\(matte)],\"effect\":\"gaussian_blur\"}}]"
        h.provider.script(.reply(AgentScript.tool("t1", VideosAsk.toolName, ["action": "edit", "commands": tint]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.tool("t2", VideosAsk.toolName, ["action": "edit", "commands": blur]) + [AgentScript.toolUse]))
        h.provider.script(.reply(AgentScript.text("Tinted and blurred it.") + [AgentScript.endTurn]))
        try await h.vm.runAgentLoop()
        await host.settled()
        let request = try XCTUnwrap(h.provider.requests.first)
        XCTAssertTrue(request.toolNames.contains(VideosAsk.toolName))
        XCTAssertTrue(request.systemPrompt?.contains("You are inside the user's video project 'Transport fixture'") == true)
        XCTAssertEqual(editor.askPast, past + ["Senko Edit"])
        XCTAssertEqual(host.marks, 1)
        XCTAssertFalse(editor.busy)
        XCTAssertEqual(host.state.undo, .available)
        h.vm.detach()
    }
}
