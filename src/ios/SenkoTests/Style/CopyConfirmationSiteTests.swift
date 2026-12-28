import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The screens whose Copy button confirms in place, hosted and activated as VoiceOver would.
@MainActor
final class CopyConfirmationSiteTests: XCTestCase {
    private let screen = ChatScreenHost()

    override func setUp() async throws {
        try await screen.waitForScene()
        UIPasteboard.general.items = []
    }

    override func tearDown() async throws {
        screen.tearDown()
    }

    private func host<V: View>(_ view: V, confirming seconds: TimeInterval = 30) -> UIWindow {
        screen.host(view.environment(\.senkoConfirmationDuration, seconds))
    }

    /// Runs the run loop in short steps until `done` or `limit` seconds pass.
    private func wait(_ window: UIWindow, upTo limit: TimeInterval = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(limit)
        while !done() && Date() < end { screen.settle(window, 0.05) }
    }

    private func waitForLabel(_ label: String, in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) {
        wait(window) { screen.node(label, in: window) != nil }
        XCTAssertNotNil(screen.node(label, in: window), "no element labelled \(label)", file: file, line: line)
    }

    private func copy(_ label: String, in window: UIWindow, file: StaticString = #filePath, line: UInt = #line) {
        waitForLabel(label, in: window, file: file, line: line)
        screen.activate(label, in: window, settle: 0.1, file: file, line: line)
        waitForLabel("Copied", in: window, file: file, line: line)
    }

    func testFullErrorSheetCopyConfirms() {
        let window = host(FullErrorSheet(text: "Request failed (500)"))
        copy("Copy", in: window)
        XCTAssertEqual(UIPasteboard.general.string, "Request failed (500)")
        XCTAssertNil(SenkoPassingNote.currentText)
        XCTAssertNotNil(screen.node("Close", in: window), "only Copy confirms")
    }

    func testTwoQuickCopiesConfirmOnce() throws {
        let duration: TimeInterval = 3
        let window = host(FullErrorSheet(text: "Request failed"), confirming: duration)
        let firstTap = Date()
        copy("Copy", in: window)
        XCTAssertEqual(UIPasteboard.general.string, "Request failed")
        UIPasteboard.general.items = []
        screen.settle(window, 1.8)
        let secondTap = Date()
        // Too close to the end of the first confirmation, the second tap would find "Copy" or rightly start another.
        try XCTSkipIf(secondTap.timeIntervalSince(firstTap) >= duration - 0.5, "the host is too slow to tap twice in time")
        screen.activate("Copied", in: window, settle: 0.05)
        XCTAssertEqual(UIPasteboard.general.string, "Request failed", "the second tap copies again")
        XCTAssertEqual(screen.nodes(in: window).filter { $0.label == "Copied" }.count, 1)
        wait(window, upTo: 15) { screen.node("Copy", in: window) != nil }
        XCTAssertNotNil(screen.node("Copy", in: window))
        XCTAssertLessThan(Date().timeIntervalSince(secondTap), duration - 0.5, "the second tap did not restart it")
    }

    func testScreenshotCopyConfirmsWithoutANotice() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let window = host(ChatScreenshotPreviewSheet(image: image))
        copy("Copy", in: window)
        XCTAssertTrue(UIPasteboard.general.hasImages)
        XCTAssertNil(SenkoPassingNote.currentText)
        XCTAssertFalse(screen.nodes(in: window).contains { $0.label == "Image copied" })
    }

    func testAFailedCopyDoesNotConfirm() {
        // An image with nothing in it: the pasteboard takes no image from it.
        let window = host(ChatScreenshotPreviewSheet(image: UIImage()))
        waitForLabel("Copy", in: window)
        screen.activate("Copy", in: window, settle: 1)
        XCTAssertFalse(UIPasteboard.general.hasImages)
        XCTAssertNil(screen.node("Copied", in: window))
        XCTAssertNil(screen.node("Image copied", in: window))
        XCTAssertNotNil(screen.node("Copy", in: window))
    }

    func testInviteLinkCopyConfirms() {
        let suite = "copy-confirmation-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = PeopleChatStore(service: PeopleChatFixture(), senko: nil, defaults: defaults, filesFolder: folder)
        let window = host(PeopleChatInviteSheet(chatID: PeopleChatFixture.tripID, store: store))
        copy("Copy link", in: window)
        XCTAssertEqual(UIPasteboard.general.url?.absoluteString, store.invite(for: PeopleChatFixture.tripID)?.url)
        XCTAssertNotNil(UIPasteboard.general.url)
        XCTAssertNil(SenkoPassingNote.currentText)
    }

    func testPublishedLinkCopyConfirms() async throws {
        let url = "https://trip-planner-abc234.apps.example"
        let trip = "/var/senko/workspace/trip"
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let server = PublishScriptedServer([
            .init("GET", "/v1/apps", json: ["apps": [Any](), "limit": 10, "terms_version": "2026-11",
                                            "terms_accepted": true, "can_publish": true]),
            .init("POST", "/v1/apps/deploy", body: ["app_id": NSNull(), "name": "Trip planner"], files: 5,
                  json: ["id": "11111111-1111-1111-1111-111111111111", "url": url, "status": "active"]),
        ])
        let model = PublishFromPreview(path: PublishFolder.parse(trip, cwd: "/"),
                                       environment: .forScreens(files: files, server: server,
                                                                links: PublishedAppLinks(file: nil),
                                                                ask: { _ in .accepted }),
                                       copy: { UIPasteboard.general.string = $0 }, open: { _ in })
        await model.publish()
        XCTAssertEqual(model.state, .done(url: url, updated: false))
        let window = host(PublishResultBar(model: model))
        copy("Copy link", in: window)
        XCTAssertEqual(UIPasteboard.general.string, url)
        // Past any timer of the bar's own: the confirmation's time (30 s here) is the only one.
        screen.settle(window, 2.5)
        XCTAssertNotNil(screen.node("Copied", in: window))
        XCTAssertNil(SenkoPassingNote.currentText)
        XCTAssertNotNil(screen.node("Open", in: window), "only Copy link confirms")
    }

    func testDeviceKeyCopyConfirmsInTheButton() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("copy-confirmation-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let model = BuildMachinesModel(store: BuildMachineStore(root: root), engine: StubMachineEngine(), ensureKey: {},
                                       comment: "senko-test", copy: { UIPasteboard.general.string = $0 })
        await model.load()
        let window = host(BuildMachineKeyView(model: model))
        copy("Copy", in: window)
        XCTAssertEqual(UIPasteboard.general.string, StubMachineEngine.openssh)
        XCTAssertEqual(screen.nodes(in: window).filter { $0.label == "Copied" }.count, 1)
        XCTAssertNil(screen.node("Copy", in: window))
    }
}
