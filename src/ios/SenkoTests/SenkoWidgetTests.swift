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

    // MARK: Artifacts widget

    @MainActor
    func testArtifactsWidgetShowsNothingBehindALock() {
        let pins = [SenkoArtifact(id: "https://example.com/game", title: "Game"),
                    SenkoArtifact(id: "https://example.com/private-chat/page", title: "Private")]
        let open = SenkoArtifactStore.widgetItems(pins, locked: [], appLockEnabled: false)
        XCTAssertEqual(open.map(\.title), ["Game", "Private"])
        XCTAssertEqual(open.first?.id, SenkoArtifactStore.widgetID("https://example.com/game"), "the id a tap's link carries")
        XCTAssertEqual(SenkoArtifactStore.widgetItems(pins, locked: ["private-chat"], appLockEnabled: false).map(\.title), ["Game"])
        XCTAssertTrue(SenkoArtifactStore.widgetItems(pins, locked: [], appLockEnabled: true).isEmpty)
    }


    /// A page as a 3x phone snapshots it: 1440 x 2565 pixels, red down to `band` and blue below.
    private func pageSnapshot(width: Int = 1440, height: Int = 2565, band: Int = 1440) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: band))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
    }

    /// Whether the pixel in the middle of the image's last row is red: the image ends inside the page's top band.
    private func endsInTopBand(_ image: CGImage) throws -> Bool {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        // Core Graphics counts rows from the bottom: the image's last row lands on the one pixel.
        context.draw(image, in: CGRect(x: -image.width / 2, y: 0, width: image.width, height: image.height))
        return pixel[0] > 200 && pixel[2] < 60
    }

    func testSavedPreviewIsTheTopOfThePageAtWidgetSize() throws {
        let side = SenkoArtifactWidgetStore.previewSide
        let data = try XCTUnwrap(SenkoArtifactWidgetStore.previewData(try pageSnapshot()))
        let saved = try XCTUnwrap(UIImage(data: data)?.cgImage)
        XCTAssertEqual(Double(saved.width), Double(side), accuracy: 1)
        XCTAssertEqual(saved.height, saved.width, "a tall page is kept as its top square")
        XCTAssertTrue(try endsInTopBand(saved))
    }

    /// A preview saved before previews had a size is still on disk at the snapshot's full size.
    func testWidgetReadsAnOversizedPreviewAtWidgetSize() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("SenkoWidgetTests-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        try pageSnapshot().write(to: file)
        let side = SenkoArtifactWidgetStore.previewSide
        let image = try XCTUnwrap(SenkoArtifactWidgetStore.previewImage(at: file))
        XCTAssertEqual(Double(image.width), Double(side), accuracy: 1)
        XCTAssertEqual(image.height, image.width)
        XCTAssertTrue(try endsInTopBand(image))
    }

    func testSmallOrWidePreviewKeepsItsShape() throws {
        let small = try XCTUnwrap(SenkoArtifactWidgetStore.previewData(try pageSnapshot(width: 300, height: 200, band: 200)))
        let kept = try XCTUnwrap(UIImage(data: small)?.cgImage)
        XCTAssertEqual([kept.width, kept.height], [300, 200], "a small preview is not enlarged")
        let wide = try XCTUnwrap(SenkoArtifactWidgetStore.previewData(try pageSnapshot(width: 2400, height: 1200, band: 1200)))
        let fitted = try XCTUnwrap(UIImage(data: wide)?.cgImage)
        XCTAssertEqual([fitted.width, fitted.height], [SenkoArtifactWidgetStore.previewSide, SenkoArtifactWidgetStore.previewSide / 2])
    }

    func testPreviewOfSomethingThatIsNotAnImageIsMissing() {
        XCTAssertNil(SenkoArtifactWidgetStore.previewData(Data("not an image".utf8)))
        XCTAssertNil(SenkoArtifactWidgetStore.previewImage(at: FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).jpg")))
    }
}
