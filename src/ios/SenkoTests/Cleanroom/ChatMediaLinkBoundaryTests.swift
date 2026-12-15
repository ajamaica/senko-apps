import UIKit
import XCTest
@testable import Senko

/// A picture, video or sound written as a local file link (`file:`) passes the same chat-folder check as a
/// `senko` link: a reply in one chat cannot show another chat's files. Fixed after the rewrite; see the
/// "Fixed after the rewrite" section of `docs/cleanroom/ios/chat-markdown-media-attachments.md`.
@MainActor
final class ChatMediaLinkBoundaryTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    private var mine: String!
    private var other: String!

    override func setUp() async throws {
        mine = "media-boundary-" + UUID().uuidString
        other = "media-boundary-" + UUID().uuidString
    }

    override func tearDown() async throws {
        GlobalAudioPlayer.shared.stop()
        MediaFixtures.removeSession(mine)
        MediaFixtures.removeSession(other)
    }

    private func picture(in session: String, _ name: String) throws -> URL {
        try MediaFixtures.png(120, 60, at: MediaFixtures.sessionFolder(session).appendingPathComponent(name))
    }

    private func loadPicture(_ link: URL, chat: String) -> ImageAttachment {
        let attachment = ImageAttachment(source: link.absoluteString, theme: theme, messageId: nil, sessionId: chat)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 }, "onLoad was not called")
        return attachment
    }

    func testAPictureLinkIntoAnotherChatsFolderShowsNothing() throws {
        let theirs = try picture(in: other, "\(UUID().uuidString).png")
        let attachment = loadPicture(theirs, chat: mine)
        XCTAssertNil(attachment.loadedImage, "another chat's picture is not read")
    }

    func testAPictureLinkThatClimbsIntoAnotherChatShowsNothing() throws {
        let name = "\(UUID().uuidString).png"
        _ = try picture(in: other, name)
        let climbing = MediaFixtures.sessionFolder(mine).appendingPathComponent("../../\(other!)/workspace/\(name)")
        try FileManager.default.createDirectory(at: MediaFixtures.sessionFolder(mine), withIntermediateDirectories: true)
        let attachment = loadPicture(URL(fileURLWithPath: climbing.path), chat: mine)
        XCTAssertNil(attachment.loadedImage)
    }

    func testAPictureLinkIntoThisChatsFolderStillLoads() throws {
        let ours = try picture(in: mine, "\(UUID().uuidString).png")
        let attachment = loadPicture(ours, chat: mine)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 120, height: 60))
    }

    /// Fix round 1 (review I3): the picture taken from memory and the failure record are per chat. Chat B's
    /// refusal does not block chat A, and B does not get A's decoded picture.
    func testAnotherChatNeitherTakesThePictureFromMemoryNorBlocksIt() throws {
        let ours = try picture(in: mine, "\(UUID().uuidString).png")
        let refusedFirst = loadPicture(ours, chat: other)
        XCTAssertNil(refusedFirst.loadedImage, "precondition: the other chat is refused")
        let allowed = loadPicture(ours, chat: mine)
        XCTAssertEqual(allowed.loadedImage?.size, CGSize(width: 120, height: 60), "the refusal elsewhere does not block this chat")
        // Its own failure from the first try keeps it quiet for a minute (I16); nothing may come from memory either.
        let refusedAgain = ImageAttachment(source: ours.absoluteString, theme: theme, messageId: nil, sessionId: other)
        refusedAgain.beginLoadingIfNeeded()
        MediaFixtures.spin(0.5)
        XCTAssertNil(refusedAgain.loadedImage, "the decoded picture is not taken from memory by the other chat")
        NativeMediaImageCache.shared.clearFailure(senkoMediaCacheKey(for: ours.absoluteString, sessionID: other))
        let freshTry = loadPicture(ours, chat: other)
        XCTAssertNil(freshTry.loadedImage, "and a fresh try is refused by the folder check")
    }

    /// Fix round 2 (review N2): a `file:` link that climbs or hides a separator is refused outright, on the main
    /// thread and off it, whatever it would resolve to.
    func testAClimbingOrEncodedFileLinkIsRefusedOnEveryThread() throws {
        let theirs = try picture(in: other, "\(UUID().uuidString).png")
        let climbing = URL(string: "file:///tmp/.." + theirs.path)!
        let encoded = URL(string: "file://" + MediaFixtures.sessionFolder(mine).path + "/..%2F..%2F" + other! + "/workspace/x.png")!
        for link in [climbing, encoded] {
            XCTAssertNil(checkedMediaLinkForNativeText(link, sessionId: mine), link.absoluteString)
            let offMain = DispatchQueue.global().sync { checkedMediaLinkOffMain(link, sessionId: mine) }
            XCTAssertNil(offMain, link.absoluteString)
        }
        XCTAssertNil(loadPicture(climbing, chat: mine).loadedImage)
    }

    /// Fix round 2 (review N2): a folder reached through a symlink is judged by where it leads, on the main thread too.
    func testASymlinkedFolderIntoAnotherChatIsRefusedOnTheMainThread() throws {
        let name = "\(UUID().uuidString).png"
        _ = try picture(in: other, name)
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("chat-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: MediaFixtures.sessionFolder(other))
        defer { try? FileManager.default.removeItem(at: link) }
        let through = URL(fileURLWithPath: link.path + "/" + name)
        XCTAssertTrue(Thread.isMainThread)
        XCTAssertNil(checkedMediaLinkForNativeText(through, sessionId: mine), "refused on the main thread")
        XCTAssertNil(loadPicture(through, chat: mine).loadedImage)
    }

    /// Fix round 2 (review N2): only a Files or iCloud link skips the filesystem on the main thread, and it is marked
    /// for the full check every reader runs off the main thread.
    func testOnlyFilesOrICloudLinksGetAFirstLookOnTheMainThread() {
        let cloud = URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/made-up.png")
        XCTAssertEqual(checkedMediaLinkForNativeText(cloud, sessionId: mine), cloud)
        XCTAssertTrue(mediaLinkNeedsOffMainCheck(cloud))
        let local = MediaFixtures.sessionFolder(mine).appendingPathComponent("made-up.png")
        XCTAssertFalse(mediaLinkNeedsOffMainCheck(local))
    }

    /// Fix round 2 (review N6): the list's height estimate finds a local picture under the chat's own key.
    func testTheHeightEstimateFindsALocalPictureUnderTheChatsKey() {
        let link = "file:///made-up/estimate-\(UUID().uuidString).png"
        let wide = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 150)).image { _ in }
        NativeMediaImageCache.shared.set(wide, for: senkoMediaCacheKey(for: link, sessionID: nil))
        let height = MessageListHeightEstimator.imageLineHeight("![p](\(link))", containerWidth: 360)
        XCTAssertEqual(height, 150 + 6, accuracy: 0.5, "the decoded picture's shape, not the 200 pt placeholder")
    }

    func testAPictureLinkOutsideChatStorageStillLoads() throws {
        let folder = try MediaFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let loose = try MediaFixtures.png(120, 60, at: folder.appendingPathComponent("\(UUID().uuidString).png"))
        let attachment = loadPicture(loose, chat: mine)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 120, height: 60), "the check is about other chats only")
    }

    func testAVideoLinkIntoAnotherChatsFolderMakesNoThumbnail() throws {
        let theirs = MediaFixtures.sessionFolder(other).appendingPathComponent("\(UUID().uuidString).mp4")
        try MediaFixtures.writeMovie(160, 90, at: theirs)
        let attachment = VideoAttachment(source: theirs.absoluteString, theme: theme, sessionId: mine)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        // A refused file is like a missing sandbox file (V9): nothing is reported and nothing is made.
        MediaFixtures.spin(2.0)
        XCTAssertNil(attachment.thumbnail)

        let ours = MediaFixtures.sessionFolder(mine).appendingPathComponent("\(UUID().uuidString).mp4")
        try MediaFixtures.writeMovie(160, 90, at: ours)
        let own = VideoAttachment(source: ours.absoluteString, theme: theme, sessionId: mine)
        let ownLog = LoadLog()
        own.onLoad = { ownLog.note() }
        own.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 20) { ownLog.count > 0 })
        XCTAssertEqual(own.thumbnail?.size, CGSize(width: 160, height: 90))
    }

    func testASoundLinkIntoAnotherChatsFolderCannotBePlayed() throws {
        let theirs = try MediaFixtures.wav(seconds: 2, at: MediaFixtures.sessionFolder(other).appendingPathComponent("clip.wav"))
        let ours = try MediaFixtures.wav(seconds: 2, at: MediaFixtures.sessionFolder(mine).appendingPathComponent("clip.wav"))
        func durationLabel(_ link: URL) throws -> UILabel {
            let view = AudioAttachment(source: link.absoluteString, theme: theme, sessionId: mine).makeView(width: 330)
            let card = try XCTUnwrap(view.subviews.first)
            return try XCTUnwrap(card.subviews[4] as? UILabel)
        }
        let blocked = try durationLabel(theirs)
        let allowed = try durationLabel(ours)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { allowed.text == "0:02" })
        MediaFixtures.spin(0.3)
        XCTAssertEqual(blocked.text, "--:--", "another chat's sound is not opened")
    }
}
