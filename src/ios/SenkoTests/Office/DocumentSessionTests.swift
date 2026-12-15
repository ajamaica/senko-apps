import XCTest
@testable import Senko

/// Android mirror: DocumentSessionTest.kt.
@MainActor
private final class ManualScheduler: DocAutosaveScheduler {
    private(set) var delays: [TimeInterval] = []
    private var works: [(work: @MainActor () -> Void, cancelled: Bool)] = []

    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) -> DocScheduledWork {
        delays.append(seconds)
        works.append((work, false))
        return Handle(scheduler: self, index: works.count - 1)
    }

    var pendingCount: Int { works.filter { !$0.cancelled }.count }

    func runPending() {
        let ready = works.indices.filter { !works[$0].cancelled }
        for index in ready { works[index].cancelled = true; works[index].work() }
    }

    fileprivate func cancel(_ index: Int) { works[index].cancelled = true }

    private struct Handle: DocScheduledWork {
        let scheduler: ManualScheduler
        let index: Int
        func cancel() { scheduler.cancel(index) }
    }
}

final class DocumentSessionTests: XCTestCase {
    private func copyOfFixture() throws -> URL {
        let url = try OfficeFixtures.temporaryDirectory().appendingPathComponent("doc.docx")
        try FileManager.default.copyItem(at: OfficeFixtures.fixture("01-plain.docx"), to: url)
        return url
    }

    /// The bytes WordCraft hands over after an edit (any bytes do: the session writes them as they are).
    private func bytes(_ text: String) -> Data { Data("docx:\(text)".utf8) }

    private func contents(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    /// Moves the file's modification date on, as another app's save would.
    private func touch(_ url: URL, with data: Data) throws {
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: url.path)
    }

    @MainActor func testEditsAutosaveOnceAfterTheLastChange() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("one"))
        session.externalEdit(bytes("two"))
        XCTAssertEqual(session.state, .dirty)
        XCTAssertEqual(scheduler.delays, [DocumentSession.autosaveDelay, DocumentSession.autosaveDelay])
        XCTAssertEqual(scheduler.pendingCount, 1, "a later edit replaces the pending autosave")
        scheduler.runPending()
        XCTAssertEqual(session.state, .saved)
        XCTAssertEqual(try contents(url), bytes("two"))
    }

    @MainActor func testSaveNowCancelsThePendingAutosave() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("x"))
        XCTAssertTrue(session.save())
        XCTAssertEqual(scheduler.pendingCount, 0)
        XCTAssertEqual(try contents(url), bytes("x"))
    }

    @MainActor func testNothingToSaveLeavesTheFileAlone() throws {
        let url = try copyOfFixture()
        let original = try contents(url)
        let session = DocumentSession(url: url, scheduler: ManualScheduler())
        XCTAssertTrue(session.close())
        XCTAssertEqual(try contents(url), original)
    }

    @MainActor func testAFailedSaveKeepsTheEditAndShowsIt() throws {
        let folder = try OfficeFixtures.temporaryDirectory()
        let url = folder.appendingPathComponent("doc.docx")
        try FileManager.default.copyItem(at: OfficeFixtures.fixture("01-plain.docx"), to: url)
        let session = DocumentSession(url: url, scheduler: ManualScheduler())
        session.externalEdit(bytes("kept"))
        // The folder is read-only: the atomic write fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        XCTAssertFalse(session.save())
        guard case .failed = session.state else { return XCTFail("\(session.state)") }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertTrue(session.save(), "the edit is kept for the next attempt")
        XCTAssertEqual(try contents(url), bytes("kept"))
    }

    @MainActor func testWordCraftsFailedSaveShowsUntilTheNextEdit() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("one"))
        session.externalSaveFailed("WordCraft couldn't save.")
        XCTAssertEqual(session.state, .failed("WordCraft couldn't save."))
        XCTAssertEqual(scheduler.pendingCount, 0, "no autosave writes the last good bytes as if they were current")
        session.externalEdit(bytes("two"))
        XCTAssertEqual(session.state, .dirty)
    }

    @MainActor func testExternalChangeIsReloadedWhenThereAreNoLocalEdits() throws {
        let url = try copyOfFixture()
        let session = DocumentSession(url: url, scheduler: ManualScheduler())
        try touch(url, with: bytes("theirs"))
        XCTAssertEqual(session.checkForExternalChange(), .reloaded)
        XCTAssertEqual(session.state, .saved)
        XCTAssertEqual(session.checkForExternalChange(), .none, "the reloaded file is the known one")
    }

    @MainActor func testExternalChangeWithLocalEditsIsAConflict() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("mine"))
        try touch(url, with: bytes("theirs"))
        XCTAssertEqual(session.checkForExternalChange(), .conflict)
        XCTAssertEqual(session.state, .conflict)
        XCTAssertEqual(scheduler.pendingCount, 0)
        XCTAssertTrue(session.keepMine())
        XCTAssertEqual(try contents(url), bytes("mine"))
        session.externalEdit(bytes("again"))
        XCTAssertTrue(session.save(), "after Keep Mine the file is ours again")
        XCTAssertEqual(try contents(url), bytes("again"))
    }

    @MainActor func testAutosaveNeverOverwritesAnExternalChange() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("mine"))
        try touch(url, with: bytes("theirs"))
        scheduler.runPending()
        XCTAssertEqual(session.state, .conflict)
        XCTAssertEqual(try contents(url), bytes("theirs"))
        XCTAssertFalse(session.close(), "Done waits for the user's choice")
        XCTAssertTrue(session.keepMine())
        XCTAssertEqual(try contents(url), bytes("mine"))
    }

    @MainActor func testDeletedFileIsAConflictAndKeepMineRestoresIt() throws {
        let url = try copyOfFixture()
        let session = DocumentSession(url: url, scheduler: ManualScheduler())
        session.externalEdit(bytes("mine"))
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(session.save())
        XCTAssertEqual(session.state, .conflict)
        XCTAssertTrue(session.keepMine())
        XCTAssertEqual(try contents(url), bytes("mine"))
    }

    @MainActor func testAConflictStaysUntilTheUserChoosesAndTakeTheirsDropsTheEdits() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("mine"))
        try touch(url, with: bytes("theirs"))
        XCTAssertEqual(session.checkForExternalChange(), .conflict)
        session.externalEdit(bytes("more"))
        XCTAssertEqual(session.state, .conflict, "an edit during a conflict keeps the conflict")
        XCTAssertEqual(scheduler.pendingCount, 0)
        session.takeTheirs()
        XCTAssertEqual(session.state, .saved)
        XCTAssertTrue(session.close())
        XCTAssertEqual(try contents(url), bytes("theirs"), "Use the File's Version writes nothing")
    }

    @MainActor func testRelocateFollowsARename() throws {
        let url = try copyOfFixture()
        let session = DocumentSession(url: url, scheduler: ManualScheduler())
        let renamed = url.deletingLastPathComponent().appendingPathComponent("renamed.docx")
        try FileManager.default.moveItem(at: url, to: renamed)
        session.relocate(to: renamed)
        session.externalEdit(bytes("after rename"))
        XCTAssertTrue(session.save())
        XCTAssertEqual(try contents(renamed), bytes("after rename"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor func testAWrittenFileIsTakenAsSaved() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("typing"))
        session.holdAutosave()
        XCTAssertEqual(scheduler.pendingCount, 0, "no autosave races the agent's write")
        // The agent's edit on the editor's session wrote the file.
        try touch(url, with: bytes("agent"))
        session.adoptWrittenFile()
        XCTAssertEqual(session.state, .saved)
        XCTAssertEqual(session.checkForExternalChange(), .none, "the session's own write is no outside change")
        XCTAssertTrue(session.close())
        XCTAssertEqual(try contents(url), bytes("agent"))
    }

    @MainActor func testDiscardDropsPendingEditsSoNothingIsWritten() throws {
        let url = try copyOfFixture()
        let scheduler = ManualScheduler()
        let session = DocumentSession(url: url, scheduler: scheduler)
        session.externalEdit(bytes("gone"))
        try FileManager.default.removeItem(at: url)
        session.discard()
        scheduler.runPending()
        XCTAssertTrue(session.close())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    @MainActor func testTaskSchedulerRunsWorkAfterTheDelayUnlessCancelled() async throws {
        let scheduler = TaskAutosaveScheduler()
        var ran: [String] = []
        _ = scheduler.schedule(after: 0.01) { ran.append("kept") }
        scheduler.schedule(after: 0.01) { ran.append("cancelled") }.cancel()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(ran, ["kept"])
    }
}
