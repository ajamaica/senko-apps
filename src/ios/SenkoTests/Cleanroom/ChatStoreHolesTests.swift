import Foundation
import SQLite3
import XCTest
@testable import Senko

/// The holes of `docs/cleanroom/ios/chat-store-holes.md` and the rules around them that a test can reach:
/// opening the chat database, running a statement on it, saving a media file, the extension table, and an
/// assistant row's media part. The `RF2` tests are the three situations the review asks for: a database
/// with a migration pending, a statement that fails, and two tasks at once.
///
/// Every database and folder here lives in the temporary directory and is removed afterwards.
final class ChatStoreHolesTests: XCTestCase {
    private var scratch: [URL] = []
    private var rawHandles: [OpaquePointer] = []

    override func tearDown() {
        for handle in rawHandles { sqlite3_close(handle) }
        rawHandles = []
        for url in scratch { try? FileManager.default.removeItem(at: url) }
        scratch = []
    }

    // MARK: Harness

    private func folder(_ label: String = "holes") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("chatstore-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        scratch.append(url)
        return url
    }

    /// A second, plain connection to the same file, closed in tearDown.
    private func rawConnection(_ url: URL, file: StaticString = #filePath, line: UInt = #line) -> OpaquePointer? {
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &handle), SQLITE_OK, file: file, line: line)
        if let handle { rawHandles.append(handle) }
        return handle
    }

    /// Every row of `sql` on `handle`, each column as text (NULL → nil).
    private func rows(_ handle: OpaquePointer?, _ sql: String) -> [[String?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var out: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_type(statement, column) == SQLITE_NULL
                    ? nil : String(cString: sqlite3_column_text(statement, column))
            })
        }
        return out
    }

    private func scalar(_ handle: OpaquePointer?, _ sql: String) -> String? {
        rows(handle, sql).first?.first ?? nil
    }

    private func opened(_ label: String = "conn") throws -> SQLiteConnection {
        let connection = SQLiteConnection(url: try folder(label).appendingPathComponent("t.db"))
        connection.open()
        return connection
    }

    // MARK: Hole 1 — open()

    func testH1_OpenCreatesTheFileInWALModeWithForeignKeysOn() throws {
        let connection = try opened()
        defer { connection.close() }
        XCTAssertNotNil(connection.handle)
        XCTAssertTrue(FileManager.default.fileExists(atPath: connection.url.path))
        XCTAssertEqual(scalar(connection.handle, "PRAGMA journal_mode"), "wal")
        XCTAssertEqual(scalar(connection.handle, "PRAGMA foreign_keys"), "1")
        XCTAssertEqual(scalar(connection.handle, "PRAGMA busy_timeout"), "5000", "a write waits up to 5 s for a lock")
        XCTAssertFalse(connection.isDegraded, "open() does not judge the database")
    }

    func testH1_ForeignKeysAreEnforcedOnThisConnection() throws {
        let connection = try opened()
        defer { connection.close() }
        connection.exec("CREATE TABLE parent(id TEXT PRIMARY KEY)")
        connection.exec("CREATE TABLE child(id TEXT PRIMARY KEY, parent TEXT NOT NULL REFERENCES parent(id))")
        connection.exec("INSERT INTO child VALUES('orphan','missing')")
        XCTAssertEqual(scalar(connection.handle, "SELECT COUNT(*) FROM child"), "0")
        connection.exec("INSERT INTO parent VALUES('p')")
        connection.exec("INSERT INTO child VALUES('c','p')")
        connection.exec("DELETE FROM parent WHERE id='p'")
        XCTAssertEqual(scalar(connection.handle, "SELECT COUNT(*) FROM parent"), "1", "a referenced row cannot be deleted")
    }

    func testH1_OpenTurnsARollbackJournalDatabaseIntoWALAndKeepsItsRows() throws {
        let url = try folder().appendingPathComponent("t.db")
        let seed = rawConnection(url)
        XCTAssertEqual(sqlite3_exec(seed, "CREATE TABLE t(v TEXT); INSERT INTO t VALUES('kept')", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(scalar(seed, "PRAGMA journal_mode"), "delete")
        sqlite3_close(seed)
        rawHandles.removeAll()

        let connection = SQLiteConnection(url: url)
        connection.open()
        defer { connection.close() }
        XCTAssertEqual(scalar(connection.handle, "PRAGMA journal_mode"), "wal")
        XCTAssertEqual(scalar(connection.handle, "SELECT v FROM t"), "kept")
    }

    func testH1_CloseAndOpenAgainSeesTheSameRowsAndLeavesTheDegradedFlagAlone() throws {
        let connection = try opened()
        connection.exec("CREATE TABLE t(v TEXT)")
        connection.exec("INSERT INTO t VALUES('one')")
        connection.isDegraded = true
        connection.close()
        XCTAssertNil(connection.handle)
        connection.open()
        defer { connection.close() }
        XCTAssertNotNil(connection.handle)
        XCTAssertEqual(scalar(connection.handle, "SELECT v FROM t"), "one")
        XCTAssertEqual(scalar(connection.handle, "PRAGMA foreign_keys"), "1", "the settings are applied on every open")
        XCTAssertTrue(connection.isDegraded)
    }

    func testH1_OpenInAMissingFolderDoesNotThrowCreateAnythingOrServeQueries() throws {
        let missing = try folder().appendingPathComponent("not-there", isDirectory: true)
        let connection = SQLiteConnection(url: missing.appendingPathComponent("t.db"))
        connection.open()
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        XCTAssertFalse(connection.isUsable())
        connection.exec("CREATE TABLE t(v TEXT)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
        XCTAssertFalse(connection.isDegraded)
        connection.close()
        XCTAssertNil(connection.handle)
    }

    /// Fixed after the rewrite (known bug 1): the line for a failed open carries the code, not the path.
    func testH1_AFailedOpenLogsNoPath() throws {
        let missing = try folder().appendingPathComponent("not-there", isDirectory: true)
        let connection = SQLiteConnection(url: missing.appendingPathComponent("t.db"))
        let tap = LogTap()
        connection.open()
        connection.close()
        tap.stop()
        let lines = tap.lines.filter { $0.contains("open the chat database") }
        XCTAssertFalse(lines.isEmpty, "a line says the open failed")
        XCTAssertFalse(lines.contains { $0.contains(missing.path) || $0.contains("t.db") }, "\(lines)")
    }

    func testH1_OpenOnAFileThatIsNotADatabaseLeavesTheFileAsItIs() throws {
        let url = try folder().appendingPathComponent("t.db")
        let junk = Data(repeating: 0x5A, count: 4096)
        try junk.write(to: url)
        let connection = SQLiteConnection(url: url)
        connection.open()
        XCTAssertFalse(connection.isUsable())
        connection.exec("CREATE TABLE t(v TEXT)")
        connection.close()
        XCTAssertEqual(try Data(contentsOf: url), junk)
    }

    // MARK: Hole 2 — exec(_:)

    func testH2_ExecRunsStatementsInOrderAndStopsAtTheFirstThatFails() throws {
        let connection = try opened()
        defer { connection.close() }
        connection.exec("CREATE TABLE t(v TEXT PRIMARY KEY); INSERT INTO t VALUES('a'); INSERT INTO t VALUES('b')")
        XCTAssertEqual(rows(connection.handle, "SELECT v FROM t ORDER BY v").map { $0[0] }, ["a", "b"])
        connection.exec("INSERT INTO t VALUES('c'); INSERT INTO nowhere VALUES('x'); INSERT INTO t VALUES('d')")
        XCTAssertEqual(rows(connection.handle, "SELECT v FROM t ORDER BY v").map { $0[0] }, ["a", "b", "c"],
                       "statements before the failure stay, statements after it do not run")
    }

    func testH2_AFailingStatementLeavesTheConnectionUsable() throws {
        let connection = try opened()
        defer { connection.close() }
        connection.exec("CREATE TABLE t(v TEXT PRIMARY KEY)")
        connection.exec("INSERT INTO t VALUES('a')")
        XCTAssertFalse(connection.exec("this is not sql"), "a failed statement is reported")
        XCTAssertFalse(connection.exec("INSERT INTO t VALUES('a')"))
        XCTAssertTrue(connection.exec("INSERT INTO t VALUES('b')"), "and one that worked too")
        XCTAssertEqual(rows(connection.handle, "SELECT v FROM t ORDER BY v").map { $0[0] }, ["a", "b"])
    }

    func testH2_AFailureInsideATransactionNeitherEndsNorRollsItBack() throws {
        let connection = try opened()
        defer { connection.close() }
        connection.exec("CREATE TABLE t(v TEXT PRIMARY KEY)")
        connection.exec("BEGIN TRANSACTION")
        connection.exec("INSERT INTO t VALUES('before')")
        connection.exec("INSERT INTO nowhere VALUES('x')")
        XCTAssertEqual(sqlite3_get_autocommit(connection.handle), 0, "the transaction is still open")
        let outside = rawConnection(connection.url)
        XCTAssertEqual(scalar(outside, "SELECT COUNT(*) FROM t"), "0", "nothing is visible to others yet")
        connection.exec("INSERT INTO t VALUES('after')")
        connection.exec("COMMIT")
        XCTAssertNotEqual(sqlite3_get_autocommit(connection.handle), 0)
        XCTAssertEqual(rows(outside, "SELECT v FROM t ORDER BY v").map { $0[0] }, ["after", "before"])
    }

    func testH2_ExecWithoutAnOpenHandleDoesNothing() throws {
        let url = try folder().appendingPathComponent("t.db")
        let connection = SQLiteConnection(url: url)
        connection.exec("CREATE TABLE t(v TEXT)")
        XCTAssertNil(connection.handle)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "exec never opens the database by itself")
        connection.open()
        connection.exec("CREATE TABLE t(v TEXT)")
        connection.close()
        connection.exec("INSERT INTO t VALUES('late')")
        XCTAssertNil(connection.handle)
        XCTAssertEqual(scalar(rawConnection(url), "SELECT COUNT(*) FROM t"), "0")
    }

    /// Fixed after the rewrite (known bug 7): a statement waits for another connection's lock.
    func testH2_ExecWaitsWhileAnotherConnectionHoldsTheWriteLock() throws {
        let connection = try opened()
        defer { connection.close() }
        connection.exec("CREATE TABLE t(v TEXT)")
        let other = rawConnection(connection.url)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let otherHandle = UInt(bitPattern: other)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
            sqlite3_exec(OpaquePointer(bitPattern: otherHandle), "COMMIT", nil, nil, nil)
        }

        let started = Date()
        let wrote = connection.exec("INSERT INTO t VALUES('waited')")
        let waited = Date().timeIntervalSince(started)

        XCTAssertTrue(wrote, "the write landed once the lock was let go")
        XCTAssertGreaterThanOrEqual(waited, 0.3, "it waited for the lock")
        XCTAssertLessThan(waited, 5.0)
        XCTAssertEqual(scalar(connection.handle, "SELECT v FROM t"), "waited")
    }

    /// A lock held longer than the wait still fails the statement, and says so.
    func testH2_ExecReportsALockHeldPastTheWait() throws {
        let connection = try opened()
        defer { connection.close() }
        connection.exec("CREATE TABLE t(v TEXT)")
        sqlite3_busy_timeout(connection.handle, 50)
        let other = rawConnection(connection.url)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        XCTAssertFalse(connection.exec("INSERT INTO t VALUES('blocked')"))
        XCTAssertEqual(sqlite3_exec(other, "COMMIT", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(scalar(connection.handle, "SELECT COUNT(*) FROM t"), "0")
    }

    // MARK: Review focus 2 — the store on top of holes 1 and 2

    private static let foundationSchema = """
        CREATE TABLE sessions (id TEXT PRIMARY KEY, title TEXT, model_id TEXT NOT NULL,
            created_at REAL NOT NULL, updated_at REAL NOT NULL);
        CREATE TABLE messages (id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
            role TEXT NOT NULL, parts_json TEXT NOT NULL, created_at REAL NOT NULL, token_usage TEXT,
            sort_order INTEGER NOT NULL);
        CREATE TABLE compact_markers (id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES sessions(id),
            summary TEXT NOT NULL, first_kept_sort_order INTEGER NOT NULL, compacted_count INTEGER NOT NULL,
            created_at REAL NOT NULL);
        """

    func testRF2_ADatabaseWithAMigrationPendingOpensWithItsRowsAndTheNewColumns() async throws {
        let backfill = DefaultsKeySnapshot("chatStore.partFlagsBackfillV1Done")
        defer { backfill.restore() }
        let root = try folder("pending")
        let seed = rawConnection(root.appendingPathComponent("senko.db"))
        let sql = Self.foundationSchema + """
            INSERT INTO sessions VALUES ('s1', 'Before', 'model-a', 100.5, 200.25);
            INSERT INTO messages VALUES ('m1', 's1', 'user', '[{"type":"text","value":"hello"}]', 150, NULL, 0);
            """
        XCTAssertEqual(sqlite3_exec(seed, sql, nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(scalar(seed, "PRAGMA journal_mode"), "delete")
        sqlite3_close(seed)
        rawHandles.removeAll()

        let fx = ChatStoreFixture(root: root)
        let store = fx.store
        let sessions = await store.listSessions()
        XCTAssertEqual(sessions.map(\.id), ["s1"])
        XCTAssertEqual(sessions.first?.title, "Before")
        XCTAssertEqual(sessions.first?.modelId, "model-a")
        XCTAssertEqual(sessions.first?.createdAt.timeIntervalSince1970, 100.5)
        XCTAssertEqual(sessions.first?.updatedAt.timeIntervalSince1970, 200.25)
        let loaded = await store.loadMessages(sessionId: "s1")
        XCTAssertEqual(loaded.map(\.id), ["m1"])
        XCTAssertEqual(loaded.first?.parts, [.text("hello")])

        XCTAssertEqual(fx.scalar("PRAGMA journal_mode"), "wal")
        let sessionColumns = Set(fx.rows("PRAGMA table_info(sessions)").map { $0[1] ?? "" })
        let messageColumns = Set(fx.rows("PRAGMA table_info(messages)").map { $0[1] ?? "" })
        XCTAssertTrue(sessionColumns.isSuperset(of: ["category", "folder_id", "document_ref", "memory_enabled"]))
        XCTAssertTrue(messageColumns.isSuperset(of: ["part_flags", "error_info", "updated_at", "reasoning_content"]))
        XCTAssertEqual(fx.rows("SELECT id, title, model_id, created_at, updated_at FROM sessions"),
                       [["s1", "Before", "model-a", "100.5", "200.25"]])

        await store.appendMessage(ChatStoreFixtures.text("s1", .assistant, "after", at: 300, id: "m2"))
        XCTAssertEqual(fx.rows("SELECT id, sort_order FROM messages ORDER BY sort_order"), [["m1", "0"], ["m2", "1"]])
        await fx.tearDown()
    }

    func testRF2_AFailingWriteChangesNothingAndTheNextWriteWorks() async throws {
        let fx = ChatStoreFixture()
        scratch.append(fx.root)
        let store = fx.store
        let session = await store.createSession(modelId: "m")
        await store.appendMessage(ChatStoreFixtures.text(session.id, .user, "first", id: "m1"))
        let before = fx.rows("SELECT id, session_id, sort_order, parts_json FROM messages ORDER BY sort_order")

        // The message table refers to the session table and the connection enforces it (hole 1),
        // so a row for a chat that does not exist is refused; the store reports nothing.
        await store.appendMessage(ChatStoreFixtures.text("no-such-session", .user, "lost", id: "m-lost"))
        XCTAssertEqual(fx.rows("SELECT id, session_id, sort_order, parts_json FROM messages ORDER BY sort_order"), before)
        let orphans = await store.loadMessages(sessionId: "no-such-session")
        XCTAssertTrue(orphans.isEmpty)

        await store.appendMessage(ChatStoreFixtures.text(session.id, .assistant, "second", id: "m2"))
        XCTAssertEqual(fx.rows("SELECT id, sort_order FROM messages ORDER BY sort_order"), [["m1", "0"], ["m2", "1"]])
        await fx.tearDown()
    }

    /// Fixed after the rewrite (known bug 7): the store's write waits for the lock instead of being dropped.
    func testRF2_AWriteWhileAnotherConnectionHoldsTheLockWaitsForIt() async throws {
        let fx = ChatStoreFixture()
        scratch.append(fx.root)
        let store = fx.store
        let session = await store.createSession(modelId: "m")
        let other = rawConnection(fx.dbURL)
        XCTAssertEqual(sqlite3_exec(other, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let otherHandle = UInt(bitPattern: other)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
            sqlite3_exec(OpaquePointer(bitPattern: otherHandle), "COMMIT", nil, nil, nil)
        }

        let started = Date()
        await store.appendMessage(ChatStoreFixtures.text(session.id, .user, "waited", id: "m-waited"))
        let waited = Date().timeIntervalSince(started)

        XCTAssertGreaterThanOrEqual(waited, 0.3, "the store waited for the lock")
        XCTAssertEqual(fx.rows("SELECT id, sort_order FROM messages"), [["m-waited", "0"]], "the write is kept")

        await store.appendMessage(ChatStoreFixtures.text(session.id, .user, "free", id: "m-free"))
        XCTAssertEqual(fx.rows("SELECT id, sort_order FROM messages ORDER BY sort_order"), [["m-waited", "0"], ["m-free", "1"]])
        await fx.tearDown()
    }

    /// Lets a fixed number of tasks through together: each arrival waits until all of them have arrived.
    private actor StartingGate {
        private let parties: Int
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(parties: Int) { self.parties = parties }

        func arrive() async {
            if waiting.count + 1 == parties {
                let released = waiting
                waiting = []
                for continuation in released { continuation.resume() }
                return
            }
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    func testRF2_TwoTasksAtOnceKeepEveryRowInOneOrder() async throws {
        let writers = 4
        let rounds = 40
        let fx = ChatStoreFixture()
        scratch.append(fx.root)
        let store = fx.store
        let session = await store.createSession(modelId: "m")
        let sessionId = session.id
        // Each writer is one long-lived task. Before every write it waits at the gate until all writers
        // are there, so the writes of one round are released together and no writer can start round
        // n+1 before every write of round n has returned. That the tasks' calls alternate is therefore
        // a property of the test, not of the scheduler; the order inside a round is left open.
        let gate = StartingGate(parties: writers)
        await withTaskGroup(of: Void.self) { group in
            for writer in 0..<writers {
                group.addTask {
                    for round in 0..<rounds {
                        await gate.arrive()
                        await store.appendMessage(ChatStoreFixtures.text(sessionId, .user, "w\(writer)", id: "w\(writer)-\(round)"))
                    }
                }
            }
            group.addTask {
                for _ in 0..<rounds {
                    _ = await store.listSessions()
                    _ = await store.loadMessages(sessionId: sessionId)
                }
            }
        }
        let stored = fx.rows("SELECT id, sort_order FROM messages WHERE session_id = '\(sessionId)' ORDER BY sort_order")
        XCTAssertEqual(stored.count, writers * rounds)
        XCTAssertEqual(stored.map { Int($0[1] ?? "") }, Array(0..<(writers * rounds)).map(Optional.some),
                       "one unbroken sequence")
        let ids = stored.compactMap { $0[0] }
        for writer in 0..<writers {
            XCTAssertEqual(ids.filter { $0.hasPrefix("w\(writer)-") }, (0..<rounds).map { "w\(writer)-\($0)" },
                           "each task's own order is kept")
        }
        if ids.count == writers * rounds {
            for round in 0..<rounds {
                XCTAssertEqual(Set(ids[(round * writers)..<((round + 1) * writers)]),
                               Set((0..<writers).map { "w\($0)-\(round)" }),
                               "round \(round): one row from every task, stored before any row of the next round")
            }
        }
        let loaded = await store.loadMessages(sessionId: sessionId)
        XCTAssertEqual(loaded.count, writers * rounds)
        await fx.tearDown()
    }

    // MARK: Hole 3 — save(…)

    private struct Mark: Equatable {
        let type: String
        let id: String
        let operation: String
    }

    func testH3_SaveWritesTheFileThenReportsItAndReturnsItsReference() throws {
        let base = try folder("media")
        let media = SessionMediaStore(baseURL: base)
        let data = Data("picture".utf8)
        var marks: [Mark] = []
        var fileExistedWhenMarked = false
        let ref = try XCTUnwrap(media.save(data: data, mimeType: "image/png", sessionId: "sid") { type, id, operation in
            marks.append(Mark(type: type, id: id, operation: operation))
            let name = String(id.dropFirst("sid:".count))
            fileExistedWhenMarked = FileManager.default.fileExists(atPath: base.appendingPathComponent("sid/\(name)").path)
        })
        XCTAssertNotNil(UUID(uuidString: ref.id))
        XCTAssertEqual(ref.id, ref.id.uppercased())
        XCTAssertEqual(ref.relativePath, "sid/attachments/\(ref.id).png")
        XCTAssertEqual(ref.mimeType, "image/png")
        XCTAssertNil(ref.originalFileName)
        XCTAssertNil(ref.linuxPath)
        XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent(ref.relativePath)), data)
        XCTAssertEqual(marks, [Mark(type: "SessionFile", id: "sid:attachments/\(ref.id).png", operation: "upsert")])
        XCTAssertTrue(fileExistedWhenMarked, "the file is on disk before the sync ledger hears of it")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.path), ["sid"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("sid").path), ["attachments"])
    }

    func testH3_SaveKeepsWhatItIsGivenAndTakesTheExtensionFromTheLowercasedType() throws {
        let base = try folder("media")
        let media = SessionMediaStore(baseURL: base)
        var marks: [Mark] = []
        let ref = try XCTUnwrap(media.save(data: Data(), mimeType: "IMAGE/JPEG", sessionId: "s 1", originalFileName: "Photo 1.JPG",
                                           subdir: "browser/shots", linuxPath: "/var/senko/x.jpg") { type, id, operation in
            marks.append(Mark(type: type, id: id, operation: operation))
        })
        XCTAssertEqual(ref.relativePath, "s 1/browser/shots/\(ref.id).jpg")
        XCTAssertEqual(ref.mimeType, "IMAGE/JPEG", "the type is stored as given")
        XCTAssertEqual(ref.originalFileName, "Photo 1.JPG")
        XCTAssertEqual(ref.linuxPath, "/var/senko/x.jpg")
        XCTAssertEqual(marks, [Mark(type: "SessionFile", id: "s 1:browser/shots/\(ref.id).jpg", operation: "upsert")])
        let file = base.appendingPathComponent(ref.relativePath)
        XCTAssertEqual(try Data(contentsOf: file), Data(), "empty data makes an empty file")

        let unknown = try XCTUnwrap(media.save(data: Data([1]), mimeType: "video/mp4", sessionId: "s 1") { _, _, _ in })
        XCTAssertEqual(unknown.relativePath, "s 1/attachments/\(unknown.id).bin")
    }

    func testH3_EverySaveMakesANewFile() throws {
        let base = try folder("media")
        let media = SessionMediaStore(baseURL: base)
        let data = Data("same".utf8)
        let first = try XCTUnwrap(media.save(data: data, mimeType: "text/plain", sessionId: "sid", originalFileName: "a.txt") { _, _, _ in })
        let second = try XCTUnwrap(media.save(data: data, mimeType: "text/plain", sessionId: "sid", originalFileName: "a.txt") { _, _, _ in })
        XCTAssertNotEqual(first.id, second.id)
        let names = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("sid/attachments").path)
        XCTAssertEqual(Set(names), ["\(first.id).txt", "\(second.id).txt"])
    }

    /// Fixed after the rewrite (known bugs 2 and 3): a failed write returns no reference, tells the sync
    /// ledger nothing, and logs no path.
    func testH3_AFailedWriteReturnsNothingReportsNothingAndLogsNoPath() throws {
        let base = try folder("media")
        let media = SessionMediaStore(baseURL: base)
        // The chat's folder cannot be made because a file has its name.
        let blocker = base.appendingPathComponent("sid")
        try Data("in the way".utf8).write(to: blocker)
        var marks: [Mark] = []
        let tap = LogTap()
        defer { tap.stop() }
        let ref = media.save(data: Data("x".utf8), mimeType: "application/pdf", sessionId: "sid") { type, id, operation in
            marks.append(Mark(type: type, id: id, operation: operation))
        }
        XCTAssertNil(ref, "nothing was saved, so there is nothing to refer to")
        XCTAssertEqual(marks, [], "the sync ledger is not asked to upload a file that is not there")
        XCTAssertEqual(try Data(contentsOf: blocker), Data("in the way".utf8))
        let lines = tap.lines.filter { $0.contains("chat media file") }
        XCTAssertFalse(lines.isEmpty, "a line says the write failed")
        XCTAssertFalse(lines.contains { $0.contains(base.path) || $0.contains("/sid") }, "\(lines)")
    }

    /// Fixed after the rewrite (known bug 3): the file is written whole or not at all.
    func testH3_AWriteReplacesNothingHalfWay() throws {
        let base = try folder("media")
        let media = SessionMediaStore(baseURL: base)
        let data = Data(repeating: 7, count: 256 * 1024)
        let ref = try XCTUnwrap(media.save(data: data, mimeType: "image/png", sessionId: "sid") { _, _, _ in })
        XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent(ref.relativePath)), data)
        let left = try FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent("sid/attachments").path)
        XCTAssertEqual(left, ["\(ref.id).png"], "no temporary file is left beside it")
    }

    /// Fixed after the rewrite (known bug 4): a chat id or subfolder that would leave the chat's folder is refused.
    func testH3_AFolderOutsideTheChatIsRefused() throws {
        let base = try folder("media")
        let inner = base.appendingPathComponent("inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let media = SessionMediaStore(baseURL: inner)
        var marks = 0
        for (session, subdir) in [("..", "attachments"), ("a/..", "attachments"), ("", "attachments"), (".", "x"),
                                  ("sid", "../../escape"), ("sid", "/abs"), ("sid", "a/../../b"), ("sid", "")] {
            XCTAssertNil(media.save(data: Data([1]), mimeType: "image/png", sessionId: session, subdir: subdir) { _, _, _ in
                marks += 1
            }, "\(session) \(subdir)")
        }
        XCTAssertEqual(marks, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.path), ["inner"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inner.path), [])
    }

    // MARK: Hole 4 — fileExtension(for:)

    func testH4_ExtensionTable() {
        let table: [(String, String)] = [
            ("image/jpeg", "jpg"), ("image/png", "png"), ("image/gif", "gif"), ("image/webp", "webp"),
            ("application/pdf", "pdf"), ("text/plain", "txt"), ("text/html", "html"), ("application/json", "json"),
            ("Image/JPEG", "jpg"), ("TEXT/HTML", "html"), ("Application/Json", "json"),
        ]
        for (type, ext) in table {
            XCTAssertEqual(SessionMediaStore.fileExtension(for: type), ext, type)
        }
        let unknown = ["", "image/jpg", "image/heic", "image/svg+xml", "video/mp4", "audio/mpeg", "text/markdown",
                       "application/octet-stream", " image/png", "image/png ", "image/png; q=1",
                       "text/plain; charset=utf-8", "png", "jpg"]
        for type in unknown {
            XCTAssertEqual(SessionMediaStore.fileExtension(for: type), "bin", "\"\(type)\"")
        }
    }

    // MARK: Kept code around the media holes: removal and lookup

    func testMediaRemovalDeletesThreeFoldersOfThatChatAndNothingElse() throws {
        let base = try folder("media")
        let media = SessionMediaStore(baseURL: base)
        let fm = FileManager.default
        var saved: [MediaRef] = []
        for subdir in ["attachments", "browser", "images", "workspace", "attachments/nested"] {
            saved.append(try XCTUnwrap(media.save(data: Data([1]), mimeType: "image/png", sessionId: "sid", subdir: subdir) { _, _, _ in }))
        }
        let loose = base.appendingPathComponent("sid/note.txt")
        try Data("n".utf8).write(to: loose)
        let neighbour = try XCTUnwrap(media.save(data: Data([2]), mimeType: "image/png", sessionId: "other") { _, _, _ in })

        media.deleteAll(sessionId: "sid")

        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: base.appendingPathComponent("sid").path)), ["workspace", "note.txt"])
        XCTAssertTrue(fm.fileExists(atPath: base.appendingPathComponent(saved[3].relativePath).path))
        XCTAssertTrue(fm.fileExists(atPath: base.appendingPathComponent(neighbour.relativePath).path))

        // A chat with no folder, and a second removal, are both silent.
        media.deleteAll(sessionId: "sid")
        media.deleteAll(sessionId: "never-existed")
        XCTAssertFalse(fm.fileExists(atPath: base.appendingPathComponent("never-existed").path))
    }

    func testMediaLookupJoinsTheBaseAndTheStoredPathWithoutTouchingTheDisk() throws {
        let base = try folder("media")
        let resolve = SessionMediaStore(baseURL: base).fileURLResolver()
        let ref = MediaRef(id: "x", relativePath: "gone/attachments/x.png", mimeType: "image/png", originalFileName: nil)
        XCTAssertEqual(resolve(ref).path, base.appendingPathComponent("gone/attachments/x.png").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: base.appendingPathComponent("gone").path))
    }

    // MARK: Hole 5 — an assistant row's media part

    @MainActor
    func testH5_AnAssistantMediaPartBecomesAnEmptyTextBlockCarryingTheFilePath() {
        let resolver: (MediaRef) -> URL = { URL(fileURLWithPath: "/media-root/\($0.relativePath)") }
        func ref(_ path: String) -> MediaRef {
            MediaRef(id: path, relativePath: path, mimeType: "image/png", originalFileName: "n.png", linuxPath: "/var/senko/n.png")
        }
        func message(_ role: MessageRole, _ parts: [ContentPart]) -> RawMessage {
            RawMessage(id: UUID().uuidString, sessionId: "s", role: role, parts: parts,
                       createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        }

        let assistant = MessagePresentationMapper.chatMessage(
            from: message(.assistant, [.text("before"), .mediaRef(ref("s/images/a.png")), .mediaRef(ref("s/images/b.png")), .text("after")]),
            mediaResolver: resolver)
        XCTAssertEqual(assistant.blocks.map(\.kind), [.text, .text, .text, .text])
        XCTAssertEqual(assistant.blocks.map(\.content), ["before", "", "", "after"])
        XCTAssertEqual(assistant.blocks.map(\.imageFilePath),
                       [nil, "/media-root/s/images/a.png", "/media-root/s/images/b.png", nil])
        XCTAssertEqual(assistant.content, "before\nafter", "media adds nothing to the row's text")
        XCTAssertNil(assistant.blocks[1].toolUseId)
        XCTAssertTrue(assistant.attachments.isEmpty)

        let user = MessagePresentationMapper.chatMessage(
            from: message(.user, [.text("look"), .mediaRef(ref("s/attachments/c.png"))]), mediaResolver: resolver)
        XCTAssertTrue(user.blocks.isEmpty, "a user row ignores media parts")
        XCTAssertEqual(user.content, "look")
        XCTAssertTrue(user.attachments.isEmpty)
    }
}
