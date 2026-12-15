import CryptoKit
import Foundation
import XCTest

@testable import Senko

@MainActor enum OwnedShareBufferObservations {
    static func share(_ value: PendingShare?) -> Any {
        guard let value else { return NSNull() }
        return [
            "items": value.items.map { item in
                let kind: String
                switch item.kind {
                case .inlineText: kind = "inlineText"
                case .attachment: kind = "attachment"
                }
                return ["kind": kind, "value": item.value]
            }
        ] as [String: Any]
    }
    static func observe(_ row: [String: Any], clock: (([String: Any]) -> Void)? = nil) -> [String: Any] {
        let coordinator = ShareCoordinator()
        let queries = row["queries"] as! [[Any]]
        func snapshot(_ consumed: Any, time: [String: Any]) -> [String: Any] {
            [
                "buffer": share(coordinator.pendingShareBuffer), "version": coordinator.bufferVersion,
                "pending": coordinator.hasPendingShare, "held": coordinator.heldWhileLocked,
                "consumed": consumed, "time": time,
                "targets": queries.map {
                    coordinator.bufferTargets($0[0] as? String, draftId: $0[1] as? String)
                },
            ]
        }
        var states = [
            snapshot(NSNull(), time: ["hasTimestamp": coordinator.pendingShareBuffer?.timestamp != nil])
        ]
        for (index, operation) in (row["operations"] as! [[String: Any]]).enumerated() {
            let before = coordinator.pendingShareBuffer?.timestamp
            var consumed: PendingShare?
            let action = operation["op"] as! String
            let start = Date()
            switch action {
            case "store":
                let items = (operation["items"] as! [[String: String]]).map { item in
                    PendingShare.Item(
                        kind: item["kind"] == "attachment" ? .attachment : .inlineText, value: item["value"]!)
                }
                coordinator.storeBuffer(
                    PendingShare(
                        items: items,
                        timestamp: Date(timeIntervalSince1970: operation["timestamp"] as! Double)))
            case "target": coordinator.setBufferTarget(operation["value"] as! String)
            default: consumed = coordinator.consumeBuffer()
            }
            let end = Date()
            let observed =
                action == "consume" ? consumed?.timestamp : coordinator.pendingShareBuffer?.timestamp
            var time: [String: Any] = ["hasTimestamp": observed != nil, "sameAsBefore": observed == before]
            if action == "store" {
                time["equalsInput"] =
                    observed == Date(timeIntervalSince1970: operation["timestamp"] as! Double)
                time["withinCall"] = observed.map { $0 >= start && $0 <= end } ?? false
            }
            clock?([
                "operation": index, "start": start.timeIntervalSince1970, "end": end.timeIntervalSince1970,
                "before": before.map { $0.timeIntervalSince1970 } as Any? ?? NSNull(),
                "observed": observed.map { $0.timeIntervalSince1970 } as Any? ?? NSNull(),
            ])
            states.append(snapshot(share(consumed), time: time))
        }
        return ["states": states]
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
@MainActor final class FrozenShareBufferContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenShareBufferContracts.self).url(
                    forResource: "ShareBufferContracts", withExtension: "json")
            else {
                throw NSError(domain: "ShareBufferFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "0eff0636ba1b783990404d5bd5ec0ef73309aa02b99f5ad2ee11b94df5f029fe" else {
                throw NSError(domain: "ShareBufferFixture", code: 2)
            }
            let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            rows = value["cases"] as! [[String: Any]]
            index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
            expected = value["expected"] as! [String: [String: Any]]
            methods = value["methods"] as! [String: [String]]
        }
    }
    private static let corpus = Result { try Corpus() }

    static func verify(_ method: String?, file: StaticString = #filePath, line: UInt = #line) {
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
                XCTAssertEqual(names.count, 525, file: file, line: line)
                print(
                    "OWNED_SHARE_BUFFER_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)"
                )
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedShareBufferObservations.observe(input)
                let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes, "Frozen loop observation: \(name), locale \(language)",
                    file: file, line: line)
            }
        } catch {
            XCTFail("Loop fixture replay failed: \(error)", file: file, line: line)
        }
    }

}
