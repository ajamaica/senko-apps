import XCTest
@testable import Senko

final class SenkoWidgetTests: XCTestCase {
    func testPinsDeduplicateAndRespectLimitAndUnknownIDs() {
        XCTAssertEqual(SenkoHomeTask.pinned("chess,chess,missing,event,reminder,weather,files").map(\.id), ["chess", "event", "reminder", "weather"])
        XCTAssertTrue(SenkoHomeTask.pinned("").isEmpty)
    }
    @MainActor
    func testWidgetTaskRouteStagesDraftOnceAndRejectsUnknownTask() {
        let router = QuickActionRouter.shared
        let initial = router.newChatTrigger
        DeepLinkRouter.handle(url: URL(string: "senko://action/task?id=chess")!, shareCoordinator: .shared)
        XCTAssertEqual(router.newChatTrigger, initial + 1)
        XCTAssertTrue(router.consumeWidgetDraft()?.contains("chess") == true)
        XCTAssertNil(router.consumeWidgetDraft())
        DeepLinkRouter.handle(url: URL(string: "senko://action/task?id=missing")!, shareCoordinator: .shared)
        XCTAssertEqual(router.newChatTrigger, initial + 1)
    }
    func testCustomTasksSaveEditDeleteAndCap() throws {
        let suite = "SenkoCustomTasksTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let task = SenkoCustomTask(title: "  Plan my week  ", prompt: "Plan my week.", icon: "not-a-symbol")
        XCTAssertTrue(task.id.hasPrefix(SenkoCustomTask.idPrefix))
        XCTAssertEqual(task.title, "Plan my week")
        XCTAssertEqual(task.icon, SenkoCustomTask.icons[0])
        XCTAssertTrue(SenkoCustomTasks.save(task, in: defaults))
        var edited = task
        edited.title = "Plan my month"
        XCTAssertTrue(SenkoCustomTasks.save(edited, in: defaults))
        XCTAssertEqual(SenkoCustomTasks.load(from: defaults).map(\.title), ["Plan my month"])
        XCTAssertEqual(SenkoCustomTasks.load(from: defaults).first?.task.prompt, "Plan my week.")
        SenkoCustomTasks.delete(task.id, in: defaults)
        XCTAssertTrue(SenkoCustomTasks.load(from: defaults).isEmpty)
        for index in 0..<SenkoCustomTasks.limit {
            XCTAssertTrue(SenkoCustomTasks.save(SenkoCustomTask(title: "Task \(index)", prompt: "Do \(index)", icon: "star"), in: defaults))
        }
        XCTAssertFalse(SenkoCustomTasks.save(SenkoCustomTask(title: "One more", prompt: "Do more", icon: "star"), in: defaults))
        XCTAssertEqual(SenkoCustomTasks.load(from: defaults).count, SenkoCustomTasks.limit)
    }
    func testCustomTaskDecodingDropsInvalidEntries() throws {
        let entries = [["id": "custom-a", "title": "Kept", "prompt": "Go", "icon": "star"],
                       ["id": "event", "title": "Shadows a built-in", "prompt": "Go", "icon": "star"],
                       ["id": "custom-b", "title": "", "prompt": "Go", "icon": "star"]]
        let data = try JSONSerialization.data(withJSONObject: entries)
        XCTAssertEqual(SenkoCustomTasks.decode(data).map(\.id), ["custom-a"])
        XCTAssertTrue(SenkoCustomTasks.decode(Data("garbage".utf8)).isEmpty)
    }
    @MainActor
    func testNewChatClearsStaleTaskDraft() {
        QuickActionRouter.shared.openWidget(taskID: "event")
        QuickActionRouter.shared.openWidget()
        XCTAssertNil(QuickActionRouter.shared.consumeWidgetDraft())
    }
}
