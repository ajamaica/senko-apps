import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Contract for the video attachment, written against
/// `docs/cleanroom/ios/chat-markdown-media-attachments.md`. Test names carry the rule ids (V…) of that spec.
/// The movie fixture is 320 x 180 pixels, so its thumbnail is 320 x 180 too.
@MainActor
final class ChatMarkdownVideoContractTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    private var folder: URL!
    private var session: String!
    private var hosts: [(window: UIWindow, controller: UIViewController)] = []

    override func setUp() async throws {
        folder = try MediaFixtures.folder()
        session = "media-contract-" + UUID().uuidString
    }

    override func tearDown() async throws {
        for host in hosts { MediaFixtures.close(host) }
        hosts = []
        try? FileManager.default.removeItem(at: folder)
        MediaFixtures.removeSession(session)
    }

    private func video(_ source: String, sessionId: String? = nil) -> VideoAttachment {
        VideoAttachment(source: source, theme: theme, sessionId: sessionId)
    }

    private func movieURL(_ name: String = "clip.mp4") -> URL {
        folder.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(name)
    }

    @discardableResult
    private func load(_ attachment: VideoAttachment, timeout: TimeInterval = 20) -> LoadLog {
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: timeout) { log.count > 0 }, "onLoad was not called")
        return log
    }

    private func loaded() throws -> VideoAttachment {
        let url = movieURL()
        try MediaFixtures.writeMovie(320, 180, at: url)
        let attachment = video(url.absoluteString)
        load(attachment)
        XCTAssertNotNil(attachment.thumbnail)
        return attachment
    }

    private func bounds(_ attachment: VideoAttachment, _ width: CGFloat) -> CGRect {
        MediaFixtures.bounds(attachment, width)
    }

    // MARK: V1–V4 The object and its reserved size

    func testV1_NewAttachmentHoldsItsInputsAndNoThumbnail() {
        let attachment = video("senko://workspace/a.mp4", sessionId: "chat-1")
        XCTAssertEqual(attachment.source, "senko://workspace/a.mp4")
        XCTAssertEqual(attachment.theme.baseFontSize, 16)
        XCTAssertEqual(attachment.sessionId, "chat-1")
        XCTAssertNil(attachment.thumbnail)
        XCTAssertNil(attachment.onLoad)
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
        XCTAssertNil(VideoAttachment(source: "a.mp4", theme: theme).sessionId)
        XCTAssertTrue((attachment as NSTextAttachment) is any ChatScopedAttachment)
        XCTAssertTrue((attachment as NSTextAttachment) is any AttachmentViewProviding)
    }

    func testV2_UnknownVideoReservesTheWholeLineAndTwoHundredPoints() {
        let attachment = video(movieURL("never-written.mp4").absoluteString)
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 330, height: 200))
        XCTAssertEqual(bounds(attachment, 329.5), CGRect(x: 0, y: 0, width: 329.5, height: 200))
        XCTAssertEqual(bounds(attachment, 1000), CGRect(x: 0, y: 0, width: 1000, height: 200))
        XCTAssertNil(attachment.thumbnail)
    }

    func testV3_RememberedSizeOfTheSourceAsWrittenReservesTheFinalHeight() {
        let source = "remembered-" + UUID().uuidString + ".mp4"
        let attachment = video(source)
        NativeMediaImageCache.shared.recordSize(CGSize(width: 200, height: 100), forSource: "senko://workspace/" + source)
        XCTAssertEqual(bounds(attachment, 300), CGRect(x: 0, y: 0, width: 300, height: 200),
                       "unlike a picture, a video looks its size up under the source exactly as written")
        NativeMediaImageCache.shared.recordSize(CGSize(width: 200, height: 100), forSource: source)
        XCTAssertEqual(bounds(attachment, 300), CGRect(x: 0, y: 0, width: 300, height: 174))
        XCTAssertEqual(bounds(attachment, 1000), CGRect(x: 0, y: 0, width: 1000, height: 224))
        let flat = "flat-" + UUID().uuidString + ".mp4"
        NativeMediaImageCache.shared.recordSize(CGSize(width: 0, height: 100), forSource: flat)
        XCTAssertEqual(bounds(video(flat), 300), CGRect(x: 0, y: 0, width: 300, height: 200),
                       "a remembered width of zero counts as unknown")
    }

    func testV4_LoadedVideoReservesTheThumbnailHeightPlusTheCaptionRow() throws {
        let attachment = try loaded()
        XCTAssertEqual(attachment.thumbnail?.size, CGSize(width: 320, height: 180))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 330, height: 209.625))
        XCTAssertEqual(bounds(attachment, 320), CGRect(x: 0, y: 0, width: 320, height: 204))
        XCTAssertEqual(bounds(attachment, 400), CGRect(x: 0, y: 0, width: 400, height: 249))
        XCTAssertEqual(bounds(attachment, 1000), CGRect(x: 0, y: 0, width: 1000, height: 249),
                       "the picture stops at four hundred points; the reserved width does not")
    }

    // MARK: V5–V10 Loading

    func testV5_LocalMovieLoadsOnceReportsOnMainAndAnnouncesTheSizeTwice() throws {
        let url = movieURL()
        try MediaFixtures.writeMovie(320, 180, at: url)
        let source = url.absoluteString
        let attachment = video(source)
        let notes = SizeChangeLog(source: source)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        XCTAssertNil(attachment.thumbnail)
        XCTAssertEqual(log.count, 0)
        XCTAssertTrue(MediaFixtures.spin(until: 20) { log.count > 0 })
        MediaFixtures.spin(0.3)
        XCTAssertEqual(log.count, 1)
        XCTAssertTrue(log.allOnMain)
        XCTAssertEqual(attachment.thumbnail?.size, CGSize(width: 320, height: 180))
        XCTAssertEqual(notes.count, 2, "once when the track size was read, once when the thumbnail arrived")
        XCTAssertTrue(notes.allOnMain)
        XCTAssertEqual(NativeMediaImageCache.shared.size(forSource: source), CGSize(width: 320, height: 180))
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
    }

    func testV6_LoadingAgainWhenLoadedOrWhileLoadingDoesNothing() throws {
        let url = movieURL()
        try MediaFixtures.writeMovie(320, 180, at: url)
        let attachment = video(url.absoluteString)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 20) { log.count > 0 })
        let thumbnail = attachment.thumbnail
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(0.5)
        XCTAssertEqual(log.count, 1)
        XCTAssertTrue(attachment.thumbnail === thumbnail)
    }

    func testV7_SecondAttachmentForTheSameFileGetsAThumbnailAndOneAnnouncement() throws {
        let first = try loaded()
        let second = video(first.source)
        let notes = SizeChangeLog(source: first.source)
        let log = LoadLog()
        second.onLoad = { log.note() }
        second.beginLoadingIfNeeded()
        XCTAssertNil(second.thumbnail, "never inside the call, even when the thumbnail is already known")
        XCTAssertEqual(log.count, 0)
        XCTAssertTrue(MediaFixtures.spin(until: 20) { log.count > 0 })
        MediaFixtures.spin(0.3)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(second.thumbnail?.size, CGSize(width: 320, height: 180))
        XCTAssertEqual(notes.count, 1)
    }

    func testV8_MissingLocalFileReportsOnceWithoutAnnouncementAndALaterCallTriesAgain() throws {
        let url = movieURL("late.mp4")
        let source = url.absoluteString
        let attachment = video(source)
        let notes = SizeChangeLog(source: source)
        let log = load(attachment)
        MediaFixtures.spin(0.3)
        XCTAssertEqual(log.count, 1, "a failure is reported through onLoad too")
        XCTAssertNil(attachment.thumbnail)
        XCTAssertEqual(notes.count, 0)
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 330, height: 200))
        XCTAssertEqual(attachment.makeView(width: 330).frame, CGRect(x: 0, y: 0, width: 330, height: 200))

        try MediaFixtures.writeMovie(320, 180, at: url)
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 20) { log.count > 1 }, "there is no waiting time after a failure")
        XCTAssertEqual(attachment.thumbnail?.size, CGSize(width: 320, height: 180))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 330, height: 209.625))
    }

    func testV9_SandboxLinkToNoFileReportsNothingAndALaterCallTriesAgain() throws {
        let attachment = video("senko://workspace/clips/soon.mp4", sessionId: session)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(1.5)
        XCTAssertEqual(log.count, 0, "an unresolved sandbox link is not reported and not retried by itself")
        XCTAssertNil(attachment.thumbnail)

        try MediaFixtures.writeMovie(320, 180, at: MediaFixtures.sessionFolder(session).appendingPathComponent("clips/soon.mp4"))
        MediaFixtures.spin(1.2)
        XCTAssertEqual(log.count, 0)
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 20) { log.count > 0 })
        XCTAssertEqual(attachment.thumbnail?.size, CGSize(width: 320, height: 180))
    }

    func testV8_FileThatIsNotAMovieFailsLikeAMissingOne() throws {
        let url = movieURL("text.mp4")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a movie".utf8).write(to: url)
        let attachment = video(url.absoluteString)
        let log = load(attachment)
        XCTAssertEqual(log.count, 1)
        XCTAssertNil(attachment.thumbnail)
    }

    func testV10_ARunningLoadIsAlwaysAppliedWhateverChangesMeanwhile() throws {
        let url = movieURL()
        try MediaFixtures.writeMovie(320, 180, at: url)
        let attachment = video(url.absoluteString, sessionId: "chat-1")
        let first = LoadLog()
        let second = LoadLog()
        attachment.onLoad = { first.note() }
        attachment.beginLoadingIfNeeded()
        attachment.sessionId = "chat-2"
        attachment.onLoad = { second.note() }
        XCTAssertTrue(MediaFixtures.spin(until: 20) { second.count > 0 })
        XCTAssertEqual(first.count, 0, "the callback in place when the load finishes is the one called")
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(attachment.thumbnail?.size, CGSize(width: 320, height: 180))
        XCTAssertEqual(attachment.sessionId, "chat-2")
    }

    // MARK: V11–V15 Views

    func testV11_PlaceholderViewIsAGreyBoxWithAPlayIconAndTheFileName() {
        let attachment = video("senko://workspace/folder/My Clip.mp4")
        let view = attachment.makeView(width: 330)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 330, height: 200))
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertTrue(view.gestureRecognizers?.isEmpty ?? true, "a placeholder cannot be played")
        let box = view.subviews[0]
        XCTAssertEqual(box.frame, CGRect(x: 0, y: 0, width: 330, height: 200))
        XCTAssertEqual(box.backgroundColor, .secondarySystemBackground)
        XCTAssertEqual(box.layer.cornerRadius, 8)
        XCTAssertTrue(box.clipsToBounds)
        XCTAssertEqual(box.subviews.count, 2)
        let icon = box.subviews.compactMap { $0 as? UIImageView }.first
        XCTAssertEqual(icon?.image, MediaFixtures.symbol("play.circle.fill", 44, .regular))
        XCTAssertEqual(icon?.tintColor, .tertiaryLabel)
        XCTAssertEqual(icon?.center, CGPoint(x: 165, y: 88))
        let label = box.subviews.compactMap { $0 as? UILabel }.first
        XCTAssertEqual(label?.text, "My Clip.mp4")
        XCTAssertEqual(label?.font, .systemFont(ofSize: 12))
        XCTAssertEqual(label?.textColor, .secondaryLabel)
        XCTAssertEqual(label?.textAlignment, .center)
        XCTAssertEqual(label?.frame.minX, 8)
        XCTAssertEqual(label?.frame.width, 314)
        XCTAssertEqual(label?.frame.height, 16)
        XCTAssertEqual(label?.frame.minY ?? 0, (icon?.frame.maxY ?? 0) + 8, accuracy: 0.01)

        let wide = attachment.makeView(width: 600)
        XCTAssertEqual(wide.frame, CGRect(x: 0, y: 0, width: 600, height: 200))
        XCTAssertEqual(wide.subviews[0].frame, CGRect(x: 0, y: 0, width: 400, height: 200))
    }

    func testV12_ThumbnailViewHoldsFiveSubviewsInThisOrder() throws {
        let attachment = try loaded()
        let view = attachment.makeView(width: 330)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 330, height: 209.625))
        XCTAssertEqual(view.frame.size, bounds(attachment, 330).size, "the view is exactly the reserved size")
        XCTAssertEqual(view.backgroundColor, .clear)
        XCTAssertTrue(view.isUserInteractionEnabled)
        XCTAssertEqual(view.subviews.count, 5)

        let picture = try XCTUnwrap(view.subviews[0] as? UIImageView)
        XCTAssertTrue(picture.image === attachment.thumbnail)
        XCTAssertEqual(picture.frame, CGRect(x: 0, y: 0, width: 330, height: 185.625))
        XCTAssertEqual(picture.contentMode, .scaleAspectFill)
        XCTAssertEqual(picture.layer.cornerRadius, 8)
        XCTAssertTrue(picture.clipsToBounds)

        let shade = view.subviews[1]
        XCTAssertEqual(shade.frame, picture.frame)
        XCTAssertEqual(shade.backgroundColor, UIColor.black.withAlphaComponent(0.3))
        XCTAssertEqual(shade.layer.cornerRadius, 8)
        XCTAssertTrue(shade.clipsToBounds)

        let play = try XCTUnwrap(view.subviews[2] as? UIImageView)
        XCTAssertEqual(play.image, MediaFixtures.symbol("play.circle.fill", 44, .regular))
        XCTAssertEqual(play.tintColor, UIColor.white.withAlphaComponent(0.9))
        XCTAssertEqual(play.center, CGPoint(x: 165, y: 92.8125))

        let film = try XCTUnwrap(view.subviews[3] as? UIImageView)
        XCTAssertEqual(film.image, MediaFixtures.symbol("film", 10, .regular))
        XCTAssertEqual(film.tintColor, .secondaryLabel)
        XCTAssertEqual(film.frame, CGRect(x: 0, y: 191.625, width: 14, height: 12))

        let label = try XCTUnwrap(view.subviews[4] as? UILabel)
        XCTAssertEqual(label.text, "clip.mp4")
        XCTAssertEqual(label.font, .systemFont(ofSize: 12))
        XCTAssertEqual(label.textColor, .secondaryLabel)
        XCTAssertEqual(label.lineBreakMode, .byTruncatingMiddle)
        XCTAssertEqual(label.frame, CGRect(x: 18, y: 189.625, width: 312, height: 16))
    }

    func testV13_ThumbnailViewWiderThanFourHundredKeepsThePictureAtFourHundred() throws {
        let attachment = try loaded()
        let view = attachment.makeView(width: 1000)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 1000, height: 249))
        XCTAssertEqual(view.subviews[0].frame, CGRect(x: 0, y: 0, width: 400, height: 225))
        XCTAssertEqual(view.subviews[2].center, CGPoint(x: 200, y: 112.5))
        XCTAssertEqual(view.subviews[4].frame, CGRect(x: 18, y: 229, width: 382, height: 16))
    }

    func testV14_ThumbnailViewHasOneTapRecogniserOnTheWholeViewWithNoDelegate() throws {
        let attachment = try loaded()
        let first = attachment.makeView(width: 330)
        XCTAssertFalse(first === attachment.makeView(width: 330))
        XCTAssertEqual(first.gestureRecognizers?.count, 1)
        let tap = try XCTUnwrap(first.gestureRecognizers?.first as? UITapGestureRecognizer)
        XCTAssertNil(tap.delegate)
        XCTAssertEqual(tap.numberOfTapsRequired, 1)
        XCTAssertTrue(MediaFixtures.descendants(of: first).allSatisfy { ($0.gestureRecognizers ?? []).isEmpty })
    }

    func testV15_TapPresentsTheFullScreenPlayerOverTheScreen() throws {
        let attachment = try loaded()
        let window = MediaFixtures.host()
        hosts.append(window)
        let view = attachment.makeView(width: 330)
        window.controller.view.addSubview(view)
        MediaFixtures.tap(try XCTUnwrap(view.gestureRecognizers?.first))
        let presented = try XCTUnwrap(window.controller.presentedViewController)
        XCTAssertTrue(presented is UIHostingController<ScrollRestoringDismissWrapper<SenkoVideoFullscreenPlayer>>)
        XCTAssertEqual(presented.modalPresentationStyle, .overFullScreen)
        XCTAssertEqual(presented.modalTransitionStyle, .crossDissolve)
    }
}
