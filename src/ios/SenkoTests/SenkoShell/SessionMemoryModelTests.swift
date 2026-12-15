import XCTest
@testable import Senko

/// A hold point inside an async closure under test.
private actor Latch {
    private var waiter: CheckedContinuation<Void, Never>?
    private var opened = false
    private var arrived = false

    func wait() async {
        arrived = true
        guard !opened else { return }
        await withCheckedContinuation { waiter = $0 }
    }
    func open() {
        opened = true
        waiter?.resume()
        waiter = nil
    }
    var hasArrived: Bool { arrived }
    func untilArrived() async {
        while !arrived { await Task.yield() }
    }
}

/// Scripted loads: each call returns the next answer, waiting on its latch if it has one.
private actor Loads {
    private var answers: [(latch: Latch?, files: [MemoryInspector.File])]
    private(set) var calls = 0
    init(_ answers: [(latch: Latch?, files: [MemoryInspector.File])]) { self.answers = answers }
    func next() async -> [MemoryInspector.File] {
        let answer = answers[calls]
        calls += 1
        if let latch = answer.latch { await latch.wait() }
        return answer.files
    }
}

private enum Refused: LocalizedError {
    case disk
    var errorDescription: String? { "refused" }
}

@MainActor final class SessionMemoryModelTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("session-memory-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func model(_ root: URL, didWrite: @escaping @MainActor (String) async -> Void = { _ in }) -> SessionMemoryModel {
        let now = day
        return SessionMemoryModel(root: root, clock: { now }, didWrite: didWrite)
    }
    private func global(_ text: String) -> [MemoryInspector.File] {
        [MemoryInspector.File(name: "GLOBAL.md", daysAgo: nil, text: text)]
    }
    private func todaysLog(in root: URL, entry: String) throws -> URL {
        let url = root.appendingPathComponent(MemoryInspectorFiles(root: root, now: day).name(daysAgo: 0))
        try "<!-- 2026-11-02 10:00:00 -->\n\(entry)\n\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func testLoadPublishesContextOffTheFiles() async throws {
        let root = try folder()
        try "soul".write(to: root.appendingPathComponent("SOUL.md"), atomically: true, encoding: .utf8)
        let sheet = model(root)
        XCTAssertFalse(sheet.hasLoaded)
        XCTAssertEqual(sheet.files.count, 0)
        await sheet.reload()
        XCTAssertTrue(sheet.hasLoaded)
        XCTAssertFalse(sheet.isBusy)
        XCTAssertEqual(sheet.files.map(\.name), ["SOUL.md", "GLOBAL.md"])
        XCTAssertEqual(sheet.files.first?.text, "soul")
    }

    func testOnlySuccessfulWritesAnnounceTheFileTheyChanged() async throws {
        let root = try folder()
        let log = try todaysLog(in: root, entry: "first")
        var announced: [String] = []
        let sheet = model(root) { announced.append($0) }
        try await sheet.saveFile("GLOBAL.md", base: "", text: "global")
        try await sheet.saveFile("SOUL.md", base: "", text: "soul")
        try await sheet.edit(UUID(), original: "first", text: "edited")
        XCTAssertEqual(announced, ["GLOBAL.md", "SOUL.md", log.lastPathComponent])
        XCTAssertEqual(try text(root.appendingPathComponent("SOUL.md")), "soul")

        let broken = model(root.appendingPathComponent("missing")) { announced.append($0) }
        do {
            try await broken.saveFile("SOUL.md", base: "", text: "lost")
            XCTFail("the folder does not exist")
        } catch {}
        XCTAssertEqual(announced.count, 3)
    }

    func testEachFileMarksItsOwnSyncRecord() {
        XCTAssertTrue(SessionMemoryModel.syncRecord(for: "SOUL.md") == ("SoulV2", "soul"))
        XCTAssertTrue(SessionMemoryModel.syncRecord(for: "GLOBAL.md") == ("MemoryGlobalV2", "memory-global"))
        XCTAssertTrue(SessionMemoryModel.syncRecord(for: "2026-11-02.md") == ("MemoryDailyV2", "2026-11-02"))
    }

    func testSaveReloadsSoRowsNeverKeepOlderText() async throws {
        let root = try folder()
        let sheet = model(root)
        await sheet.reload()
        XCTAssertEqual(sheet.files.first { $0.name == "GLOBAL.md" }?.text, "")
        try await sheet.saveFile("GLOBAL.md", base: "", text: "newer")
        XCTAssertEqual(sheet.files.first { $0.name == "GLOBAL.md" }?.text, "newer")
    }

    func testSecondEditAndRevokeTargetTheEditedText() async throws {
        let root = try folder()
        let log = try todaysLog(in: root, entry: "first")
        let sheet = model(root)
        let id = UUID()
        try await sheet.edit(id, original: "first", text: "second")
        XCTAssertTrue(try text(log).contains("second"))
        try await sheet.edit(id, original: "first", text: "third")
        XCTAssertTrue(try text(log).contains("third"))
        XCTAssertFalse(try text(log).contains("second"))
        let notice = try await sheet.revoke(id, original: "first")
        XCTAssertTrue(notice.contains(log.lastPathComponent))
        XCTAssertEqual(try text(log), "")
    }

    func testAFailedEditKeepsTheOldTarget() async throws {
        let root = try folder()
        let log = try todaysLog(in: root, entry: "first")
        let sheet = model(root)
        let id = UUID()
        do {
            try await sheet.edit(id, original: "not there", text: "second")
            XCTFail("the entry is missing")
        } catch {}
        try await sheet.edit(id, original: "first", text: "third")
        XCTAssertTrue(try text(log).contains("third"))
    }

    func testActivitiesCarryEditsAndIgnoreOtherBlocks() async throws {
        let root = try folder()
        _ = try todaysLog(in: root, entry: "first")
        let write = AssistantBlock(kind: .memoryTool(action: "memory_write"), content: "saved")
        write.toolInputArgs = #"{"content":"first"}"#
        let bad = AssistantBlock(kind: .memoryTool(action: "memory_write"), content: "saved")
        bad.toolInputArgs = "not json"
        let search = AssistantBlock(kind: .memoryTool(action: "memory_search"), content: "hit")
        search.toolInputArgs = #"{"keywords":"tea"}"#
        let plain = AssistantBlock(kind: .thinking, content: "hm")
        let message = ChatMessage(role: .assistant, content: "", blocks: [plain, write, bad, search])
        let sheet = model(root)

        var items = sheet.activities(in: [message])
        XCTAssertEqual(items.map(\.id), [write.id, bad.id, search.id])
        XCTAssertEqual(items[0].written, "first")
        XCTAssertNil(items[1].written)
        XCTAssertEqual(items[2].keywords, "tea")

        try await sheet.edit(write.id, original: "first", text: "edited")
        items = sheet.activities(in: [message])
        XCTAssertEqual(items[0].written, "edited")
    }

    func testAWriteFinishingAfterTheSheetLeftCompletesButPublishesNothing() async throws {
        let root = try folder()
        let latch = Latch()
        var announced = false
        let sheet = model(root) { _ in
            await latch.wait()
            announced = true
        }
        await sheet.reload()
        let before = sheet.files.map(\.text)
        let save = Task { try await sheet.saveFile("SOUL.md", base: "", text: "kept") }
        await latch.untilArrived()
        XCTAssertTrue(sheet.isBusy)
        sheet.close()
        await latch.open()
        try await save.value
        XCTAssertTrue(announced)
        XCTAssertEqual(try text(root.appendingPathComponent("SOUL.md")), "kept")
        XCTAssertEqual(sheet.files.map(\.text), before)
    }

    func testRowsStayUntilTheReloadLandsAndAreBlockedMeanwhile() async throws {
        let root = try folder()
        let latch = Latch()
        let sheet = model(root) { _ in await latch.wait() }
        await sheet.reload()
        XCTAssertFalse(sheet.isBusy)
        let save = Task { try await sheet.saveFile("SOUL.md", base: "", text: "new") }
        await latch.untilArrived()
        XCTAssertTrue(sheet.isBusy)
        XCTAssertEqual(sheet.files.first?.text, "")
        await latch.open()
        try await save.value
        XCTAssertFalse(sheet.isBusy)
        XCTAssertEqual(sheet.files.first?.text, "new")
    }

    func testAClosedSheetDropsALoadAndReopens() async throws {
        let held = Latch()
        let loads = Loads([(held, global("dropped")), (nil, global("fresh"))])
        let now = day
        let sheet = SessionMemoryModel(root: try folder(), clock: { now }, load: { await loads.next() })
        let load = Task { await sheet.reload() }
        await held.untilArrived()
        sheet.close()
        await held.open()
        await load.value
        XCTAssertFalse(sheet.hasLoaded)
        XCTAssertFalse(sheet.isBusy)
        XCTAssertTrue(sheet.files.isEmpty)
        await sheet.reload()
        XCTAssertFalse(sheet.hasLoaded)
        let callsWhileClosed = await loads.calls
        XCTAssertEqual(callsWhileClosed, 1, "a closed sheet does not read")
        sheet.open()
        await sheet.reload()
        XCTAssertTrue(sheet.hasLoaded)
        XCTAssertEqual(sheet.files.first?.text, "fresh")
        sheet.close()
    }

    func testANewerLoadWins() async throws {
        let older = Latch()
        let loads = Loads([(older, global("older")), (nil, global("newer"))])
        let now = day
        let sheet = SessionMemoryModel(root: try folder(), clock: { now }, load: { await loads.next() })
        let first = Task { await sheet.reload() }
        await older.untilArrived()
        await sheet.reload()
        XCTAssertEqual(sheet.files.first?.text, "newer")
        await older.open()
        await first.value
        XCTAssertTrue(sheet.hasLoaded)
        XCTAssertFalse(sheet.isBusy)
        XCTAssertEqual(sheet.files.first?.text, "newer", "the older answer arrived last but is dropped")
    }

    func testAStaleSaveIsRefusedAndTheNewestTextShows() async throws {
        let root = try folder()
        let url = root.appendingPathComponent("GLOBAL.md")
        try "one".write(to: url, atomically: true, encoding: .utf8)
        var announced: [String] = []
        let sheet = model(root) { announced.append($0) }
        await sheet.reload()
        // Settings or sync changes the file while the user edits "one".
        try "two".write(to: url, atomically: true, encoding: .utf8)
        do {
            try await sheet.saveFile("GLOBAL.md", base: "one", text: "mine")
            XCTFail("the file moved on")
        } catch let conflict as MemoryConflict {
            XCTAssertEqual(conflict.latest, "two")
        }
        XCTAssertEqual(try text(url), "two")
        XCTAssertEqual(sheet.files.first { $0.name == "GLOBAL.md" }?.text, "two")
        XCTAssertEqual(announced, [])
        XCTAssertFalse(sheet.isBusy)
    }

    func testASheetEditRacingAnAgentWriteKeepsBoth() async throws {
        let root = try folder()
        let log = try todaysLog(in: root, entry: "first")
        let io = MemoryInspectorFiles(root: root, now: day)
        let sheet = model(root)
        await sheet.reload()
        for round in 0..<20 {
            let entry = "agent \(round)"
            // Like executeMemoryWrite: read, prepend and write on the main actor.
            let agent = Task { @MainActor in
                if round.isMultiple(of: 2) { await Task.yield() }
                let current = io.read(log.lastPathComponent)
                try ("<!-- 2026-11-02 11:00:00 -->\n\(entry)\n\n" + current)
                    .write(to: log, atomically: true, encoding: .utf8)
            }
            let edit = Task { try await sheet.edit(UUID(), original: round == 0 ? "first" : "edit \(round - 1)", text: "edit \(round)") }
            try await agent.value
            try await edit.value
            let final = try text(log)
            XCTAssertTrue(final.contains(entry), "round \(round) lost the agent entry")
            XCTAssertTrue(final.contains("edit \(round)"), "round \(round) lost the edit")
        }
    }

    func testAChangeNotificationReloadsTheOpenSheetOnly() async throws {
        let root = try folder()
        let url = root.appendingPathComponent("GLOBAL.md")
        let center = NotificationCenter()
        let now = day
        let sheet = SessionMemoryModel(root: root, clock: { now }, center: center, didWrite: { _ in })
        sheet.open()
        await sheet.reload()
        try "from memory_write".write(to: url, atomically: true, encoding: .utf8)
        center.post(name: .memoryFilesDidChange, object: nil)
        for _ in 0..<200 where sheet.files.first(where: { $0.name == "GLOBAL.md" })?.text != "from memory_write" {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(sheet.files.first { $0.name == "GLOBAL.md" }?.text, "from memory_write")
        sheet.close()
        try "after close".write(to: url, atomically: true, encoding: .utf8)
        center.post(name: .memoryFilesDidChange, object: nil)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(sheet.files.first { $0.name == "GLOBAL.md" }?.text, "from memory_write")
    }

    func testAnEmptiedDailyLogKeepsItsRowUntilThePageLeaves() async throws {
        let root = try folder()
        let log = try todaysLog(in: root, entry: "first")
        let sheet = model(root)
        await sheet.reload()
        let base = try text(log)
        XCTAssertEqual(sheet.files.map(\.name), ["SOUL.md", "GLOBAL.md", log.lastPathComponent])
        try await sheet.saveFile(log.lastPathComponent, base: base, text: "")
        XCTAssertEqual(sheet.files.map(\.name), ["SOUL.md", "GLOBAL.md", log.lastPathComponent])
        XCTAssertEqual(sheet.files.last?.text, "")
        sheet.release(log.lastPathComponent)
        for _ in 0..<200 where sheet.files.count == 3 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(sheet.files.map(\.name), ["SOUL.md", "GLOBAL.md"])
    }

    func testASameLengthResultReplacesThePlaceholder() throws {
        let search = AssistantBlock(kind: .memoryTool(action: "memory_get"), content: "Tool: memory_get")
        search.toolInputArgs = #"{"keywords":"test"}"#
        let message = ChatMessage(role: .assistant, content: "", blocks: [search])
        let sheet = model(try folder())
        XCTAssertEqual(sheet.activities(in: [message]).first?.output, "Tool: memory_get")
        let result = "[GLOBAL.md]\ntest"
        XCTAssertEqual(result.utf8.count, "Tool: memory_get".utf8.count)
        search.content = result
        XCTAssertEqual(sheet.activities(in: [message]).first?.output, result)
        XCTAssertEqual(sheet.activityBuilds, 2)
    }

    func testSearchPreviewAndRowCountsAreLocalizedWithPlurals() {
        let one = MemoryInspector.Activity(id: UUID(), action: "memory_get", title: nil,
                                           output: "## GLOBAL.md\nUse metric units.", arguments: #"{"keywords":"units"}"#)
        XCTAssertEqual(one.preview, "Search: units (1 file)")
        let two = MemoryInspector.Activity(id: UUID(), action: "memory_get", title: nil,
                                           output: "## GLOBAL.md\na\n## 2026-11-02.md\nb", arguments: #"{"keywords":"units"}"#)
        XCTAssertEqual(two.preview, "Search: units (2 files)")
        let none = MemoryInspector.Activity(id: UUID(), action: "memory_get", title: nil, output: "", arguments: #"{"keywords":"units"}"#)
        XCTAssertEqual(none.preview, "Search: units")
        XCTAssertEqual(AppLocalized("\(1) lines available"), "1 line available")
        XCTAssertEqual(AppLocalized("\(3) lines available"), "3 lines available")
        XCTAssertEqual(AppLocalized("\(200)/\(1) lines available"), "200/1 line available")
        XCTAssertEqual(AppLocalized("\(200)/\(450) lines available"), "200/450 lines available")
        XCTAssertEqual(AppLocalized("\("Today") — \("2026-11-02.md")"), "Today — 2026-11-02.md")
    }

    func testActivitiesAreRebuiltOnlyWhenAMemoryBlockChanges() throws {
        let write = AssistantBlock(kind: .memoryTool(action: "memory_write"), content: "")
        write.toolInputArgs = #"{"content":"first"}"#
        let text = AssistantBlock(kind: .thinking, content: "a")
        let message = ChatMessage(role: .assistant, content: "", blocks: [text, write])
        let sheet = model(try folder())
        _ = sheet.activities(in: [message])
        text.content += " streaming token"
        _ = sheet.activities(in: [message])
        XCTAssertEqual(sheet.activityBuilds, 1)
        write.content = "Memory saved"
        let items = sheet.activities(in: [message])
        XCTAssertEqual(sheet.activityBuilds, 2)
        XCTAssertEqual(items.first?.output, "Memory saved")
    }
}

@MainActor final class MemoryDetailModelTests: XCTestCase {
    func testASecondSaveTapDoesNothingWhileTheFirstRuns() async {
        let latch = Latch()
        var writes: [String] = []
        let page = MemoryDetailModel(text: "old", save: { _, text in
            writes.append(text)
            await latch.wait()
        }, revoke: nil)
        page.beginEditing()
        page.updateDraft("new")
        let first = Task { await page.commit() }
        await latch.untilArrived()
        XCTAssertTrue(page.isWorking)
        await page.commit()
        page.updateDraft("typed during the save")
        XCTAssertEqual(page.draft, "new")
        await latch.open()
        await first.value
        XCTAssertEqual(writes, ["new"])
        XCTAssertFalse(page.isWorking)
    }

    func testCommitOnlyAfterTheWriteSucceeds() async {
        let page = MemoryDetailModel(text: "old", save: { _, _ in }, revoke: nil)
        page.beginEditing()
        page.updateDraft("new")
        await page.commit()
        XCTAssertEqual(page.editor.saved, "new")
        XCTAssertFalse(page.isEditing)
        XCTAssertTrue(page.showsSaved)
        XCTAssertEqual(page.savedGeneration, 1)
        XCTAssertNil(page.notice)
    }

    func testAFailedSaveKeepsTheDraftAndReports() async {
        let page = MemoryDetailModel(text: "old", save: { _, _ in throw Refused.disk }, revoke: nil)
        page.beginEditing()
        page.updateDraft("new")
        await page.commit()
        XCTAssertEqual(page.editor.saved, "old")
        XCTAssertEqual(page.draft, "new")
        XCTAssertTrue(page.isEditing)
        XCTAssertEqual(page.notice, "refused")
        XCTAssertFalse(page.showsSaved)
    }

    func testASaveAfterThePageLeftStillWritesButPublishesNothing() async {
        let latch = Latch()
        var written: String?
        let page = MemoryDetailModel(text: "old", save: { _, text in
            await latch.wait()
            written = text
        }, revoke: nil)
        page.beginEditing()
        page.updateDraft("new")
        let save = Task { await page.commit() }
        await latch.untilArrived()
        page.leave()
        await latch.open()
        await save.value
        XCTAssertEqual(written, "new")
        XCTAssertEqual(page.editor.saved, "old")
        XCTAssertFalse(page.showsSaved)
    }

    func testAFailureAfterThePageLeftRaisesNoNotice() async {
        let latch = Latch()
        let page = MemoryDetailModel(text: "old", save: nil, revoke: {
            await latch.wait()
            throw Refused.disk
        })
        let revoke = Task { await page.confirmRevoke() }
        await latch.untilArrived()
        page.leave()
        await latch.open()
        await revoke.value
        XCTAssertNil(page.notice)
        XCTAssertFalse(page.removed)
    }

    func testRevokeReportsThenClosesOnOK() async {
        var calls = 0
        let page = MemoryDetailModel(text: "old", save: nil, revoke: {
            calls += 1
            return "Removed"
        })
        await page.confirmRevoke()
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(page.notice, "Removed")
        XCTAssertTrue(page.acknowledgeNotice())
        XCTAssertNil(page.notice)
    }

    func testAFailedRevokeStaysOpen() async {
        let page = MemoryDetailModel(text: "old", save: nil, revoke: { throw Refused.disk })
        await page.confirmRevoke()
        XCTAssertEqual(page.notice, "refused")
        XCTAssertFalse(page.acknowledgeNotice())
    }

    func testASecondRevokeTapDoesNothingWhileTheFirstRuns() async {
        let latch = Latch()
        var calls = 0
        let page = MemoryDetailModel(text: "old", save: nil, revoke: {
            calls += 1
            await latch.wait()
            return "Removed"
        })
        let first = Task { await page.confirmRevoke() }
        await latch.untilArrived()
        await page.confirmRevoke()
        await latch.open()
        await first.value
        XCTAssertEqual(calls, 1)
    }

    func testLatestTextReplacesTheReceiptButNeverADraft() async {
        let page = MemoryDetailModel(text: "old", save: { _, _ in }, revoke: nil)
        page.show("reloaded")
        XCTAssertEqual(page.editor.saved, "reloaded")
        page.beginEditing()
        page.updateDraft("mine")
        page.show("agent")
        XCTAssertEqual(page.draft, "mine")
        XCTAssertEqual(page.editor.saved, "reloaded")
    }

    func testAPageWithoutTextOffersNoActions() {
        let page = MemoryDetailModel(text: nil, save: nil, revoke: nil)
        XCTAssertNil(page.save)
        XCTAssertNil(page.revoke)
        XCTAssertEqual(page.editor.saved, "")
    }

    func testTheSavedToastRestartsOnEachSave() async {
        let page = MemoryDetailModel(text: "old", save: { _, _ in }, revoke: nil)
        page.beginEditing()
        page.updateDraft("new")
        await page.commit()
        let hold = Task { _ = await page.holdSavedToast(for: .seconds(30)) }
        await Task.yield()
        hold.cancel()
        await hold.value
        XCTAssertTrue(page.showsSaved, "a restart cancels the running hold without hiding the toast")
        await page.holdSavedToast(for: .milliseconds(1))
        XCTAssertFalse(page.showsSaved)
    }

    func testEditingDuringTheToastCancelsThePendingClose() async {
        let page = MemoryDetailModel(text: "entry", save: { _, _ in }, revoke: nil, leavesWhenEmpty: true)
        page.beginEditing()
        page.updateDraft("")
        await page.commit()
        XCTAssertTrue(page.leavesAfterToast)
        page.beginEditing()
        page.updateDraft("a new note")
        XCTAssertFalse(page.leavesAfterToast)
        let leaves = await page.holdSavedToast(for: .milliseconds(1))
        XCTAssertFalse(leaves, "the page stays open with the new draft")
        XCTAssertEqual(page.draft, "a new note")
    }

    func testAPageDoesNotCloseWhileASaveRuns() async {
        let latch = Latch()
        var calls = 0
        let page = MemoryDetailModel(text: "entry", save: { _, _ in
            calls += 1
            if calls == 2 { await latch.wait() }
        }, revoke: nil, leavesWhenEmpty: true)
        page.beginEditing()
        page.updateDraft("")
        await page.commit()
        // Typing and saving again before the toast ends; the second save is still running.
        page.beginEditing()
        page.updateDraft("")
        let second = Task { await page.commit() }
        await latch.untilArrived()
        let leaves = await page.holdSavedToast(for: .milliseconds(1))
        XCTAssertFalse(leaves, "never closes mid-save")
        await latch.open()
        await second.value
    }

    func testSaveSendsTheTextTheEditStartedFrom() async {
        var sent: [String] = []
        let page = MemoryDetailModel(text: "old", save: { base, text in sent = [base, text] }, revoke: nil)
        page.beginEditing()
        page.updateDraft("new")
        await page.commit()
        XCTAssertEqual(sent, ["old", "new"])
    }

    func testAConflictShowsTheNewestTextInsteadOfOverwriting() async {
        let page = MemoryDetailModel(text: "old", save: { _, _ in throw MemoryConflict(latest: "agent") }, revoke: nil)
        page.beginEditing()
        page.updateDraft("mine")
        await page.commit()
        XCTAssertEqual(page.editor.saved, "agent")
        XCTAssertFalse(page.isEditing)
        XCTAssertFalse(page.showsSaved)
        XCTAssertEqual(page.notice, MemoryConflict(latest: "agent").localizedDescription)
        XCTAssertFalse(page.acknowledgeNotice(), "the page stays open")
    }

    func testAnEmptiedDailyLogClosesOnlyAfterTheToast() async {
        let page = MemoryDetailModel(text: "entry", save: { _, _ in }, revoke: nil, leavesWhenEmpty: true)
        page.beginEditing()
        page.updateDraft("")
        await page.commit()
        XCTAssertTrue(page.showsSaved)
        XCTAssertTrue(page.leavesAfterToast)
        let leaves = await page.holdSavedToast(for: .milliseconds(1))
        XCTAssertTrue(leaves)

        let kept = MemoryDetailModel(text: "entry", save: { _, _ in }, revoke: nil, leavesWhenEmpty: true)
        kept.beginEditing()
        kept.updateDraft("still here")
        await kept.commit()
        let keptLeaves = await kept.holdSavedToast(for: .milliseconds(1))
        XCTAssertFalse(keptLeaves)
    }
}
