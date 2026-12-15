import XCTest
@testable import Senko

@MainActor
final class PublishFromPreviewTests: XCTestCase {
    private typealias Step = PublishScriptedServer.Step
    private let id = "11111111-1111-1111-1111-111111111111"
    private let url = "https://trip-planner-abc234.apps.example"
    private let trip = "/var/senko/workspace/trip"
    private var copied: [String] = []
    private var opened: [URL] = []

    private func listing(termsAccepted: Bool = true) -> [String: Any] {
        ["apps": [Any](), "limit": 10, "terms_version": "2026-11", "terms_accepted": termsAccepted, "can_publish": true]
    }

    private func model(_ files: PublishTestFiles, _ server: PublishScriptedServer, _ links: PublishedAppLinks,
                       folder: String? = "/var/senko/workspace/trip",
                       ask: @escaping @Sendable (PublishConsentRequest) async -> PublishConsentAnswer) -> PublishFromPreview {
        PublishFromPreview(path: folder.flatMap { PublishFolder.parse($0, cwd: "/") },
                           environment: .forScreens(files: files, server: server, links: links, ask: ask),
                           copy: { [weak self] in self?.copied.append($0) }, open: { [weak self] in self?.opened.append($0) })
    }

    func testFolderThatCannotBePublishedHidesTheItemAndPublishDoesNothing() async throws {
        let files = try PublishTestFiles()
        let server = PublishScriptedServer([])
        // A page directly in the workspace: its folder is the root itself.
        let preview = model(files, server, PublishedAppLinks(file: nil), folder: "/var/senko/workspace") { _ in .accepted }
        XCTAssertEqual(preview.state, .hidden)
        await preview.publish()
        XCTAssertEqual(preview.state, .hidden)
        XCTAssertEqual(server.requests.count, 0)
    }

    func testFirstPublishShowsTheSheetThenTheAddress() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing(termsAccepted: false)),
            Step("POST", "/v1/apps/terms", body: ["version": "2026-11"]),
            Step("POST", "/v1/apps/deploy", body: ["app_id": NSNull(), "name": "Trip planner"], files: 5, json: ["id": id, "url": url, "status": "active"]),
        ])
        let links = PublishedAppLinks(file: nil)
        let sheet = PublishAskRecorder(.accepted)
        let preview = model(files, server, links) { sheet.ask($0) }
        XCTAssertEqual(preview.state, .canPublish)
        XCTAssertFalse(preview.isPublished)

        await preview.publish()
        XCTAssertEqual(preview.state, .done(url: url, updated: false))
        XCTAssertEqual(sheet.asked.map(\.kind), [.publish])
        XCTAssertEqual(sheet.asked.first?.showsTerms, true)
        XCTAssertEqual(sheet.asked.first?.folder, trip)
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0)
        XCTAssertEqual(links.all(chat: "chat-1"), [trip: id])

        preview.copyLink()
        preview.openInBrowser()
        XCTAssertEqual(copied, [url])
        XCTAssertEqual(opened, [URL(string: url)!])
        preview.dismissResult()
        XCTAssertEqual(preview.state, .published(url: url))
        XCTAssertTrue(preview.isPublished)
    }

    func testCancelOnTheSheetGoesBackToPublishWithNothingSaid() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let server = PublishScriptedServer([Step("GET", "/v1/apps", json: listing())])
        let links = PublishedAppLinks(file: nil)
        let preview = model(files, server, links) { _ in .cancelled }
        await preview.publish()
        XCTAssertEqual(preview.state, .canPublish)
        XCTAssertEqual(server.unanswered, 0)
        XCTAssertEqual(links.all(chat: "chat-1"), [:])
    }

    func testUpdateOfAPublishedFolderShowsNoSheet() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let links = PublishedAppLinks(file: nil)
        links.set(id, chat: "chat-1", folder: trip, url: url)
        let server = PublishScriptedServer([Step("POST", "/v1/apps/deploy", body: ["app_id": id], json: ["id": id, "url": url, "status": "active"])])
        let sheet = PublishAskRecorder(.cancelled)
        let preview = model(files, server, links) { sheet.ask($0) }
        XCTAssertEqual(preview.state, .published(url: url))
        await preview.publish()
        XCTAssertEqual(preview.state, .done(url: url, updated: true), "An update says so")
        XCTAssertTrue(sheet.asked.isEmpty)
        XCTAssertEqual(server.problems, [])
    }

    func testSecondTapWhileOnePublishRunsDoesNothing() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing()),
            Step("POST", "/v1/apps/deploy", body: ["app_id": NSNull()], json: ["id": id, "url": url, "status": "active"]),
        ])
        let consent = PublishConsentCoordinator.forTests()
        let preview = model(files, server, PublishedAppLinks(file: nil)) { await consent.ask($0) }
        let first = Task { await preview.publish() }
        for _ in 0..<2_000 where consent.current == nil { try? await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertEqual(preview.state, .working)

        // The item is disabled while working; a tap that got through anyway changes nothing.
        await preview.publish()
        XCTAssertEqual(preview.state, .working)
        XCTAssertEqual(consent.waitingCount, 1)
        preview.dismissResult()
        XCTAssertEqual(preview.state, .working)

        if let request = consent.current { consent.answer(request.id, .accepted) }
        await first.value
        XCTAssertEqual(preview.state, .done(url: url, updated: false))
        XCTAssertEqual(server.problems, [])
        XCTAssertEqual(server.unanswered, 0, "One publish")
    }

    func testFailureShowsTheBackendsMessageAndPublishCanBeTriedAgain() async throws {
        let files = try PublishTestFiles()
        try files.place("plain", at: trip)
        let refusal: [String: Any] = ["error": ["code": "bad_import", "type": "senko_error", "message": "worker.js may import only from cloudflare:workers."]]
        let server = PublishScriptedServer([
            Step("GET", "/v1/apps", json: listing()),
            Step("POST", "/v1/apps/deploy", status: 400, json: refusal),
        ])
        let preview = model(files, server, PublishedAppLinks(file: nil)) { _ in .accepted }
        await preview.publish()
        XCTAssertEqual(preview.state, .failed(message: "worker.js may import only from cloudflare:workers."))
        preview.dismissResult()
        XCTAssertEqual(preview.state, .canPublish)
    }

    func testDeviceSideRefusalsGetTheirOwnWords() async throws {
        let files = try PublishTestFiles()
        try files.place("no-index", at: trip)
        let preview = model(files, PublishScriptedServer([]), PublishedAppLinks(file: nil)) { _ in .accepted }
        await preview.publish()
        XCTAssertEqual(preview.state, .failed(message: AppLocalized("This folder needs an index.html file.")))

        // Offline: not the sentence written for the agent.
        try files.place("plain", at: trip)
        let offline = model(files, PublishScriptedServer([Step("GET", "/v1/apps", status: 0, json: nil)]), PublishedAppLinks(file: nil)) { _ in .accepted }
        await offline.publish()
        XCTAssertEqual(offline.state, .failed(message: AppLocalized("Publishing is not available right now.")))
    }

    // MARK: Which folder a previewed file belongs to

    func testFolderOfAPreviewedFileIsFoundInTheChatsOwnFiles() throws {
        let chat = "publishtest-\(UUID().uuidString)"
        let home = AIChatViewModel.senkoPersistentBase.appendingPathComponent(chat)
        let workspace = home.appendingPathComponent("workspace")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let trip = workspace.appendingPathComponent("trip/web")
        try FileManager.default.createDirectory(at: trip, withIntermediateDirectories: true)
        for file in [workspace.appendingPathComponent("index.html"), trip.appendingPathComponent("index.html")] {
            try Data("<p>hi</p>".utf8).write(to: file)
        }
        let elsewhere = home.appendingPathComponent("memory")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data("<p>hi</p>".utf8).write(to: elsewhere.appendingPathComponent("index.html"))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("linked"), withDestinationURL: elsewhere)

        XCTAssertEqual(PublishRoots.folder(holding: trip.appendingPathComponent("index.html"), chat: chat)?.folder,
                       "/var/senko/workspace/trip/web")
        // Directly in the workspace: the folder would be the whole workspace.
        XCTAssertNil(PublishRoots.folder(holding: workspace.appendingPathComponent("index.html"), chat: chat))
        // Reached through a link, and outside the chat's publishable files.
        XCTAssertNil(PublishRoots.folder(holding: workspace.appendingPathComponent("linked/index.html"), chat: chat))
        XCTAssertNil(PublishRoots.folder(holding: elsewhere.appendingPathComponent("index.html"), chat: chat))
        // Another chat's files are not this chat's to publish.
        XCTAssertNil(PublishRoots.folder(holding: trip.appendingPathComponent("index.html"), chat: "someoneelse"))
        XCTAssertEqual(PublishFromPreview(fileURL: workspace.appendingPathComponent("index.html"), chat: chat).state, .hidden)
        XCTAssertEqual(PublishFromPreview(fileURL: trip.appendingPathComponent("index.html"), chat: chat).state, .canPublish)
        XCTAssertEqual(PublishFromPreview(fileURL: trip.appendingPathComponent("index.html"), chat: nil).state, .hidden)
    }

    func testAModelOnlySpeaksForPagesInItsOwnFolder() {
        let model = PublishFromPreview(fileURL: URL(fileURLWithPath: "/tmp/senko/app/index.html"), chat: "chat-1")
        XCTAssertTrue(model.isFor(page: "file:///tmp/senko/app/index.html"))
        XCTAssertTrue(model.isFor(page: "file:///tmp/senko/app/other.html?x=1#top"))
        // A link inside the app led somewhere else: a tap now must not publish this folder.
        XCTAssertFalse(model.isFor(page: "file:///tmp/senko/app/demo/index.html"))
        XCTAssertFalse(model.isFor(page: "file:///tmp/senko/other/index.html"))
        XCTAssertFalse(model.isFor(page: "https://example.com/"))
        XCTAssertFalse(model.isFor(page: "about:blank"))
        XCTAssertFalse(model.isFor(page: ""))
    }
}
