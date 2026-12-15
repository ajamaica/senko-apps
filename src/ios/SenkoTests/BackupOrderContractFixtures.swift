import CryptoKit
import Foundation
import XCTest

@testable import Senko

@MainActor final class OwnedBackupOrderObservation {
    let result: [String: Any]
    private var store: ProviderConfigStore?
    private let directory: URL

    init(_ row: [String: Any]) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "owned-backup-order-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        directory = root
        let file = root.appendingPathComponent("config.json")
        let keys = row["local"] as! [String]
        func id(_ value: String) -> String { "owned-backup-" + value }
        func label(_ value: String) -> String {
            switch value {
            case "unicode-composed": return "é"
            case "unicode-decomposed": return "e\u{301}"
            case "empty-label": return ""
            default: return "Owned " + value
            }
        }
        let instances = keys.map {
            ProviderInstance(
                id: id($0), label: label($0), providerType: .unsupported, credentialType: .apiKey,
                isEnabled: false, createdAt: Date(timeIntervalSince1970: 946_684_800))
        }
        let groups = keys.map { ModelGroup(id: id($0), name: label($0), memberEntryIds: []) }
        let initial = ProviderConfig(
            instances: instances, modelEntries: [], modelGroups: groups, defaultPrimaryGroupId: nil,
            defaultSubGroupId: nil, sessionBindings: [:])
        try JSONEncoder().encode(initial).write(to: file)
        let database = try ProviderConfigDB(url: root.appendingPathComponent("providers.sqlite"))
        let owned = ProviderConfigStore(fileURL: file, database: database)
        store = owned
        owned.publish(initial)
        let revision = owned.configRevision
        func snapshot() throws -> [String: Any] {
            [
                "config": try JSONSerialization.jsonObject(with: JSONEncoder().encode(owned.config)),
                "diskJSON": try JSONSerialization.jsonObject(with: Data(contentsOf: file)),
                "instanceIDs": owned.instances.map(\.id),
                "groupIDs": owned.config.modelGroups.map(\.id),
                "revisionDelta": owned.configRevision &- revision,
            ]
        }
        var states = [try snapshot()]
        for order in row["orders"] as! [[String]] {
            if row["kind"] as! String == "instances" {
                owned.reorderInstances(order.map(id))
            } else {
                owned.reorderGroups(order.map(id))
            }
            states.append(try snapshot())
        }
        result = ["states": states]
    }

    func finish() async throws {
        if let owned = store {
            await owned.persistence.waitForWrites()
            await owned.reloadFromDisk()
            await owned.persistence.waitForWrites()
        }
        store = nil
        try FileManager.default.removeItem(at: directory)
        guard !FileManager.default.fileExists(atPath: directory.path) else {
            throw NSError(domain: "OwnedBackupOrderCleanup", code: 1)
        }
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
@MainActor final class FrozenBackupOrderContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenBackupOrderContracts.self).url(
                    forResource: "BackupOrderContracts", withExtension: "json")
            else {
                throw NSError(domain: "BackupOrderFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "4a2900480caa643bfdb49817efcf962abc5a9e3f831549f7833a9ee301f3a368" else {
                throw NSError(domain: "BackupOrderFixture", code: 2)
            }
            let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            rows = value["cases"] as! [[String: Any]]
            index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
            expected = value["expected"] as! [String: [String: Any]]
            methods = value["methods"] as! [String: [String]]
        }
    }
    private static let corpus = Result { try Corpus() }

    static func verify(
        _ method: String?, testCase: XCTestCase, file: StaticString = #filePath, line: UInt = #line
    ) {
        do {
            let data = try corpus.get()
            let preferred = Locale.preferredLanguages.first ?? ""
            let language: String
            if preferred == "en" || preferred.hasPrefix("en-") {
                language = "en"
            } else if preferred == "zh-Hans" || preferred.hasPrefix("zh-Hans-") {
                language = "zh"
            } else {
                XCTFail("Unsupported fixture locale: \(preferred)", file: file, line: line)
                return
            }
            let names: [String]
            if let method {
                guard let assigned = data.methods[method], !assigned.isEmpty else {
                    XCTFail("Missing method assignment: \(method)", file: file, line: line)
                    return
                }
                names = assigned
            } else {
                names = data.rows.map { $0["name"] as! String }
                XCTAssertEqual(names.count, 82, file: file, line: line)
                print(
                    "OWNED_BACKUP_ORDER_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)"
                )
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let sample = try OwnedBackupOrderObservation(input)
                testCase.addTeardownBlock { try await sample.finish() }
                let observed = sample.result
                let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes,
                    "Frozen backup-order observation: \(name), locale \(language)", file: file, line: line)
            }
        } catch {
            XCTFail("Backup-order fixture replay failed: \(error)", file: file, line: line)
        }
    }

}
