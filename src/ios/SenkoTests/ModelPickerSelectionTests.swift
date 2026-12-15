import XCTest
@testable import Senko

/// The chat model picker's selection rules: a new chat (bound to the default
/// group) and a chat bound to another group must both show a check, which the
/// inherited picker did not.
final class ModelPickerSelectionTests: XCTestCase {
    func testNewChatOnTheDefaultGroupListsOnlyRecommended() {
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: "senko", defaultGroupId: "senko"), ["senko"])
    }

    func testAChatOnAnotherGroupListsItAfterRecommended() {
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: "work", defaultGroupId: "senko"), ["senko", "work"])
    }

    func testADirectlyBoundChatListsRecommendedOnly() {
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: nil, defaultGroupId: "senko"), ["senko"])
        XCTAssertEqual(ModelPickerSelection.chatGroupIds(currentGroupId: nil, defaultGroupId: nil), [])
    }

    func testADirectModelIsSelectedAndAGroupsRoutedModelIsOnlyInUse() {
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m1", currentEntryId: "m1", currentGroupId: nil), .selected)
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m1", currentEntryId: "m1", currentGroupId: "senko"), .inUse)
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m2", currentEntryId: "m1", currentGroupId: nil), .none)
        XCTAssertEqual(ModelPickerSelection.entryState(entryId: "m2", currentEntryId: nil, currentGroupId: "senko"), .none)
    }
}
