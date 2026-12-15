import CryptoKit
import Foundation
import XCTest

@testable import Senko

@MainActor enum OwnedSessionBadgeObservations {
    static func name(_ state: SessionBadgeState) -> String {
        switch state {
        case .paused: return "paused"
        case .iCloudSyncing: return "iCloudSyncing"
        case .unread: return "unread"
        }
    }
    static func observe(_ row: [String: Any], recordClocks: ([String: Any]) -> Void = { _ in }) -> [String:
        Any]
    {
        let store = SessionBadgeStore.shared
        guard store.badgeStates.isEmpty && store.badgeTimestamps.isEmpty else {
            return ["precondition": "badge state and timestamps must be empty"]
        }
        let ids = ["a", "b", "c"].map { "owned-badge-" + $0 }
        func id(_ key: String) -> String { "owned-badge-" + key }
        func clearOwned() {
            for key in ids { store.clearAll(for: key) }
            // Reconciliation can retain an empty timestamp map after removing its last badge.
            // Give only owned residual entries a state so the public clear API removes the entry.
            for key in ids where store.badgeStates[key] != nil || store.badgeTimestamps[key] != nil {
                store.pushFront(.paused, for: key, restamp: false, source: .debugInject)
                store.clearAll(for: key)
            }
        }
        defer { clearOwned() }
        let base = Date()
        let seeds: [String: Date] = [
            "old": Date(timeIntervalSince1970: 946_684_800), "recent": base.addingTimeInterval(-10),
            "future": Date(timeIntervalSince1970: 2_051_222_400), "now": base,
        ]
        let seedKeys = ["old", "recent", "future", "now"]
        let states: [String: SessionBadgeState] = [
            "paused": .paused, "iCloudSyncing": .iCloudSyncing, "unread": .unread,
        ]
        let sources: [String: SessionBadgeStore.StampSource] = [
            "push": .push, "redetect": .redetect, "reconcile": .reconcile, "repair": .repair,
            "debugInject": .debugInject,
        ]
        var clocks: [[String: Any]] = []
        func snapshot(previous: [String: [SessionBadgeState: Date]], start: Date, end: Date) -> [String: Any]
        {
            let stamps = store.badgeTimestamps
            var predicates: [String: Any] = [:]
            var raw: [String: Any] = [:]
            for (session, values) in stamps {
                var fields: [String: Any] = [:]
                var rawFields: [String: Any] = [:]
                for (state, date) in values {
                    fields[name(state)] = [
                        "sameAsSeeds": seedKeys.filter { seeds[$0] == date },
                        "sameAsPrevious": previous[session]?[state] == date,
                        "withinCall": date >= start && date <= end,
                        "finite": date.timeIntervalSince1970.isFinite,
                    ]
                    rawFields[name(state)] = date.timeIntervalSince1970
                }
                predicates[session] = fields
                raw[session] = rawFields
            }
            clocks.append([
                "start": start.timeIntervalSince1970, "end": end.timeIntervalSince1970, "timestamps": raw,
            ])
            var fresh: [String: Any] = [:]
            for window in [0, 30, 3600] {
                fresh[String(window)] = store.freshCornerBadgeSessionIds(within: Double(window)).sorted()
            }
            return [
                "states": store.badgeStates.mapValues { $0.map { name($0) } },
                "top": Dictionary(
                    uniqueKeysWithValues: (ids + ["owned-badge-missing"]).map { key in
                        (key, store.topCornerBadge(for: key).map { name($0) } as Any? ?? NSNull())
                    }),
                "fresh": fresh, "timestamps": predicates,
            ]
        }
        var observations = [snapshot(previous: [:], start: base, end: base)]
        for operation in row["operations"] as! [[String: Any]] {
            let previous = store.badgeTimestamps
            let start = Date()
            switch operation["op"] as! String {
            case "debug":
                store.debugSetBadge(
                    states[operation["state"] as! String]!, for: id(operation["session"] as! String),
                    enteredAt: seeds[operation["time"] as! String]!)
            case "push":
                store.pushFront(
                    states[operation["state"] as! String]!, for: id(operation["session"] as! String),
                    restamp: operation["restamp"] as! Bool, source: sources[operation["source"] as! String]!)
            case "remove":
                store.remove(states[operation["state"] as! String]!, for: id(operation["session"] as! String))
            case "clear": store.clearAll(for: id(operation["session"] as! String))
            case "reconcile":
                let dates = Dictionary(
                    uniqueKeysWithValues: (operation["entries"] as! [String: String]).map {
                        (id($0.key), seeds[$0.value]!)
                    })
                store.reconcileInterruptedSessions(
                    Set((operation["interrupted"] as! [String]).map(id)), entryDates: dates,
                    trigger: "owned-probe")
            default:
                let dates = Dictionary(
                    uniqueKeysWithValues: (operation["entries"] as! [String: String]).map {
                        (id($0.key), seeds[$0.value]!)
                    })
                store.repairPollutedPausedStamps(entryDates: dates)
            }
            let end = Date()
            observations.append(snapshot(previous: previous, start: start, end: end))
        }
        clearOwned()
        recordClocks(["seeds": seeds.mapValues { $0.timeIntervalSince1970 }, "calls": clocks])
        return [
            "observations": observations,
            "cleanupEmpty": store.badgeStates.isEmpty && store.badgeTimestamps.isEmpty,
        ]
    }
}

/// Replays exact public observations frozen before the replacement tests were authored.
@MainActor final class FrozenSessionBadgeContracts: NSObject {
    private final class Corpus: @unchecked Sendable {
        let rows: [[String: Any]]
        let index: [String: [String: Any]]
        let expected: [String: [String: Any]]
        let methods: [String: [String]]

        init() throws {
            guard
                let url = Bundle(for: FrozenSessionBadgeContracts.self).url(
                    forResource: "SessionBadgeContracts", withExtension: "json")
            else {
                throw NSError(domain: "SessionBadgeFixture", code: 1)
            }
            let bytes = try Data(contentsOf: url)
            let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            guard digest == "c9c963128934815f9266683343608e28997c0fa674ce9b55dae46a70a24340b4" else {
                throw NSError(domain: "SessionBadgeFixture", code: 2)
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
                XCTAssertEqual(names.count, 330, file: file, line: line)
                print(
                    "OWNED_SESSION_BADGE_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)"
                )
            }
            // The rows replay on the app's shared store and need it empty. The test host keeps real badges there
            // (other suites leave them, and they persist on the simulator), so they are set aside and put back.
            let store = SessionBadgeStore.shared
            let hostStates = store.badgeStates
            let hostStamps = store.badgeTimestamps
            for id in Set(hostStates.keys).union(hostStamps.keys) {
                if store.badgeStates[id] == nil {
                    store.pushFront(.paused, for: id, restamp: false, source: .debugInject)
                }
                store.clearAll(for: id)
            }
            defer {
                for (id, queue) in hostStates {
                    for state in queue.reversed() {
                        store.debugSetBadge(state, for: id, enteredAt: hostStamps[id]?[state] ?? Date())
                    }
                }
            }
            for name in names {
                guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                    XCTFail("Missing frozen row: \(name)", file: file, line: line)
                    continue
                }
                let observed = OwnedSessionBadgeObservations.observe(input)
                let actualBytes = try JSONSerialization.data(withJSONObject: observed, options: [.sortedKeys])
                let expectedBytes = try JSONSerialization.data(
                    withJSONObject: expected, options: [.sortedKeys])
                XCTAssertEqual(
                    actualBytes, expectedBytes, "Frozen badge observation: \(name), locale \(language)",
                    file: file, line: line)
            }
        } catch {
            XCTFail("Badge fixture replay failed: \(error)", file: file, line: line)
        }
    }

}
