import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Chat spec D.18 scenario 27 and the M1 window and notice rules.
@MainActor
final class ChatScreenshotSheetTests: XCTestCase {
    private var directory: URL!
    private var pasteboard: UIPasteboard!

    private let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
        UIColor.orange.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ChatScreenshotSheetTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        pasteboard = UIPasteboard.withUniqueName()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        UIPasteboard.remove(withName: pasteboard.name)
    }

    private func makeActions(saver: PhotoSaveQueue = PhotoSaveQueue { _, finish in finish(nil) },
                             noticeHold: Duration = ChatScreenshotActions.noticeHold) -> ChatScreenshotActions {
        ChatScreenshotActions(image: image, pasteboard: pasteboard, temporaryDirectory: directory, saver: saver,
                              noticeHold: noticeHold)
    }

    private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return XCTFail("timed out waiting") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func plantFile(_ name: String, age: TimeInterval) throws -> URL {
        let file = directory.appendingPathComponent(name)
        try Data("x".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        return file
    }

    private func screenshotFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("screenshot_") && $0.pathExtension == "png" }
    }

    // MARK: Identity

    func testEveryPreviewHasItsOwnIdentity() {
        XCTAssertNotEqual(ChatScreenshotPreview(image: image).id, ChatScreenshotPreview(image: image).id)
    }

    // MARK: Copy

    func testCopyIsImmediateAndThePNGFollows() async throws {
        let actions = makeActions()
        actions.copy()
        XCTAssertTrue(pasteboard.hasImages, "on the pasteboard before any await")
        XCTAssertNil(actions.notice, "the button confirms, not a notice")
        let copied = pasteboard.changeCount
        try await waitUntil { self.pasteboard.changeCount != copied }
        XCTAssertEqual(pasteboard.numberOfItems, 1, "the PNG joins the copied item")
        XCTAssertEqual(pasteboard.images?.count, 1, "paste must find one image")
        XCTAssertNotNil(pasteboard.data(forPasteboardType: "public.png").flatMap(UIImage.init(data:)))
    }

    func testALaterCopyIsNotJoinedByTheEarlierPNG() async throws {
        let actions = makeActions()
        actions.copy()
        pasteboard.string = "copied afterwards"
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(pasteboard.numberOfItems, 1)
        XCTAssertEqual(pasteboard.string, "copied afterwards")
    }

    // MARK: Share files

    func testShareWritesAPNGAndSweepsOnlyOldScreenshots() throws {
        let old = try plantFile("screenshot_old.png", age: 25 * 3600)
        let recent = try plantFile("screenshot_recent.png", age: 23 * 3600)
        let other = try plantFile("other_old.png", age: 25 * 3600)

        let file = try XCTUnwrap(ChatScreenshotFiles.writeShareFile(image, in: directory, now: Date()))

        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        XCTAssertTrue(file.lastPathComponent.hasPrefix("screenshot_"))
        XCTAssertEqual(file.pathExtension, "png")
        XCTAssertNotNil(UIImage(contentsOfFile: file.path))
        let uuid = file.deletingPathExtension().lastPathComponent.dropFirst("screenshot_".count)
        XCTAssertNotNil(UUID(uuidString: String(uuid)))
    }

    func testShareFailureWritesNothing() {
        let missing = directory.appendingPathComponent("missing", isDirectory: true)
        XCTAssertNil(ChatScreenshotFiles.writeShareFile(image, in: missing, now: Date()))
    }

    // MARK: Share presentation (bug 6)

    private func window(in scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        return window
    }

    func testShareOpensInTheSheetsOwnWindow() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let own = window(in: scene)
        let other = window(in: scene)
        defer { own.isHidden = true; other.isHidden = true }

        let actions = makeActions()
        await actions.share(from: { own })?.value

        try await waitUntil(timeout: 8) { own.rootViewController?.presentedViewController != nil }
        XCTAssertTrue(own.rootViewController?.presentedViewController is UIActivityViewController)
        XCTAssertNil(other.rootViewController?.presentedViewController)
        XCTAssertFalse(actions.isPreparingShare)
        own.rootViewController?.dismiss(animated: false)
        XCTAssertEqual(try screenshotFiles().count, 1, "the file stays after the share")
    }

    func testTheTopControllerIsOnTheWindowsOwnStack() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let sheetWindow = window(in: scene)
        defer { sheetWindow.isHidden = true }
        let sheet = UIViewController()
        sheetWindow.rootViewController?.present(sheet, animated: false)
        XCTAssertTrue(ChatScreenshotFiles.topController(in: sheetWindow) === sheet)
        XCTAssertNil(ChatScreenshotFiles.topController(in: nil))
        sheetWindow.rootViewController?.dismiss(animated: false)
    }

    func testAClosedSheetOpensNothing() async throws {
        let actions = makeActions()
        await actions.share(from: { nil })?.value
        XCTAssertFalse(actions.isPreparingShare)
    }

    func testClosingTheSheetDuringPreparationOpensNothing() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let own = window(in: scene)
        defer { own.isHidden = true }

        let actions = makeActions()
        let share = actions.share(from: { own })
        actions.cancelShare()
        await share?.value

        XCTAssertNil(own.rootViewController?.presentedViewController)
        XCTAssertFalse(actions.isPreparingShare)
    }

    func testASecondShareWaitsForTheFirst() {
        let actions = makeActions()
        XCTAssertNotNil(actions.share(from: { nil }))
        XCTAssertNil(actions.share(from: { nil }))
    }

    // MARK: Save

    func testSavesRunOneAtATimeInOrder() {
        var writing: [(image: UIImage, finish: PhotoSaveQueue.Finish)] = []
        var order: [Int] = []
        let queue = PhotoSaveQueue { image, finish in writing.append((image, finish)) }
        let second = UIImage()

        queue.save(image) { _ in order.append(1) }
        queue.save(second) { _ in order.append(2) }
        XCTAssertEqual(writing.count, 1, "the second waits")
        XCTAssertTrue(writing[0].image === image)

        writing[0].finish(nil)
        XCTAssertEqual(order, [1])
        XCTAssertEqual(writing.count, 2)
        XCTAssertTrue(writing[1].image === second)

        writing[1].finish(URLError(.cancelled))
        XCTAssertEqual(order, [1, 2])
    }

    func testSaveOutcomesReachTheNotice() {
        let actions = makeActions()
        actions.save()
        XCTAssertEqual(actions.notice, AppLocalized("Added to Photos"))

        let failing = makeActions(saver: PhotoSaveQueue { _, finish in finish(URLError(.cannotWriteToFile)) })
        failing.save()
        XCTAssertEqual(failing.notice?.contains(URLError(.cannotWriteToFile).localizedDescription), true)
    }

    // MARK: Notice (bug 9)

    func testTheHoldMatchesTheSpec() {
        XCTAssertEqual(ChatScreenshotActions.noticeHold, .milliseconds(1600))
    }

    func testANoticeHidesAfterItsHold() async throws {
        let actions = makeActions(noticeHold: .milliseconds(100))
        actions.show(notice: "one")
        XCTAssertEqual(actions.notice, "one")
        try await waitUntil { actions.notice == nil }
    }

    func testALaterNoticeRestartsTheHide() async throws {
        let actions = makeActions(noticeHold: .milliseconds(500))
        actions.show(notice: "one")
        try await Task.sleep(for: .milliseconds(400))
        actions.show(notice: "two")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(actions.notice, "two", "the first notice's timer has passed and must not clear this one")
        try await waitUntil { actions.notice == nil }
    }

    // MARK: Sheet

    func testTheSheetRenders() {
        let host = UIHostingController(rootView: ChatScreenshotPreviewSheet(image: image))
        host.view.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        host.view.layoutIfNeeded()
        XCTAssertGreaterThan(host.sizeThatFits(in: CGSize(width: 390, height: 700)).height, 0)
    }
}
