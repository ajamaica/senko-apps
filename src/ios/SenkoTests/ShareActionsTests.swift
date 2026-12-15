import XCTest

@testable import Senko

/// The share sheet's rows: where "Open in Senko" sends an item, what "Save to Senko Files" leaves in
/// Files, and how "Ask Senko" stays a message of its own.
@MainActor
final class ShareActionsTests: XCTestCase {
    private let staging = URL(fileURLWithPath: "/staging", isDirectory: true)

    private func share(_ items: [PendingShare.Item], action: PendingShare.Action? = .open) -> PendingShare {
        PendingShare(items: items, timestamp: Date(), action: action)
    }

    private func destination(file name: String) -> ShareOpenRouter.Destination {
        ShareOpenRouter.destination(for: share([.init(kind: .attachment, value: name)]), directory: staging)
    }

    func testOneFileOpensInTheAppThatEditsIt() {
        for name in ["shared-1A2B3C4D_Budget.xlsx", "shared-1A2B3C4D_Report.docx", "shared-1A2B3C4D_Pitch.pptx"] {
            XCTAssertEqual(destination(file: name), .office(staging.appendingPathComponent(name)), name)
        }
        for name in ["shared-1A2B3C4D_Photo.HEIC", "shared-1A2B3C4D_Image.png"] {
            XCTAssertEqual(destination(file: name), .image(staging.appendingPathComponent(name)), name)
        }
        for name in ["shared-1A2B3C4D_Clip.mov", "shared-1A2B3C4D_Clip.mp4"] {
            XCTAssertEqual(destination(file: name), .video(staging.appendingPathComponent(name)), name)
        }
    }

    func testWhatNoEditorTakesGoesToAChat() {
        XCTAssertEqual(destination(file: "shared-1A2B3C4D_Contract.pdf"), .chat)
        XCTAssertEqual(destination(file: "shared-1A2B3C4D_notes"), .chat)
        let two = share([.init(kind: .attachment, value: "a.png"), .init(kind: .attachment, value: "b.png")])
        XCTAssertEqual(ShareOpenRouter.destination(for: two, directory: staging), .chat)
        XCTAssertEqual(ShareOpenRouter.destination(for: share([.init(kind: .attachment, value: "a.png")]), directory: nil), .chat)
    }

    func testOnlyAWebAddressOpensInTheBrowser() {
        func text(_ value: String) -> ShareOpenRouter.Destination {
            ShareOpenRouter.destination(for: share([.init(kind: .inlineText, value: value)]), directory: staging)
        }
        XCTAssertEqual(text(" https://example.com/a?b=1\n"), .web(URL(string: "https://example.com/a?b=1")!))
        XCTAssertEqual(text("HTTP://example.com"), .web(URL(string: "HTTP://example.com")!))
        XCTAssertEqual(text("Read https://example.com today"), .chat)
        XCTAssertEqual(text("file:///etc/hosts"), .chat)
        XCTAssertEqual(text("javascript:alert(1)"), .chat)
        XCTAssertEqual(text("senko://settings"), .chat)
        XCTAssertEqual(text("https://"), .chat)
    }

    func testOriginalNameDropsOnlyTheStagingPrefix() {
        XCTAssertEqual(ShareOpenRouter.originalName("shared-1A2B3C4D_Q3 Report.docx"), "Q3 Report.docx")
        XCTAssertEqual(ShareOpenRouter.originalName("shared-1A2B3C4D_shared-notes_v2.txt"), "shared-notes_v2.txt")
        XCTAssertEqual(ShareOpenRouter.originalName("shared-notes_v2.txt"), "shared-notes_v2.txt")
        XCTAssertEqual(ShareOpenRouter.originalName("shared-1A2B3C4D_"), "shared-1A2B3C4D_")
        XCTAssertEqual(ShareOpenRouter.originalName("Report.docx"), "Report.docx")
    }

    func testSavedFilesMoveIntoFilesUnderFreeNames() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("share-actions-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        let folder = root.appendingPathComponent("shared", isDirectory: true)
        for (batch, body) in [("one", "first"), ("two", "second")] {
            let directory = inbox.appendingPathComponent(batch, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(body.utf8).write(to: directory.appendingPathComponent("Report.pdf"))
        }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: folder.appendingPathComponent("Report.pdf"))

        XCTAssertEqual(SavedFilesInbox.drain(from: inbox, into: folder), 2)

        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Report.pdf"), encoding: .utf8), "mine")
        let arrived = try ["Report 2.pdf", "Report 3.pdf"].map { try String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
        XCTAssertEqual(Set(arrived), ["first", "second"])
        XCTAssertEqual(try files.contentsOfDirectory(atPath: inbox.path), [])
        XCTAssertEqual(SavedFilesInbox.drain(from: inbox, into: folder), 0)
    }

    func testAnImportedCopyIsRemovedAndNothingElse() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("share-actions-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let holding = root.appendingPathComponent("ShareOpen", isDirectory: true)
        let ours = holding.appendingPathComponent("one", isDirectory: true).appendingPathComponent("Clip.mov")
        let theirs = root.appendingPathComponent("Documents", isDirectory: true).appendingPathComponent("Clip.mov")
        for file in [ours, theirs] {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("clip".utf8).write(to: file)
        }

        ShareOpenRouter.discard(theirs, holding: holding)
        ShareOpenRouter.discard(holding.appendingPathComponent("stray.mov"), holding: holding)
        XCTAssertTrue(files.fileExists(atPath: theirs.path), "a file that isn't a shared copy stays")
        XCTAssertTrue(files.fileExists(atPath: ours.path))

        ShareOpenRouter.discard(ours, holding: holding)
        XCTAssertFalse(files.fileExists(atPath: ours.deletingLastPathComponent().path), "the copy goes with its folder")
        XCTAssertTrue(files.fileExists(atPath: holding.path))
    }

    func testAShareFromBeforeTheRowsStillDecodes() throws {
        let json = #"{"items":[{"kind":"inlineText","value":"hello"}],"timestamp":"2026-11-22T10:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let share = try decoder.decode(PendingShare.self, from: Data(json.utf8))
        XCTAssertNil(share.action)
        XCTAssertEqual(share.items, [.init(kind: .inlineText, value: "hello")])
    }

    func testAskSenkoNeverJoinsAnotherShare() {
        let coordinator = ShareCoordinator()
        let plain = PendingShare.Item(kind: .inlineText, value: "left in the composer")
        let question = PendingShare.Item(kind: .inlineText, value: "What is this?")
        coordinator.storeBuffer(share([plain], action: nil))
        coordinator.storeBuffer(share([question], action: .ask))
        XCTAssertEqual(coordinator.pendingShareBuffer?.items, [question])
        XCTAssertEqual(coordinator.pendingShareBuffer?.action, .ask)

        coordinator.storeBuffer(share([plain], action: nil))
        XCTAssertEqual(coordinator.pendingShareBuffer?.items, [plain])
        XCTAssertNil(coordinator.pendingShareBuffer?.action)
    }

    func testASharedVideoGetsTheFormatOfItsPicture() {
        XCTAssertEqual(VideosModel.preset(for: CGSize(width: 1920, height: 1080)), "landscape")
        // A phone's upright clip: stored on its side, so the transform gives a negative width.
        XCTAssertEqual(VideosModel.preset(for: CGSize(width: -1080, height: 1920)), "portrait")
        XCTAssertEqual(VideosModel.preset(for: CGSize(width: 1080, height: 1080)), "square")
        XCTAssertEqual(VideosModel.preset(for: .zero), "landscape")
    }
}
