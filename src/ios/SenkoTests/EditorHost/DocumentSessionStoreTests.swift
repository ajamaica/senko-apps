import SQLite3
import XCTest
@testable import Senko

/// `sessions.document_ref`: storage, lookup, sync and backup.
final class DocumentSessionStoreTests: XCTestCase {
    private var fx: ChatStoreFixture!

    override func setUp() async throws { fx = ChatStoreFixture() }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private let ref = DocumentRef(kind: "slides", id: "A1", name: "Q3")

    func testDocumentRefPersistsAndLooksUp() async throws {
        let store = fx.store
        let older = await store.createSession(modelId: "m")
        _ = await store.createSession(modelId: "m")
        fx.exec("UPDATE sessions SET updated_at = 100 WHERE id = '\(older.id)'")
        await store.reloadDatabase()
        await store.setSessionDocumentRef(ref, for: older.id)

        let found = await store.newestSession(for: DocumentRef(kind: "slides", id: "A1", name: "renamed"))
        XCTAssertEqual(found?.id, older.id)
        XCTAssertEqual(found?.documentRef?.name, "Q3")
        XCTAssertEqual(fx.scalar("SELECT updated_at FROM sessions WHERE id = '\(older.id)'"), "100.0",
                       "setDocumentRef must not touch updated_at")
        let none = await store.newestSession(for: DocumentRef(kind: "docs", id: "A1", name: "x"))
        XCTAssertNil(none, "kind is part of the identity")
        let listed = await store.listSessions().first { $0.id == older.id }
        XCTAssertEqual(listed?.documentRef, ref)

        await store.setSessionDocumentRef(nil, for: older.id)
        let cleared = await store.getSession(older.id)
        XCTAssertNil(cleared?.documentRef)
    }

    func testNewestWinsAmongSeveral() async throws {
        let store = fx.store
        let a = await store.createSession(modelId: "m")
        let b = await store.createSession(modelId: "m")
        fx.exec("UPDATE sessions SET updated_at = 10 WHERE id = '\(a.id)'")
        fx.exec("UPDATE sessions SET updated_at = 20 WHERE id = '\(b.id)'")
        await store.reloadDatabase()
        await store.setSessionDocumentRef(ref, for: a.id)
        await store.setSessionDocumentRef(ref, for: b.id)
        let found = await store.newestSession(for: ref)
        XCTAssertEqual(found?.id, b.id)
    }

    func testFreshAndMigratedDBHaveColumn() async throws {
        let fresh = fx.rows("PRAGMA table_info(sessions)").map { $0[1] ?? "" }
        XCTAssertTrue(fresh.contains("document_ref"), "\(fresh)")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("docref-old-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("senko.db").path, &raw), SQLITE_OK)
        let seed = ChatStoreSchemaMigrationTests.oldSchema + "INSERT INTO sessions VALUES ('s1', 'Old', 'm', 1, 2);"
        XCTAssertEqual(sqlite3_exec(raw, seed, nil, nil, nil), SQLITE_OK)
        sqlite3_close(raw)

        let old = ChatStoreFixture(root: root)
        let cols = old.rows("PRAGMA table_info(sessions)").map { $0[1] ?? "" }
        XCTAssertTrue(cols.contains("document_ref"), "\(cols)")
        let row = await old.store.getSession("s1")
        XCTAssertNil(row?.documentRef)
        await old.store.closeDatabase()
    }

    func testSyncRecordCarriesDocumentRef() async throws {
        var session = ChatSession(id: "s", title: "t", modelId: "m", createdAt: Date(timeIntervalSince1970: 1),
                                  updatedAt: Date(timeIntervalSince1970: 2))
        session.documentRef = ref
        let synced = SyncedSession.from(session, memoryEnabled: true, modelBinding: nil)
        XCTAssertEqual(synced.documentRef, ref.json)
        let portable = SyncedRecordTypes.session.buildPortable(synced)
        XCTAssertEqual(portable.string("documentRef"), ref.json)
        let inboundRef = await MainActor.run { ChatRecordHydrators.inboundSession(portable)?.session.documentRef }
        XCTAssertEqual(inboundRef, ref)

        session.documentRef = nil
        let bare = SyncedRecordTypes.session.buildPortable(SyncedSession.from(session, memoryEnabled: true, modelBinding: nil))
        let bareRef = await MainActor.run { ChatRecordHydrators.inboundSession(bare)?.session.documentRef }
        XCTAssertNil(bareRef)

        // Merging an inbound session writes the column; an older peer's record leaves it alone.
        var inbound = ChatSession(id: "r", title: "t", modelId: "m", createdAt: Date(timeIntervalSince1970: 1),
                                  updatedAt: Date(timeIntervalSince1970: 100))
        inbound.documentRef = ref
        await fx.store.mergeRemoteSession(inbound, fromDeviceId: "dev")
        XCTAssertEqual(fx.scalar("SELECT document_ref FROM sessions WHERE id = 'r'"), ref.json)
        inbound.documentRef = nil
        inbound.updatedAt = Date(timeIntervalSince1970: 200)
        await fx.store.mergeRemoteSession(inbound, fromDeviceId: "dev")
        XCTAssertEqual(fx.scalar("SELECT document_ref FROM sessions WHERE id = 'r'"), ref.json)
        let after = await fx.store.getSession("r")
        XCTAssertEqual(after?.documentRef, ref)
    }

    func testBackupRoundTrip() async throws {
        var session = ChatSession(id: "b1", title: "t", modelId: "m", createdAt: Date(timeIntervalSince1970: 1),
                                  updatedAt: Date(timeIntervalSince1970: 2))
        session.documentRef = ref
        let line = try BackupJSON.encode(BackupEnvelope(t: BackupRecordType.session.rawValue, v: 1,
            d: BackupSessionRecord(session: session, memoryEnabled: true, modelBinding: nil)))
        let envelope = try JSONDecoder().decode(BackupRawEnvelope.self, from: line)
        let decoded = try envelope.payload(BackupSessionRecord.self)
        XCTAssertEqual(decoded.session.documentRef, ref)
        XCTAssertEqual(decoded.session.documentRef?.name, "Q3")

        // A string value (the Android/flat shape) decodes too.
        let flat = try JSONDecoder().decode(BackupRawEnvelope.self, from: Data("""
            {"t":"SessionV2","v":1,"d":{"id":"b2","modelId":"m","documentRef":\(try jsonString(ref.json))}}
            """.utf8)).payload(BackupSessionRecord.self)
        XCTAssertEqual(flat.session.documentRef, ref)

        // Restoring writes the column.
        let outcome = await fx.store.restoreSession(decoded.session, memoryEnabled: true, modelBinding: nil)
        XCTAssertEqual(outcome, .inserted)
        let restored = await fx.store.getSession("b1")
        XCTAssertEqual(restored?.documentRef, ref)

        // A record without the key still decodes.
        let old = try JSONDecoder().decode(BackupRawEnvelope.self, from: Data("""
            {"t":"SessionV2","v":1,"d":{"id":"b3","modelId":"m"}}
            """.utf8)).payload(BackupSessionRecord.self)
        XCTAssertNil(old.session.documentRef)
    }

    func testJSONRoundTripsAwkwardName() {
        let r = DocumentRef(kind: "docs", id: "x", name: "A \"q\"\nB")
        XCTAssertEqual(DocumentRef(json: r.json)?.name, "A \"q\"\nB")
    }

    private func jsonString(_ s: String) throws -> String {
        String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
    }

    func testRowRules() {
        XCTAssertEqual(DocumentSessionRow.symbol(for: "sheets"), "tablecells")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "slides"), "rectangle.on.rectangle")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "docs"), "doc.text")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "photos"), "photo")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "videos"), "film")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "code"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(DocumentSessionRow.symbol(for: "mystery"), "doc")
        XCTAssertEqual(DocumentSessionRow.appName(for: "slides").key, "Slides")
        XCTAssertEqual(DocumentSessionRow.appName(for: "videos").key, "Videos")
        XCTAssertEqual(DocumentSessionRow.appName(for: "code").key, "Code (app name)")
        XCTAssertEqual(DocumentSessionRow.appName(for: "mystery").key, "Docs")
    }
}
