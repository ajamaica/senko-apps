import XCTest
@testable import Senko

/// Runs the cross-platform vectors in src/shared/bashism through the app's own
/// detector, so iOS and Android are held to the same expectations.
final class SharedBashismVectorsTests: XCTestCase {
    private struct Vector {
        let group: String
        let name: String
        let script: String
        let expected: Set<String>
    }

    // detect() stops early and returns partial hits once its time fuse burns,
    // which on a loaded simulator would look like a missing rule. A fuse this
    // large keeps the outcome about the rules, not the machine.
    private let fuseMs: Double = 60_000

    func testSharedVectorsMatchTheAppDetector() throws {
        XCTAssertFalse(BashismDetector.rulesByName.isEmpty, "bashism_rules.json did not load from the app bundle")

        let groups = try loadGroups()
        for group in ["sHits", "eHits", "compat"] {
            XCTAssertFalse(groups[group, default: []].isEmpty, "vector group \(group) is missing or empty")
        }

        for vector in groups.values.joined() {
            let label = "[\(vector.group)] \(vector.name): \(vector.script.debugDescription)"

            // A misspelled expectation would otherwise only ever show up as a
            // confusing set mismatch.
            for rule in vector.expected where BashismDetector.rulesByName[rule] == nil {
                XCTFail("\(label) expects unknown rule \(rule)")
            }

            let result = BashismDetector.detect(vector.script, fuseMs: fuseMs)
            let hit = Set(result.hits.map(\.ruleName))
            // The vectors file defines expect as the exact set of distinct rule names hit.
            XCTAssertEqual(hit, vector.expected, label)

            for each in result.hits where BashismDetector.rulesByName[each.ruleName]?.tier != each.tier {
                XCTFail("\(label) hit \(each.ruleName) reported tier \(each.tier.rawValue), not the rule's own tier")
            }

            switch vector.group {
            case "compat":
                // The compat group encodes syntax proven to run without bash.
                XCTAssertFalse(result.needsBash, "\(label) must not ask for bash")
            case "sHits":
                // Silent-tier rules are the ones that misbehave without an error.
                XCTAssertTrue(result.hasSilent, "\(label) must report a silent-tier hit")
            default:
                break
            }
        }
    }

    private func loadGroups() throws -> [String: [Vector]] {
        // The project copies the vectors into the app target (the test host),
        // next to the rules the detector reads.
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "bashism_test_vectors", withExtension: "json"),
            "bashism_test_vectors.json is not in the app bundle"
        )
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
            "bashism_test_vectors.json is not a JSON object"
        )

        var groups: [String: [Vector]] = [:]
        for (group, value) in object where !group.hasPrefix("_") && group != "schemaVersion" {
            let rows = try XCTUnwrap(value as? [[String: Any]], "vector group \(group) is not an array of objects")
            groups[group] = try rows.enumerated().map { index, row in
                let name = try XCTUnwrap(row["name"] as? String, "\(group)[\(index)] has no name")
                let script = try XCTUnwrap(row["script"] as? String, "\(group) \(name) has no script")
                let expected = try XCTUnwrap(row["expect"] as? [String], "\(group) \(name) has no expect list")
                return Vector(group: group, name: name, script: script, expected: Set(expected))
            }
        }
        return groups
    }
}
