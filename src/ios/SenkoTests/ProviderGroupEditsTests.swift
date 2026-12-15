import XCTest
@testable import Senko

final class ProviderGroupEditsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 100)
    private let old = Date(timeIntervalSince1970: 10)
    private let supplied = Date(timeIntervalSince1970: 20)

    private func group(_ id: String, _ members: [String] = []) -> ModelGroup {
        ModelGroup(id: id, name: id, memberEntryIds: members)
    }

    func testAppendKeepsDuplicateIdentityAndExistingTombstone() throws {
        var input = ProviderConfig.empty
        input.modelGroups = [group("g", ["old"])]
        input.deletedModelGroups = [.init(id: "g", deletedAt: old)]
        let added = group("g", ["new"])
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.append(added), to: input))
        var expected = input
        expected.modelGroups.append(added)
        XCTAssertEqual(output, expected)
    }

    func testReplacementStampsMembershipChangesAndPreservesHistoricalRemovals() throws {
        var input = ProviderConfig.empty
        var prior = group("g", ["keep", "remove", "remove"])
        prior.addedMembers = ["keep": old, "remove": old, "ghost": old]
        prior.removedMembers = ["keep": old, "new": old, "historic": old]
        input.modelGroups = [prior]
        var edited = group("g", ["new", "keep", "new"])
        edited.addedMembers = ["keep": supplied, "new": supplied, "ghost": supplied]
        edited.removedMembers = ["remove": supplied, "historic": supplied, "extra": old]
        edited.strategy = .loadBalance
        edited.fallbackStrategy = .always
        edited.defaultThinkingLevel = .max
        edited.contextLimitTokens = 350_000
        edited.lastContextLimitTokens = 128_000
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.replace(edited), to: input, now: now))
        var expected = edited
        expected.addedMembers = ["new": now, "keep": supplied]
        expected.removedMembers = ["remove": now, "historic": supplied, "extra": old]
        XCTAssertEqual(output.modelGroups, [expected])
        XCTAssertEqual(input.modelGroups, [prior], "The input snapshot must remain intact")
    }

    func testUnchangedLegacyMembershipDoesNotInventTimestamps() throws {
        var input = ProviderConfig.empty
        input.modelGroups = [group("g", ["a", "b"])]
        var edited = group("g", ["b", "a", "b"])
        edited.name = "renamed"
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.replace(edited), to: input, now: now))
        XCTAssertEqual(output.modelGroups, [edited])
        XCTAssertNotNil(ProviderGroupEdits.applying(.replace(edited), to: output, now: now),
                        "An unchanged replacement still requests a write")
    }

    func testReplacementTargetsFirstDuplicateOnly() throws {
        var input = ProviderConfig.empty
        input.modelGroups = [group("g"), group("g", ["second"]), group("other")]
        var edited = group("g")
        edited.name = "edited"
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.replace(edited), to: input, now: now))
        XCTAssertEqual(output.modelGroups, [edited, input.modelGroups[1], input.modelGroups[2]])
        XCTAssertNil(ProviderGroupEdits.applying(.replace(group("missing")), to: input, now: now))
    }

    func testRequestedDuplicatesChooseLastAndOmittedDuplicatesKeepOrder() throws {
        var input = ProviderConfig.empty
        input.modelGroups = [group("a", ["first"]), group("b", ["first"]), group("a", ["last"]),
                             group("c"), group("b", ["last"])]
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.reorder(["missing", "a", "a"]), to: input))
        XCTAssertEqual(output.modelGroups, [input.modelGroups[2], input.modelGroups[1],
                                           input.modelGroups[3], input.modelGroups[4]])
        XCTAssertEqual(ProviderGroupEdits.applying(.reorder([]), to: input), input)
        XCTAssertEqual(ProviderGroupEdits.applying(.reorder(["missing"]), to: input), input)
    }

    func testDeletionClearsAllMatchingSelectionsAndPinsButRetainsSessionBindings() throws {
        var input = ProviderConfig.empty
        input.modelGroups = [group("g"), group("other"), group("g", ["duplicate"])]
        input.defaultPrimaryGroupId = "g"
        input.defaultSubGroupId = "g"
        input.voiceInputGroupId = "g"
        input.voiceOutputGroupId = "g"
        input.visionGroupId = "g"
        input.agentLoopGroupIds = ["g", "other", "g", "unknown"]
        input.agentLoopModelEntryIds = ["g", "model"]
        input.sessionBindings = ["chat": .init(sessionId: "chat", primarySource: .group(groupId: "g", resolvedEntryId: "model"))]
        input.deletedInstances = [.init(id: "g", deletedAt: old)]
        input.deletedModelEntries = [.init(id: "g", deletedAt: supplied)]
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.remove("g"), to: input, now: now))
        var expected = input
        expected.modelGroups = [input.modelGroups[1]]
        expected.defaultPrimaryGroupId = nil
        expected.defaultSubGroupId = nil
        expected.voiceInputGroupId = nil
        expected.voiceOutputGroupId = nil
        expected.visionGroupId = nil
        expected.agentLoopGroupIds = ["other", "unknown"]
        expected.deletedModelGroups = [.init(id: "g", deletedAt: now)]
        XCTAssertEqual(output, expected)
    }

    func testDeletionPreservesOtherAndMissingSelections() throws {
        var input = ProviderConfig.empty
        input.modelGroups = [group("g")]
        input.defaultPrimaryGroupId = "unavailable"
        input.defaultSubGroupId = "other"
        input.voiceInputGroupId = "other"
        input.voiceOutputGroupId = "unavailable"
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.remove("g"), to: input, now: now))
        var expected = input
        expected.modelGroups = []
        expected.deletedModelGroups = [.init(id: "g", deletedAt: now)]
        XCTAssertEqual(output, expected)
    }

    func testMissingAndRepeatedDeletionRefreshTombstoneAndUseLastDuplicate() throws {
        var input = ProviderConfig.empty
        input.deletedModelGroups = [.init(id: "other", deletedAt: supplied), .init(id: "g", deletedAt: old),
                                    .init(id: "other", deletedAt: old)]
        let output = try XCTUnwrap(ProviderGroupEdits.applying(.remove("g"), to: input, now: now))
        XCTAssertEqual(Set(output.deletedModelGroups), Set([.init(id: "g", deletedAt: now), .init(id: "other", deletedAt: old)]))
        let repeated = try XCTUnwrap(ProviderGroupEdits.applying(.remove("g"), to: output, now: supplied))
        XCTAssertEqual(Set(repeated.deletedModelGroups), Set([.init(id: "g", deletedAt: supplied), .init(id: "other", deletedAt: old)]))
        let emptyID = try XCTUnwrap(ProviderGroupEdits.applying(.remove(""), to: .empty, now: now))
        XCTAssertEqual(emptyID.deletedModelGroups, [.init(id: "", deletedAt: now)])
    }

    func testClockIsReadOnceOnlyForExistingReplacementAndDeletion() {
        var reads = 0
        func clock() -> Date { reads += 1; return now }
        var input = ProviderConfig.empty
        input.modelGroups = [group("g")]
        for edit in [ProviderGroupEdits.Edit.append(group("g")), .reorder([]), .replace(group("missing"))] {
            _ = ProviderGroupEdits.applying(edit, to: input, now: clock())
            XCTAssertEqual(reads, 0)
        }
        _ = ProviderGroupEdits.applying(.replace(group("g")), to: input, now: clock())
        XCTAssertEqual(reads, 1)
        _ = ProviderGroupEdits.applying(.remove("missing"), to: input, now: clock())
        XCTAssertEqual(reads, 2)
    }
}
