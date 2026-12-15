import Combine
import Foundation
import XCTest
@testable import Senko

/// What the host does with a `senko-open` record a guest program printed. The
/// script is not the boundary (any guest process can print a record), so the
/// host refuses records it should not act on.
@MainActor
final class SenkoOpenRecordTests: XCTestCase {
    override func setUp() async throws {
        SenkoOpenURLBroker.shared.consume()
        SenkoOpenURLBroker.shared.resetRecordLimits()  // one record page opens per window
    }
    override func tearDown() async throws { SenkoOpenURLBroker.shared.consume() }

    /// The terminal hands a record to the broker on the main actor, a moment later.
    private func offeredByTerminal(_ payload: String) async -> URL? {
        SenkoOpenURLBroker.shared.consume()
        let emulator = TerminalEmulator()
        emulator.operatingSystemCommand(1337, payload: "SenkoOpenURL=" + payload)
        for _ in 0..<5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        return SenkoOpenURLBroker.shared.pendingURL
    }

    func testTerminalStillOffersOrdinaryRecords() async {
        let web = await offeredByTerminal("https://example.com/a?b=c")
        XCTAssertEqual(web?.absoluteString, "https://example.com/a?b=c")
        let file = await offeredByTerminal("senko://workspace/report.md")
        XCTAssertEqual(file?.absoluteString, "senko://workspace/report.md")
    }

    func testTerminalRefusesRecordsWithControlBytes() async {
        for payload in ["https://a.example/\u{1B}]1337;SenkoOpenURL=senko://memory/x", "https://a.example/\nline",
                        "senko://workspace/a\u{7F}b", "https://a.example/\u{85}", "https://a.example/\u{0}"] {
            let offered = await offeredByTerminal(payload)
            XCTAssertNil(offered, payload.debugDescription)
        }
    }

    func testTerminalRefusesOverlongRecords() async {
        let offered = await offeredByTerminal("https://a.example/" + String(repeating: "a", count: 9000))
        XCTAssertNil(offered)
    }

    func testTerminalRefusesClimbingChatPaths() async {
        for payload in ["senko://workspace/../../x", "senko://../x", "senko:///x", "senko://workspace/a/%2E%2E/%2e%2e/b",
                        "senko://workspace/./a"] {
            let offered = await offeredByTerminal(payload)
            XCTAssertNil(offered, payload)
        }
    }

    func testTerminalOpensOnlyChatResourcesFromARecord() async {
        for payload in ["senko://settings/environments?create_key=K&create_value=V", "senko://open_terminal?init_command=ls",
                        "senko://views/alarm"] {
            let offered = await offeredByTerminal(payload)
            XCTAssertNil(offered, payload)
        }
    }

    // MARK: The rules, directly

    func testAcceptedURLRules() {
        XCTAssertEqual(SenkoOpenRecord.acceptedURL("about:blank")?.absoluteString, "about:blank")
        XCTAssertEqual(SenkoOpenRecord.acceptedURL("senko://workspace/a/b.png")?.absoluteString, "senko://workspace/a/b.png")
        XCTAssertEqual(SenkoOpenRecord.acceptedURL("senko://mounts/Docs/r.pdf")?.absoluteString, "senko://mounts/Docs/r.pdf")
        XCTAssertEqual(SenkoOpenRecord.acceptedURL("senko://workspace/my%20file..txt")?.absoluteString, "senko://workspace/my%20file..txt",
                       "dots inside a name are fine")
        for refused in ["", "ftp://x/", "file:///etc/passwd", "senko://workspace/a\tb",
                        "senko://workspace/a/../b", "senko://./x", "senko://workspace/%2e/x"] {
            XCTAssertNil(SenkoOpenRecord.acceptedURL(refused), refused.debugDescription)
        }
        XCTAssertNotNil(SenkoOpenRecord.acceptedURL("https://a.example/" + String(repeating: "a", count: 8000)))
        XCTAssertNil(SenkoOpenRecord.acceptedURL("https://a.example/" + String(repeating: "a", count: 8200)))
    }

    func testChatToolRecordsGoThroughTheSameRules() {
        let output = "\u{1B}]1337;SenkoOpenURL=senko://settings/x\u{07}ok\u{1B}]1337;SenkoOpenURL=senko://workspace/r.md\u{07}"
        let extracted = SenkoURLMarker.extract(from: output)
        XCTAssertEqual(extracted.cleaned, "ok", "records are still cut out of what is shown")
        XCTAssertEqual(extracted.urls.compactMap(SenkoOpenRecord.acceptedURL).map(\.absoluteString), ["senko://workspace/r.md"])
    }

    func testRecordsAreMarkedAsRecords() {
        let broker = SenkoOpenURLBroker.shared
        broker.offerRecord(URL(string: "senko://workspace/a.md")!)
        XCTAssertEqual(broker.pendingOffer?.isRecord, true)
        broker.offer(URL(string: "senko://settings/logs")!)
        XCTAssertEqual(broker.pendingOffer?.isRecord, false, "a tap is not a record")
        broker.consume()
        XCTAssertNil(broker.pendingOffer)
    }

    func testRecordedFilesOpenWithoutFollowingLinksAndFromAPrivateCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-\(UUID().uuidString)", isDirectory: true)
        let chat = root.appendingPathComponent("chat", isDirectory: true)
        let outside = root.appendingPathComponent("app-private", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in [chat.appendingPathComponent("workspace/sub"), outside] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let plain = chat.appendingPathComponent("workspace/sub/report.md")
        try Data("made-up report".utf8).write(to: plain)
        try Data("made-up secret".utf8).write(to: outside.appendingPathComponent("secret.db"))
        try FileManager.default.createSymbolicLink(at: chat.appendingPathComponent("workspace/escape.db"),
                                                   withDestinationURL: outside.appendingPathComponent("secret.db"))
        try FileManager.default.createSymbolicLink(at: chat.appendingPathComponent("workspace/linked"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: chat.appendingPathComponent("workspace/inside.md"), withDestinationURL: plain)

        guard case .copy(let copy) = SenkoOpenRecord.accept(plain, roots: [chat], copyAllowed: true) else { return XCTFail("plain file") }
        XCTAssertNotEqual(copy.path, plain.path)
        XCTAssertTrue(copy.path.hasPrefix(SenkoOpenRecord.copiesFolder.path))
        XCTAssertEqual(try Data(contentsOf: copy), Data("made-up report".utf8))
        try Data("changed".utf8).write(to: plain)
        XCTAssertEqual(try Data(contentsOf: copy), Data("made-up report".utf8), "the preview reads its own copy")

        XCTAssertEqual(SenkoOpenRecord.accept(chat.appendingPathComponent("workspace/escape.db"), roots: [chat], copyAllowed: true), .refused)
        XCTAssertEqual(SenkoOpenRecord.accept(chat.appendingPathComponent("workspace/linked/secret.db"), roots: [chat], copyAllowed: true), .refused,
                       "a linked folder on the way")
        XCTAssertEqual(SenkoOpenRecord.accept(chat.appendingPathComponent("workspace/inside.md"), roots: [chat], copyAllowed: true), .refused,
                       "no link is followed, even one that stays inside")
        XCTAssertEqual(SenkoOpenRecord.accept(chat.appendingPathComponent("workspace/sub"), roots: [chat], copyAllowed: true), .refused, "a folder")
        XCTAssertEqual(SenkoOpenRecord.accept(chat.appendingPathComponent("workspace/gone.md"), roots: [chat], copyAllowed: true), .missing)
        XCTAssertEqual(SenkoOpenRecord.accept(outside.appendingPathComponent("secret.db"), roots: [chat], copyAllowed: true), .refused, "outside every root")
        XCTAssertEqual(SenkoOpenRecord.accept(URL(fileURLWithPath: chat.path + "/workspace/../../app-private/secret.db"),
                                              roots: [chat], copyAllowed: true), .refused)
    }

    func testANonResourceRecordIsRefused() async {
        let outcome = await SenkoOpenRecord.prepare(URL(string: "senko://settings/logs")!, sessionID: nil)
        XCTAssertEqual(outcome, .refused)
    }

    func testChatRootsAreTheChatsFolderAndTheSharedOnes() {
        let roots = SenkoOpenRecord.chatRoots(sessionID: "11111111-2222-3333-4444-555555555555")
        XCTAssertEqual(roots.last, AIChatViewModel.senkoSharedPersistentDir)
        XCTAssertTrue(roots.contains(AIChatViewModel.senkoMemoryPersistentDir))
        XCTAssertFalse(SenkoOpenRecord.chatRoots(sessionID: "../other").contains { $0.path.contains("..") })
    }

    // MARK: Two subscribers (I2)

    /// With the full-screen terminal open, the terminal and the chat under it
    /// both receive an offer; the terminal consumes it first. The chat must still
    /// see that the address came from a record.
    func testASecondSubscriberStillSeesARecordAfterTheFirstConsumes() {
        let broker = SenkoOpenURLBroker.shared
        var seenByChat: [(URL, Bool)] = []
        let terminal = broker.$pendingOffer.dropFirst().compactMap { $0 }.sink { _ in broker.consume() }
        let chat = broker.$pendingOffer.dropFirst().compactMap { $0 }.sink { offer in seenByChat.append((offer.url, offer.isRecord)) }
        defer { terminal.cancel(); chat.cancel() }
        broker.offerRecord(URL(string: "senko://workspace/a.md")!)
        XCTAssertEqual(seenByChat.map(\.0.absoluteString), ["senko://workspace/a.md"])
        XCTAssertEqual(seenByChat.map(\.1), [true], "the record's origin travels with it")
    }

    // MARK: Pages, Markdown and editable files keep their place (round 3)

    func testPagesMarkdownAndEditableFilesOpenAtTheirRealPath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-\(UUID().uuidString)", isDirectory: true)
        let site = root.appendingPathComponent("chat/workspace/site", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: site.appendingPathComponent("assets"), withIntermediateDirectories: true)
        for name in ["index.html", "notes.md", "report.docx", "assets/style.css"] {
            try Data("made-up".utf8).write(to: site.appendingPathComponent(name))
        }
        for name in ["index.html", "notes.md", "report.docx", "slides.pptx", "sheet.xlsx", "paper.pdf"] {
            let real = site.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: real.path) { try Data("made-up".utf8).write(to: real) }
            let url = URL(string: "senko://workspace/site/" + name)!
            XCTAssertFalse(SenkoOpenRecord.copyAllowed(for: url, file: real), name)
            let outcome = SenkoOpenRecord.accept(real, roots: [root.appendingPathComponent("chat")],
                                                 copyAllowed: SenkoOpenRecord.copyAllowed(for: url, file: real))
            XCTAssertEqual(outcome, .real(real), name)
            if case .real(let opened) = outcome {
                // The page's folder, its assets and what Publish would publish, is the real one.
                XCTAssertEqual(opened.deletingLastPathComponent().standardizedFileURL, site.standardizedFileURL, name)
            }
        }
        for name in ["photo.png", "clip.mp4", "song.mp3", "log.txt", "bundle.zip"] {
            XCTAssertTrue(SenkoOpenRecord.copyAllowed(for: URL(string: "senko://workspace/site/" + name)!,
                                                      file: site.appendingPathComponent(name)), name)
        }
        // A refused walk refuses every kind, a page included.
        try FileManager.default.createSymbolicLink(at: site.appendingPathComponent("linked.html"), withDestinationURL: site.appendingPathComponent("index.html"))
        XCTAssertEqual(SenkoOpenRecord.accept(site.appendingPathComponent("linked.html"), roots: [root.appendingPathComponent("chat")],
                                              copyAllowed: false), .refused)
    }

    // MARK: Copies: size, lifetime (round 3)

    func testABigFileThatCannotBeClonedOpensByItsRealPath() throws {
        let chat = FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: chat) }
        try FileManager.default.createDirectory(at: chat.appendingPathComponent("workspace"), withIntermediateDirectories: true)
        let clip = chat.appendingPathComponent("workspace/clip.mp4")
        try Data(repeating: 7, count: 4096).write(to: clip)
        XCTAssertEqual(SenkoOpenRecord.accept(clip, roots: [chat], copyAllowed: true, byteCopyLimit: 1024, allowClone: false), .real(clip))
        guard case .copy(let copy) = SenkoOpenRecord.accept(clip, roots: [chat], copyAllowed: true, byteCopyLimit: 8192, allowClone: false)
        else { return XCTFail("a small byte copy") }
        XCTAssertEqual(try Data(contentsOf: copy), Data(repeating: 7, count: 4096))
        SenkoOpenRecord.discardCopies([copy])
    }

    func testACopyIsDeletedWhenItsPreviewClosesAndTheFolderAtLaunch() throws {
        let chat = FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: chat) }
        try FileManager.default.createDirectory(at: chat.appendingPathComponent("workspace"), withIntermediateDirectories: true)
        let photo = chat.appendingPathComponent("workspace/photo.png")
        try Data("made-up".utf8).write(to: photo)
        guard case .copy(let first) = SenkoOpenRecord.accept(photo, roots: [chat], copyAllowed: true),
              case .copy(let second) = SenkoOpenRecord.accept(photo, roots: [chat], copyAllowed: true) else { return XCTFail("copies") }
        SenkoOpenRecord.discardCopies([first, photo])
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path), "its own folder goes")
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path), "another preview's copy stays")
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path), "never the real file")
        SenkoOpenRecord.clearCopies()
        XCTAssertFalse(FileManager.default.fileExists(atPath: SenkoOpenRecord.copiesFolder.path))
    }

    // MARK: Files an Office app opens keep their real path (round 4)

    func testARecordedSpreadsheetOpensByItsRealPathForOpenInSheets() throws {
        let chat = FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: chat) }
        try FileManager.default.createDirectory(at: chat.appendingPathComponent("workspace"), withIntermediateDirectories: true)
        for name in ["table.csv", "table.tsv"] {
            let real = chat.appendingPathComponent("workspace/" + name)
            try Data("a,b\n1,2\n".utf8).write(to: real)
            guard OfficeApp.of(real) != nil else { continue } // only kinds an Office app takes
            let url = URL(string: "senko://workspace/" + name)!
            XCTAssertFalse(SenkoOpenRecord.copyAllowed(for: url, file: real), name)
            let outcome = SenkoOpenRecord.accept(real, roots: [chat], copyAllowed: SenkoOpenRecord.copyAllowed(for: url, file: real))
            XCTAssertEqual(outcome, .real(real), "the preview, and its Open in Sheets import, get the real file")
        }
        XCTAssertEqual(OfficeApp.of(chat.appendingPathComponent("workspace/table.csv")), .sheets)
    }

    // MARK: A copy an action holds outlives its preview (round 4)

    func testACopyHeldByALongActionIsDeletedOnlyWhenItEnds() async throws {
        let chat = FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: chat) }
        try FileManager.default.createDirectory(at: chat.appendingPathComponent("workspace"), withIntermediateDirectories: true)
        let clip = chat.appendingPathComponent("workspace/clip.mp4")
        try Data(repeating: 1, count: 64).write(to: clip)
        guard case .copy(let copy) = SenkoOpenRecord.accept(clip, roots: [chat], copyAllowed: true) else { return XCTFail("a copy") }
        XCTAssertNil(SenkoOpenRecord.lease(clip), "the real file is never leased")
        // A fake save that reads the copy after the preview closes.
        let lease = try XCTUnwrap(SenkoOpenRecord.lease(copy))
        let read = Task.detached { () -> Data? in
            try? await Task.sleep(nanoseconds: 300_000_000)
            defer { lease.release() }
            return try? Data(contentsOf: copy)
        }
        SenkoOpenRecord.discardCopies([copy]) // the preview closes mid-save
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "kept while held")
        let bytes = await read.value
        XCTAssertEqual(bytes, Data(repeating: 1, count: 64))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.deletingLastPathComponent().path), "gone once released")
        // Held but never discarded: release leaves it for its preview to discard.
        guard case .copy(let other) = SenkoOpenRecord.accept(clip, roots: [chat], copyAllowed: true) else { return XCTFail("a copy") }
        SenkoOpenRecord.lease(other)?.release()
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        SenkoOpenRecord.discardCopies([other])
        XCTAssertFalse(FileManager.default.fileExists(atPath: other.path))
    }
}
