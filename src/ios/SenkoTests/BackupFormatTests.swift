import XCTest
@testable import Senko

/// Wire-format rules: manifest tolerance, format acceptance, record shapes
/// from both platforms, JSONL sharding and package names.
final class BackupFormatTests: XCTestCase {
    private func manifest(_ json: String) throws -> BackupManifest {
        try BackupJSON.decode(BackupManifest.self, from: Data(json.utf8))
    }

    // MARK: - Manifest

    func testUnknownManifestFieldsAreIgnored() throws {
        let m = try manifest("""
        {"format":"senkobak/1","backup_id":"abc","device_name":"Pixel 6","future_field":{"nested":[1,2,3]},
         "categories":{"chats":{"entries":5,"bytes":99,"encrypted":true,"unknown_stat":"ignored"},
                       "from_the_future":{"entries":1,"bytes":2}}}
        """)
        XCTAssertEqual(m.backupId, "abc")
        XCTAssertEqual(m.deviceName, "Pixel 6")
        XCTAssertEqual(m.stat(.chats)?.entries, 5)
        XCTAssertEqual(m.stat(.chats)?.bytes, 99)
        XCTAssertEqual(m.knownCategories, [.chats], "a category this build doesn't know is not offered")
    }

    func testNearlyEmptyManifestTakesDefaults() throws {
        let m = try manifest(#"{"format":"senkobak/1"}"#)
        XCTAssertEqual(m.format, "senkobak/1")
        XCTAssertEqual(m.deviceName, "Unknown device")
        XCTAssertEqual(m.app.platform, "unknown")
        XCTAssertEqual(m.app.version, "?")
        XCTAssertTrue(m.categories.isEmpty)
        XCTAssertNil(m.encryption)
        XCTAssertNil(m.snapshotAt)
        XCTAssertNil(m.limits.maxFileBytes, "the default is unlimited, never a finite cap")
        XCTAssertEqual(m.limits.skippedFiles, 0)
        XCTAssertEqual(m.createdAt, Date(timeIntervalSince1970: 0))
        XCTAssertFalse(m.backupId.isEmpty)
        XCTAssertEqual(try manifest("{}").format, "senkobak/1")
    }

    func testKDFWithoutAlgOrSaltIsRefused() {
        XCTAssertThrowsError(try manifest("""
        {"format":"senkobak/1","encryption":{"scheme":"senkobak-enc/1","kdf":{"iterations":600000},"verifier":"x"}}
        """))
        XCTAssertThrowsError(try manifest("""
        {"format":"senkobak/1","encryption":{"scheme":"senkobak-enc/1","kdf":{"alg":"pbkdf2-hmac-sha256"},"verifier":"x"}}
        """))
    }

    func testKDFDefaultsIterationsAndAcceptsArgonFields() throws {
        let m = try manifest("""
        {"encryption":{"scheme":"senkobak-enc/1","kdf":{"alg":"pbkdf2-hmac-sha256","salt":"AAEC","m_kib":65536,"t":3,"p":1},"verifier":"v"}}
        """)
        XCTAssertEqual(m.encryption?.kdf.iterations, 600_000)
        XCTAssertEqual(m.encryption?.kdf.mKiB, 65536)
    }

    func testManifestRoundTripsThroughSnakeCaseKeys() throws {
        var m = BackupManifest()
        m.createdAt = Date(timeIntervalSince1970: 1_787_270_400)
        m.snapshotAt = Date(timeIntervalSince1970: 1_787_270_340)
        m.deviceName = "Pixel 6"
        m.backupId = "id-1"
        m.limits = .init(maxFileBytes: 1024, skippedFiles: 2, skippedBytes: 4096)
        m.categories = ["providers": .init(entries: 3, bytes: 12, encrypted: true, includesCredentials: true)]
        m.integrity = ["data/x.jsonl": "ab"]
        let text = String(decoding: try BackupJSON.encode(m, pretty: true), as: UTF8.self)
        for key in ["created_at", "snapshot_at", "device_name", "backup_id", "max_file_bytes", "skipped_files",
                    "skipped_bytes", "includes_credentials"] {
            XCTAssertTrue(text.contains("\"\(key)\""), key)
        }
        for key in ["createdAt", "deviceName", "backupId", "manifest_mac", "thinking_rules", "encryption"] {
            XCTAssertFalse(text.contains("\"\(key)\""), key)
        }
        XCTAssertTrue(text.contains("\"2026-08-21T00:00:00Z\""))
        XCTAssertTrue(text.contains("data/x.jsonl"), "slashes are not escaped")
        XCTAssertEqual(try manifest(text), m)
    }

    func testOldCategoryStatDecodesWithoutNewFields() throws {
        let stat = try BackupJSON.decode(BackupManifest.CategoryStat.self, from: Data(#"{"entries":569,"bytes":84400000,"encrypted":false}"#.utf8))
        XCTAssertEqual(stat.entries, 569)
        XCTAssertNil(stat.files)
        XCTAssertNil(stat.thinkingRules)
        let encoded = String(decoding: try BackupJSON.encode(BackupManifest.CategoryStat(entries: 8, bytes: 1, thinkingRules: 2)), as: UTF8.self)
        XCTAssertTrue(encoded.contains("\"thinking_rules\":2"))
    }

    // MARK: - Format strings

    func testFormatAcceptanceMatrix() {
        for accepted in ["senkobak/1", "senkobak/1.4", "senkobak/1.0.2", "minisbak/1", "minisbak/1.9"] {
            XCTAssertTrue(BackupFormat.accepts(accepted), accepted)
        }
        for refused in ["senkobak/2", "minisbak/0", "Senkobak/1", "SENKOBAK/1", "senkobak/", "senkobak/1.", "senkobak/x",
                        "senkobak/1.x", "foo/1", "", "senkobak", "senkobak/1/2", " senkobak/1", "senkobak/ 1", "senkobak/-1"] {
            XCTAssertFalse(BackupFormat.accepts(refused), refused)
        }
    }

    // MARK: - Dates

    func testDatesAreWholeSecondUTC() throws {
        let date = Date(timeIntervalSince1970: 1_787_270_400.75)
        XCTAssertEqual(BackupJSON.formatDate(date), "2026-08-21T00:00:00Z")
        XCTAssertEqual(BackupJSON.parseDate("2026-08-21T00:00:00Z"), Date(timeIntervalSince1970: 1_787_270_400))
        XCTAssertEqual(BackupJSON.parseDate("2026-08-21T00:00:00.500Z")?.timeIntervalSince1970, 1_787_270_400.5)
        XCTAssertEqual(BackupJSON.parseDate("1787270400000"), Date(timeIntervalSince1970: 1_787_270_400))
        XCTAssertNil(BackupJSON.parseDate("yesterday"))
    }

    func testEnvVarCreatedAtReadsIsoMillisAndMissing() throws {
        let decoded = try BackupJSON.decode([BackupEnvVarRecord].self, from: Data("""
        [{"id":"e1","key":"FOO","note":"","createdAt":"2026-08-21T00:00:00Z"},
         {"id":"e2","key":"BAR","createdAt":1787270400000},
         {"id":"e3","key":"BAZ"}]
        """.utf8))
        XCTAssertEqual(decoded.map(\.createdAt.timeIntervalSince1970), [1_787_270_400, 1_787_270_400, 0])
        let text = String(decoding: try BackupJSON.encode([decoded[0]]), as: UTF8.self)
        XCTAssertTrue(text.contains(#""createdAt":"2026-08-21T00:00:00Z""#))
    }

    // MARK: - Records

    private func envelope(_ line: String) throws -> BackupRawEnvelope {
        try JSONDecoder().decode(BackupRawEnvelope.self, from: Data(line.utf8))
    }

    func testIOSNestedSessionDecodes() throws {
        let record = try envelope("""
        {"t":"SessionV2","v":1,"d":{"memoryEnabled":false,"modelBinding":"g1","session":{"category":"support","createdAt":"2026-07-22T08:15:58Z","id":"0006B985","modelId":"claude-sonnet-5","title":"理想超充站充电流程","updatedAt":"2026-07-22T08:43:38Z"}}}
        """).payload(BackupSessionRecord.self)
        XCTAssertEqual(record.session.id, "0006B985")
        XCTAssertEqual(record.session.title, "理想超充站充电流程")
        XCTAssertEqual(record.session.modelId, "claude-sonnet-5")
        XCTAssertFalse(record.memoryEnabled)
        XCTAssertEqual(record.modelBinding, "g1")
        XCTAssertNil(record.session.remoteDeviceId, "restored rows are local")
    }

    func testAndroidFlatSessionDecodes() throws {
        let record = try envelope("""
        {"t":"SessionV2","v":1,"d":{"id":"A1","title":"local","modelId":"m","memoryEnabled":true,"createdAt":"2026-08-01T00:00:00Z","updatedAt":"2026-08-01T00:00:00Z","editCount":0,"thinkingOverride":null}}
        """).payload(BackupSessionRecord.self)
        XCTAssertEqual(record.session.id, "A1")
        XCTAssertEqual(record.session.title, "local")
        XCTAssertTrue(record.memoryEnabled)
    }

    func testSessionRecordWritesNestedShape() throws {
        let session = ChatSession(id: "s1", title: "t", modelId: "m", createdAt: Date(timeIntervalSince1970: 1),
                                  updatedAt: Date(timeIntervalSince1970: 2))
        let line = String(decoding: try BackupJSON.encode(BackupEnvelope(t: BackupRecordType.session.rawValue, v: 1,
            d: BackupSessionRecord(session: session, memoryEnabled: true, modelBinding: nil))), as: UTF8.self)
        XCTAssertTrue(line.hasPrefix(#"{"d":{"memoryEnabled":true,"session":{"#), line)
        XCTAssertTrue(line.contains(#""t":"SessionV2","v":1"#))
        XCTAssertFalse(line.contains("modelBinding"), "nil optionals are omitted")
    }

    func testMessageKeepsUnknownPartsAndDropsErrorInfo() throws {
        var message = RawMessage(id: "m1", sessionId: "s1", role: .assistant, parts: [.text("hi")],
                                 createdAt: Date(timeIntervalSince1970: 1_787_270_400))
        message.errorInfo = "device-local failure"
        message.sortOrder = 7
        message.modelId = "model-x"
        let written = String(decoding: try BackupJSON.encode(try BackupMessageRecord(message)), as: UTF8.self)
        XCTAssertFalse(written.contains("errorInfo"))
        XCTAssertTrue(written.contains(#""sortOrder":7"#))
        XCTAssertTrue(written.contains(#""modelId":"model-x""#))

        let decoded = try envelope("""
        {"t":"MessageV2","v":1,"d":{"createdAt":"2026-07-22T08:15:58Z","id":"E1","role":"user","sessionId":"S1","sortOrder":3,
         "parts":[{"type":"text","value":"hi"},{"type":"futurePart","value":{"x":1}}]}}
        """).payload(BackupMessageRecord.self)
        XCTAssertEqual(decoded.sortOrder, 3)
        XCTAssertEqual(decoded.streamInterruptCount, 0)
        let parts = String(decoding: try JSONEncoder().encode(decoded.parts), as: UTF8.self)
        XCTAssertTrue(parts.contains("futurePart"))
        XCTAssertTrue(parts.contains(#"{"x":1}"#))
    }

    func testFolderDescriptionFromEitherPlatform() throws {
        XCTAssertEqual(try BackupFolderCoding.decode(envelope(#"{"t":"FolderV2","v":1,"d":{"id":"F1","name":"Work","desc":"from iPhone"}}"#)).desc, "from iPhone")
        XCTAssertEqual(try BackupFolderCoding.decode(envelope(#"{"t":"FolderV2","v":1,"d":{"id":"F2","name":"Work","description":"from Pixel"}}"#)).desc, "from Pixel")
    }

    func testMarkerFromBeforeTheVersionFieldDecodes() throws {
        let marker = try BackupCompactMarkerCoding.decode(envelope("""
        {"t":"CompactMarkerV2","v":1,"d":{"id":"c1","sessionId":"s1","summary":"sum","firstKeptSortOrder":4,"compactedCount":3,"createdAt":"2026-07-22T08:15:58Z"}}
        """))
        XCTAssertEqual(marker.version, 1)
        XCTAssertEqual(marker.firstKeptSortOrder, 4)
        XCTAssertNil(marker.firstKeptMessageId)
    }

    func testThinkingRuleWireFormatIsCarriedByteForByte() throws {
        let opaque = #"{"z":1,  "a":[true,null], "nested":{"k":"v/w"}}"#
        let rule = BackupThinkingRuleRecord(id: "r1", instanceId: "i1", sortOrder: 2, scopeKind: "model", scopePattern: "gpt-*",
                                            wireFormatJson: opaque, echoField: nil, echoTiming: nil, label: "L",
                                            createdAt: Date(timeIntervalSince1970: 10), updatedAt: Date(timeIntervalSince1970: 20))
        let line = try BackupJSON.encode(BackupEnvelope(t: BackupRecordType.thinkingRule.rawValue, v: 1, d: rule))
        let back = try JSONDecoder().decode(BackupRawEnvelope.self, from: line).payload(BackupThinkingRuleRecord.self)
        XCTAssertEqual(back.wireFormatJson, opaque)
        XCTAssertEqual(back, rule)

        let fromRow = try XCTUnwrap(BackupThinkingRuleRecord(row: [
            "id": "r2", "instance_id": "i2", "sort_order": 1, "scope_kind": "all", "scope_pattern": "",
            "wire_format_json": opaque, "label": "x", "created_at": 5.0, "updated_at": 6.0,
        ]))
        XCTAssertNil(fromRow.scopePattern, "an empty optional string is carried as absent")
        XCTAssertEqual(fromRow.updatedAt, Date(timeIntervalSince1970: 6))
    }

    func testSkillMarkdownRebuildsFrontmatterOnlyWhenMissing() {
        var record = BackupSkillRecord(id: "s", name: "Trip: planner", description: "Plans", version: "2.0", isEnabled: true,
                                       installedAt: Date(), updatedAt: Date(), body: "Do things.", sourceURL: nil)
        XCTAssertTrue(record.skillMarkdown.hasPrefix("---\nname: \"Trip: planner\"\ndescription: Plans\nversion: 2.0\n---"))
        XCTAssertTrue(record.skillMarkdown.hasSuffix("Do things."))
        record.body = "---\nname: x\n---\nbody"
        XCTAssertEqual(record.skillMarkdown, record.body)
    }

    func testFileIndexEntriesAndCorruptLines() throws {
        let decoder = BackupJSON.decoder()
        let lines = [#"{"path":"a.txt","size":1,"sha256":"aa","category":"chats"}"#, "{ this is not json ",
                     #"{"path":"b.txt","size":2,"sha256":"bb","category":"chats","brand_new":true}"#]
        XCTAssertEqual(lines.compactMap { try? decoder.decode(BackupFileIndexEntry.self, from: Data($0.utf8)) }.count, 2)

        let tombstone = BackupFileIndexEntry.tombstone("shared/big.zip", size: 2_147_483_648, reason: .size, category: .sharedFiles)
        let text = String(decoding: try BackupJSON.encode(tombstone), as: UTF8.self)
        XCTAssertFalse(text.contains("sha256"))
        XCTAssertTrue(text.contains(#""skipped":"size""#))
        let directory = String(decoding: try BackupJSON.encode(BackupFileIndexEntry.directory("chats/s/empty", category: .chats)), as: UTF8.self)
        XCTAssertTrue(directory.contains(#""isDirectory":true"#), "camelCase on the wire")
    }

    // MARK: - JSONL

    func testJSONLShardsRollOverAndReadBackInOrder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = BackupJSONLWriter(directory: dir, base: "messages", shardCap: 120)
        for i in 0..<10 { try writer.write(.message, ["id": "message-id-\(i)"]) }
        try writer.close()
        XCTAssertEqual(writer.shardNames.first, "messages.jsonl")
        XCTAssertTrue(writer.shardNames.contains("messages-0002.jsonl"))
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: dir.path).reduce(Int64(0)) {
            $0 + Int64((try? Data(contentsOf: dir.appendingPathComponent($1)).count) ?? 0)
        }
        XCTAssertEqual(onDisk, writer.totalBytes)
        var ids: [String] = []
        _ = try BackupJSONLReader.envelopes(directory: dir, base: "messages") { envelope in
            if let id = envelope.d?["id"]?.stringValue { ids.append(id) }
        }
        XCTAssertEqual(ids, (0..<10).map { "message-id-\($0)" })

        let empty = BackupJSONLWriter(directory: dir, base: "voice_correction")
        try empty.close()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("voice_correction.jsonl").path))
    }

    // MARK: - Categories and names

    func testCategoryOrdersAndRawValues() {
        XCTAssertEqual(BackupCategory.allCases.map(\.rawValue).sorted(),
                       ["chats", "environment_variables", "mcp_servers", "memory", "providers", "shared_files", "skills", "voice_corrections"])
        XCTAssertEqual(BackupCategory.exportOrder, [.chats, .sharedFiles, .skills, .memory, .providers, .mcpServers, .environmentVariables, .voiceCorrections])
        XCTAssertEqual(BackupCategory.restoreOrder, [.chats, .sharedFiles, .skills, .memory, .providers, .environmentVariables, .mcpServers, .voiceCorrections])
        XCTAssertFalse(BackupCategory.backupable.contains(.voiceCorrections))
        XCTAssertEqual(BackupCategory.fromKey("voice_corrections"), .voiceCorrections)
        XCTAssertNil(BackupCategory.fromKey("something_from_the_future"))
    }

    func testMCPServerCount() {
        XCTAssertEqual(BackupExporter.mcpServerCount(Data(#"{"mcpServers":{"a":{"url":"https://a"},"b":{"command":"npx"}}}"#.utf8)), 2)
        XCTAssertEqual(BackupExporter.mcpServerCount(Data(#"{"mcpServers":{}}"#.utf8)), 0)
        XCTAssertEqual(BackupExporter.mcpServerCount(Data("{ not json".utf8)), 1)
        XCTAssertEqual(BackupExporter.mcpServerCount(Data(#"{"other":{}}"#.utf8)), 1)
    }

    func testPackageNameRules() {
        XCTAssertEqual(BackupPackageName.deviceToken("Arturo’s iPhone 17 Pro"), "Arturos-iPhone-17-Pro")
        XCTAssertEqual(BackupPackageName.deviceToken("  --Pixel  6!!  "), "Pixel-6")
        XCTAssertEqual(BackupPackageName.deviceToken("日本語"), "device")
        XCTAssertEqual(BackupPackageName.deviceToken("abcdefghijklmnopqrstuvw xyz"), "abcdefghijklmnopqrstuvw")
        XCTAssertLessThanOrEqual(BackupPackageName.deviceToken(String(repeating: "ab ", count: 20)).count, 24)
        XCTAssertFalse(BackupPackageName.deviceToken(String(repeating: "ab ", count: 20)).hasSuffix("-"))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = Date(timeIntervalSince1970: 1_787_270_400)
        let name = BackupPackageName.make(deviceName: "iPad", snapshotAt: date, backupId: "B1", encrypted: true, calendar: calendar)
        XCTAssertTrue(name.hasPrefix("iPad-20260821-"))
        XCTAssertTrue(name.hasSuffix("-encrypted.senkobak"))
        XCTAssertEqual(name, BackupPackageName.make(deviceName: "iPad", snapshotAt: date, backupId: "B1", encrypted: true, calendar: calendar),
                       "a resumed run reproduces its name")
        XCTAssertNotEqual(BackupPackageName.sortableId(snapshotAt: date, backupId: "A"), BackupPackageName.sortableId(snapshotAt: date, backupId: "B"))
        let ids = (0..<50).map { BackupPackageName.sortableId(snapshotAt: Date(timeIntervalSince1970: 1_700_000_000 + Double($0) * 3_600.5), backupId: "x") }
        XCTAssertEqual(ids, ids.sorted(), "ASCII order is chronological order")
        XCTAssertTrue(ids.allSatisfy { $0.count == 11 && !$0.contains(where: "ilou".contains) })
    }
}
