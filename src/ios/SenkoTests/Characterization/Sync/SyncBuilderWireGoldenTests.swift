import CloudKit
import XCTest
@testable import Senko

/// Outbound goldens: local state → the hydrator's builder → the transport's
/// wire encoding, compared as the CKRecord a peer receives (record type, name,
/// zone, every key with its CloudKit value type). Plus the declared field list
/// of every registered record type, which is what decides known vs unknown
/// fields on every older and newer build (icloud-sync spec §3.4; scenario 1).
@MainActor
final class SyncBuilderWireGoldenTests: XCTestCase {
    typealias T = ICloudSharedZoneTransport
    private var sessions: [String] = []
    private var restoreFiles: [URL: Data?] = [:]
    private var snapshot: SyncDefaultsSnapshot!

    override func setUp() async throws {
        snapshot = SyncDefaultsSnapshot(keys: UploadPolicy.Category.allCases.map(\.defaultsKey)
                                        + ["cloudSync.v2.upload.maxFileSize", "cloudSync.v2.deviceName"])
        for c in UploadPolicy.Category.allCases { UploadPolicy.setEnabled(c, true) }
        SyncedTypesBootstrap.registerAll()
        await ChatStoreSyncHydrators.registerAll()
    }

    override func tearDown() async throws {
        for id in sessions {
            await ChatStore.shared.deleteSessionLocalOnly(id)
            try? FileManager.default.removeItem(at: CharDB.senkoBase.appendingPathComponent(id))
        }
        for (url, data) in restoreFiles {
            if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
        }
        snapshot.restore()
    }

    private func wire(_ type: String, _ id: String) async throws -> CKRecord {
        let built0 = await SyncCoreHydrators.shared.buildPortable(recordType: type, id: id)
        let p = try XCTUnwrap(built0, "\(type) built nil")
        let built = T.buildOutbound(SyncOutboundBatch(records: [p], deletes: []), cache: [:])
        return try XCTUnwrap(built.records.first)
    }

    private func where_(_ r: CKRecord) -> String { "\(r.recordType) \(r.recordID.recordName) @\(r.recordID.zoneID.zoneName)" }

    // MARK: - Registry

    func testRegisteredTypesAndDeclaredFields() {
        let r = SyncableTypeRegistry.shared
        var lines: [String] = []
        for t in r.allRecordTypes {
            let m = r.metadata(for: t)!
            let scope: String
            switch m.scope {
            case .global: scope = "global"
            case .perObject: scope = "perObject"
            case .perParent(let p): scope = "perParent(\(p))"
            }
            let fields = m.fieldKinds.map { "\($0.cloudKey):\($0.kind)\($0.isOptional ? "?" : "")" }.joined(separator: ", ")
            lines.append("\(t) | \(scope) | v\(m.version) | mcv=\(String(describing: m.minimumCompatibleVersion)) | \(fields)")
        }
        XCTAssertEqual(lines.count, 19)
        for (got, want) in zip(lines, Self.declaredFields) { XCTAssertEqual(got, want) }
        XCTAssertEqual(lines, Self.declaredFields)
    }

    static let declaredFields: [String] = [
        "CompactMarkerV2 | perParent(SessionV2) | v1 | mcv=nil | markerId:string, sessionId:string, summary:string, firstKeptSortOrder:int, compactedCount:int, createdAt:date, uiBoundarySortOrder:int?, boundaryMessageId:string?, firstKeptMessageId:string?, lastCompactedMessageId:string?, markerVersion:int",
        "EnvVarItem | global | v1 | mcv=nil | entryId:string, key:string, valueB64:string, note:string, createdAt:date, updatedAt:date",
        "EnvVarV2 | global | v1 | mcv=nil | envVarsJson:string, envSecretsJson:string, updatedAt:date",
        "FolderV2 | global | v1 | mcv=nil | folderId:string, name:string, icon:string?, color:string?, origin:string, sortIndex:int, pinnedAt:date?, desc:string?, createdAt:date, updatedAt:date",
        "MCPServerItem | global | v1 | mcv=nil | serverName:string, entryJson:string, createdAt:date, updatedAt:date",
        "MCPServersV2 | global | v1 | mcv=nil | serversJson:string, updatedAt:date",
        "MemoryDailyV2 | global | v1 | mcv=nil | dateKey:string, entriesJson:string, updatedAt:date",
        "MemoryGlobalV2 | global | v1 | mcv=nil | contentMarkdown:string, updatedAt:date",
        "MessageV2 | perParent(SessionV2) | v1 | mcv=nil | messageId:string, sessionId:string, role:string, partsJson:string, tokenUsageJson:string?, reasoningContent:string?, streamInterruptCount:int, sortOrder:int, createdAt:date, updatedAt:date, modelId:string?, modelDisplayName:string?, providerType:string?, providerInstanceId:string?",
        "ProviderConfigV2 | global | v1 | mcv=nil | configJson:string, secretsJson:string, updatedAt:date",
        "ProviderInstanceV3 | global | v1 | mcv=nil | label:string, providerType:string, credentialType:string?, customBaseURL:string?, appendV1Suffix:int, imageEndpointMode:string?, imageEndpointResolved:string?, isEnabled:int, sortOrder:int, secretBlob:string?, secretKind:string?, secretUpdatedAt:date?, createdAt:date, updatedAt:date, extrasJson:string?, customUserAgent:string?, azureMode:int",
        "ProviderModelEntryV3 | global | v1 | mcv=nil | providerInstanceId:string, baseModelJson:string, overridesJson:string?, isCustom:int, isHidden:int, userModifiedAt:date?, sortOrder:int, updatedAt:date, extrasJson:string?, legacyUuid:string?",
        "ProviderModelGroupV3 | global | v1 | mcv=nil | name:string, strategy:string, fallbackStrategy:string, defaultThinkingLevel:string?, contextLimitTokens:int?, contextLimitRemembered:int?, memberEntryIdsJson:string, sortOrder:int, updatedAt:date, extrasJson:string?, removedMembersJson:string?",
        "ProviderThinkingRuleV3 | global | v1 | mcv=nil | instanceId:string, sortOrder:int, scopeKind:string, scopePattern:string?, wireFormatJson:string, echoField:string?, echoTiming:string?, label:string, createdAt:date, updatedAt:date",
        "SessionFileV2 | perParent(SessionV2) | v1 | mcv=nil | sessionId:string, relativePath:string, fileSize:int, mimeType:string?, updatedAt:date",
        "SessionV2 | perObject | v1 | mcv=nil | sessionId:string, title:string?, category:string?, modelId:string, createdAt:date, updatedAt:date, memoryEnabled:int, modelBinding:string?, pinnedAt:date?, folderId:string?, documentRef:string?",
        "SkillV2 | global | v1 | mcv=nil | skillId:string, name:string, description:string, version:string, importSource:string, isEnabled:int, installedAt:date, updatedAt:date, bodyText:string?",
        "SoulV2 | global | v1 | mcv=nil | contentMarkdown:string, updatedAt:date",
        "SyncDeviceV2 | global | v1 | mcv=nil | deviceId:string, deviceName:string, lastSeen:date, osVersion:string, uploadTypes:string, appVersion:int"
    ]

    // MARK: - Chat types

    func testSessionGolden() async throws {
        let s = await ChatStore.shared.createSession(modelId: "model-x", title: "Hello")
        sessions.append(s.id)
        let r = try await wire("SessionV2", s.id)
        XCTAssertEqual(where_(r), "SessionV2 SessionV2:\(s.id) @senko-shared")
        XCTAssertEqual(CKWire.shape(r), ["createdAt=date", "memoryEnabled=int", "modelId=string", "sessionId=string", "syncSchemaVersion=int", "title=string", "updatedAt=date"], "optional nil fields are absent")
        XCTAssertEqual(r["sessionId"] as? String, s.id)
        XCTAssertEqual(r["title"] as? String, "Hello")
        XCTAssertEqual(r["modelId"] as? String, "model-x")
        XCTAssertEqual(r["memoryEnabled"] as? Int, 1)
    }

    func testMessageGolden() async throws {
        let s = await ChatStore.shared.createSession(modelId: "m")
        sessions.append(s.id)
        let mid = UUID().uuidString
        await ChatStore.shared.appendMessage(RawMessage(id: mid, sessionId: s.id, role: .user, parts: [.text("hi")],
                                                        createdAt: Date(timeIntervalSince1970: 1_700_000_000)))
        let r = try await wire("MessageV2", mid)
        XCTAssertEqual(where_(r), "MessageV2 MessageV2:\(mid) @senko-shared")
        XCTAssertEqual(CKWire.shape(r), ["createdAt=date", "messageId=string", "partsJson=string", "role=string", "sessionId=string", "sortOrder=int", "streamInterruptCount=int", "syncSchemaVersion=int", "updatedAt=date"], "optional nil fields are absent")
        XCTAssertEqual(r["role"] as? String, "user")
        XCTAssertEqual(r["updatedAt"] as? Date, Date(timeIntervalSince1970: 1_700_000_000), "falls back to createdAt")
    }

    func testFolderGolden() async throws {
        let f = await ChatStore.shared.createFolder(name: "Work", icon: nil, color: "ember", origin: "ai", desc: nil)
        defer { Task { await ChatStore.shared.applyRemoteFolderDeletion(id: f.id) } }
        let r = try await wire("FolderV2", f.id)
        XCTAssertEqual(where_(r), "FolderV2 FolderV2:\(f.id) @senko-shared")
        XCTAssertEqual(CKWire.shape(r), ["color=string", "createdAt=date", "folderId=string", "name=string", "origin=string", "sortIndex=int", "syncSchemaVersion=int", "updatedAt=date"], "optional nil fields are absent")
        XCTAssertEqual(r["origin"] as? String, "ai")
    }

    func testSessionFileGoldenAndCap() async throws {
        let s = await ChatStore.shared.createSession(modelId: "m")
        sessions.append(s.id)
        let dir = CharDB.senkoBase.appendingPathComponent("\(s.id)/workspace")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: dir.appendingPathComponent("Notes.MD"))
        let r = try await wire("SessionFileV2", "\(s.id):workspace/Notes.MD")
        XCTAssertEqual(where_(r), "SessionFileV2 SessionFileV2:\(s.id):workspace/Notes.MD @senko-shared")
        XCTAssertEqual(CKWire.shape(r), ["asset=asset", "asset_mime=string", "asset_size=int", "fileSize=int", "mimeType=string", "relativePath=string", "sessionId=string", "syncSchemaVersion=int", "updatedAt=date"], "optional nil fields are absent")
        XCTAssertEqual(r["asset_mime"] as? String, "text/plain")
        XCTAssertEqual(r["asset_size"] as? Int, 5)
        XCTAssertEqual(r["fileSize"] as? Int, 5)

        UploadPolicy.maxFileSizeBytes = 4
        let none = await SyncCoreHydrators.shared.buildPortable(recordType: "SessionFileV2", id: "\(s.id):workspace/Notes.MD")
        XCTAssertNil(none, "over the cap → nil (the ledger row is then cleared)")
        let bad = await SyncCoreHydrators.shared.buildPortable(recordType: "SessionFileV2", id: "nocolon")
        XCTAssertNil(bad)
    }

    func testDeviceGolden() async throws {
        UploadPolicy.customDeviceName = "Char Phone"
        UploadPolicy.setEnabled(.memory, false)
        let r = try await wire("SyncDeviceV2", DeviceIdentity.deviceId)
        XCTAssertEqual(where_(r), "SyncDeviceV2 SyncDeviceV2:\(DeviceIdentity.deviceId) @senko-devices")
        XCTAssertEqual(CKWire.shape(r), ["appVersion=int", "deviceId=string", "deviceName=string", "lastSeen=date", "osVersion=string", "syncSchemaVersion=int", "uploadTypes=string"], "optional nil fields are absent")
        XCTAssertEqual(r["deviceName"] as? String, "Char Phone")
        XCTAssertEqual(r["uploadTypes"] as? String, "chatSessions,sessionFiles,skills,providers,envVars,mcpServers,soul",
                       "R6 (S5): the two new categories are appended last")
        let other = await SyncCoreHydrators.shared.buildPortable(recordType: "SyncDeviceV2", id: "someone-else")
        XCTAssertNil(other, "only this device's record is built")
    }

    private func memory(_ name: String, _ text: String?) throws -> URL {
        let url = AIChatViewModel.senkoMemoryPersistentDir.appendingPathComponent(name)
        if restoreFiles.index(forKey: url) == nil { restoreFiles[url] = try? Data(contentsOf: url) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let text { try text.write(to: url, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testMemoryGoldens() async throws {
        let g = try memory("GLOBAL.md", "remember")
        let mtime = Date(timeIntervalSince1970: 1_700_000_100)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: g.path)
        let r = try await wire("MemoryGlobalV2", "memory-global")
        XCTAssertEqual(where_(r), "MemoryGlobalV2 MemoryGlobalV2:memory-global @senko-shared")
        XCTAssertEqual(CKWire.shape(r), ["contentMarkdown=string", "syncSchemaVersion=int", "updatedAt=date"])
        XCTAssertEqual(r["updatedAt"] as? Date, mtime)
        _ = try memory("GLOBAL.md", "  \n ")
        let blank = await SyncCoreHydrators.shared.buildPortable(recordType: "MemoryGlobalV2", id: "memory-global")
        XCTAssertNil(blank)

        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: Date())
        _ = try memory("\(today).md", "<!-- \(today) 09:00:00 -->\nfirst\n\n<!-- \(today) 10:00:00 -->\nsecond\n")
        let d = try await wire("MemoryDailyV2", today)
        XCTAssertEqual(CKWire.shape(d), ["dateKey=string", "entriesJson=string", "syncSchemaVersion=int", "updatedAt=date"])
        let entries = (d["entriesJson"] as? String).flatMap { CharJSON.any($0) } as? [[String: String]]
        XCTAssertEqual(entries, [["timestamp": "\(today) 09:00:00", "content": "first"],
                                 ["timestamp": "\(today) 10:00:00", "content": "second"]],
                       "file order; JSON key order is not fixed")
        let old = fmt.string(from: Date().addingTimeInterval(-40 * 86_400))
        _ = try memory("\(old).md", "<!-- \(old) 09:00:00 -->\nx\n")
        let tooOld = await SyncCoreHydrators.shared.buildPortable(recordType: "MemoryDailyV2", id: old)
        XCTAssertNil(tooOld, "older than 30 days")
        _ = try memory("\(today).md", "no markers here")
        let noEntries = await SyncCoreHydrators.shared.buildPortable(recordType: "MemoryDailyV2", id: today)
        XCTAssertNil(noEntries)
    }
}
