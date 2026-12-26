import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import XCTest
@testable import Senko

extension MediaFixtures {
    /// Makes an attached tap recogniser report a tap, as a finger would, and lets its action run.
    static func tap(_ recognizer: UIGestureRecognizer) {
        recognizer.state = .ended
        spin(0.15)
    }
}

/// Contract for the image attachment, written against
/// `docs/cleanroom/ios/chat-markdown-media-attachments.md`. Test names carry the rule ids (I…) of that spec.
/// Sizes are points. Every test uses its own file, so nothing remembered from another test or run applies.
@MainActor
final class ChatMarkdownImageContractTests: XCTestCase {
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

    // MARK: Helpers

    private func fileURL(_ name: String = "picture.png") -> URL { folder.appendingPathComponent(name) }

    private func image(_ source: String, messageId: UUID? = nil, sessionId: String? = nil) -> ImageAttachment {
        ImageAttachment(source: source, theme: theme, messageId: messageId, sessionId: sessionId)
    }

    /// Starts loading and waits until `onLoad` has been called once.
    @discardableResult
    private func load(_ attachment: ImageAttachment, timeout: TimeInterval = 10) -> LoadLog {
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: timeout) { log.count > 0 }, "onLoad was not called")
        return log
    }

    /// A loaded attachment for a new picture file of `width` x `height` pixels.
    private func loaded(_ width: Int, _ height: Int, messageId: UUID? = nil) throws -> ImageAttachment {
        let url = try MediaFixtures.png(width, height, at: fileURL(UUID().uuidString + ".png"))
        let attachment = image(url.absoluteString, messageId: messageId)
        load(attachment)
        XCTAssertNotNil(attachment.loadedImage)
        return attachment
    }

    private func host() -> (window: UIWindow, controller: UIViewController) {
        let made = MediaFixtures.host()
        hosts.append(made)
        return made
    }

    private func bounds(_ attachment: ImageAttachment, _ width: CGFloat) -> CGRect {
        MediaFixtures.bounds(attachment, width)
    }

    /// Since fix round 1 a local file's picture and failure are kept under the chat's own key.
    private func local(_ source: String) -> String { senkoMediaCacheKey(for: source, sessionID: nil) }

    private var halfWindow: CGFloat { WindowMetrics.bounds().height / 2 }

    // MARK: I1–I3 The object and its two static helpers

    func testI1_NewAttachmentHoldsItsInputsAndNothingLoaded() {
        let message = UUID()
        let attachment = image("senko://workspace/a.png", messageId: message, sessionId: "chat-1")
        XCTAssertEqual(attachment.source, "senko://workspace/a.png")
        XCTAssertEqual(attachment.theme.baseFontSize, 16)
        XCTAssertEqual(attachment.messageId, message)
        XCTAssertEqual(attachment.sessionId, "chat-1")
        XCTAssertNil(attachment.loadedImage)
        XCTAssertNil(attachment.loadedFingerprint)
        XCTAssertFalse(attachment.needsViewRebuild)
        XCTAssertNil(attachment.onLoad)
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
        XCTAssertEqual(attachment.bounds, .zero)
        let plain = ImageAttachment(source: "a.png", theme: theme)
        XCTAssertNil(plain.messageId)
        XCTAssertNil(plain.sessionId)
        XCTAssertTrue((attachment as NSTextAttachment) is any ChatScopedAttachment)
        XCTAssertTrue((attachment as NSTextAttachment) is any AttachmentViewProviding)
    }

    func testI2_CanonicalSourceLeavesSchemesAloneAndPutsPathsInTheWorkspace() {
        let cases: [(String, String)] = [
            ("https://example.com/a b.png", "https://example.com/a b.png"),
            ("http://example.com/a.png", "http://example.com/a.png"),
            ("file:///tmp/a.png", "file:///tmp/a.png"),
            ("data:image/png;base64,AAAA", "data:image/png;base64,AAAA"),
            ("senko://workspace/a.png", "senko://workspace/a.png"),
            ("senko://attachments/sub/a%20b.png", "senko://attachments/sub/a%20b.png"),
            ("x:anything at all", "x:anything at all"),
            ("foo.png", "senko://workspace/foo.png"),
            ("./foo.png", "senko://workspace/foo.png"),
            ("././foo.png", "senko://workspace/foo.png"),
            ("/abs/foo.png", "senko://workspace/abs/foo.png"),
            (".//foo.png", "senko://workspace/foo.png"),
            ("sub dir/my pic.png", "senko://workspace/sub%20dir/my%20pic.png"),
            ("图片/猫 1.png", "senko://workspace/%E5%9B%BE%E7%89%87/%E7%8C%AB%201.png"),
            ("a//b.png", "senko://workspace/a//b.png"),
            ("a%20b.png", "senko://workspace/a%2520b.png"),
            ("1a:b.png", "senko://workspace/1a%3Ab.png"),
            (":b.png", "senko://workspace/%3Ab.png"),
            ("a-b:c.png", "senko://workspace/a-b%3Ac.png"),
            ("pic.png?x=1#y", "senko://workspace/pic.png%3Fx=1%23y"),
            ("", "senko://workspace/"),
        ]
        for (source, expected) in cases {
            XCTAssertEqual(ImageAttachment.canonicalizeMarkdownImageSource(source), expected, source)
        }
    }

    func testI3_ShortSourceKeepsSixtyCharactersAndCutsLongerOnesFromTheFront() {
        let sixty = String(repeating: "a", count: 60)
        XCTAssertEqual(ImageAttachment.shortSrc(sixty), sixty)
        XCTAssertEqual(ImageAttachment.shortSrc(""), "")
        let long = "senko://workspace/" + String(repeating: "b", count: 50) + "/tail.png"
        XCTAssertEqual(long.count, 77)
        XCTAssertEqual(ImageAttachment.shortSrc(long), "…" + String(long.suffix(59)))
        XCTAssertEqual(ImageAttachment.shortSrc(long).count, 60)
    }

    // MARK: I4–I9 Reserved size

    func testI4_UnknownPictureReservesTwoHundredPointsAtMostFourHundredWide() {
        let attachment = image(fileURL("never-written.png").absoluteString)
        XCTAssertEqual(bounds(attachment, 328), CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertEqual(bounds(attachment, 329.83), CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertEqual(bounds(attachment, 327.9), CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 332, height: 200),
                       "half a step rounds up, so the box can be two points wider than the line")
        XCTAssertEqual(bounds(attachment, 331), CGRect(x: 0, y: 0, width: 332, height: 200))
        XCTAssertEqual(bounds(attachment, 334), CGRect(x: 0, y: 0, width: 336, height: 200))
        XCTAssertEqual(bounds(attachment, 400), CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertEqual(bounds(attachment, 1000), CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertEqual(bounds(attachment, 10_000_000), CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertEqual(bounds(attachment, 1), CGRect(x: 0, y: 0, width: 0, height: 200))
        XCTAssertNil(attachment.loadedImage, "asking for the size loads nothing")
    }

    func testI5_RememberedSizeOfTheCanonicalSourceReservesTheFinalSizeBeforeLoading() {
        let name = "remembered-" + UUID().uuidString + ".png"
        let attachment = image(name)
        XCTAssertEqual(bounds(attachment, 328), CGRect(x: 0, y: 0, width: 328, height: 200))
        NativeMediaImageCache.shared.recordSize(CGSize(width: 300, height: 150), forSource: name)
        XCTAssertEqual(bounds(attachment, 328), CGRect(x: 0, y: 0, width: 328, height: 200),
                       "a size remembered under the source as written is not used")
        NativeMediaImageCache.shared.recordSize(CGSize(width: 300, height: 150), forSource: "senko://workspace/" + name)
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertEqual(bounds(attachment, 200), CGRect(x: 0, y: 0, width: 200, height: 106))
        // Another attachment for the same source, in any chat, gets the same answer.
        XCTAssertEqual(bounds(image(name, sessionId: "another-chat"), 330), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertNil(attachment.loadedImage)
    }

    func testI6_LoadedLandscapePictureIsItsOwnSizePlusTheMargin() throws {
        let attachment = try loaded(300, 150)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertEqual(bounds(attachment, 1000), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertEqual(bounds(attachment, 10_000_000), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertEqual(bounds(attachment, 200), CGRect(x: 0, y: 0, width: 200, height: 106))
        XCTAssertEqual(bounds(attachment, 202), CGRect(x: 0, y: 0, width: 204, height: 108))
    }

    func testI6_LoadedPortraitPictureKeepsItsShape() throws {
        let attachment = try loaded(100, 200)
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 112, height: 212))
        XCTAssertEqual(bounds(attachment, 60), CGRect(x: 0, y: 0, width: 60, height: 108))
    }

    func testI7_WidePictureIsCappedAtFourHundredPointsIncludingTheMargin() throws {
        let attachment = try loaded(1000, 500)
        XCTAssertEqual(bounds(attachment, 328), CGRect(x: 0, y: 0, width: 328, height: 170))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 332, height: 172))
        XCTAssertEqual(bounds(attachment, 400), CGRect(x: 0, y: 0, width: 400, height: 206))
        XCTAssertEqual(bounds(attachment, 1000), CGRect(x: 0, y: 0, width: 400, height: 206))
        XCTAssertEqual(bounds(attachment, 10_000_000), CGRect(x: 0, y: 0, width: 400, height: 206))
    }

    func testI8_PictureIsNeverNarrowerThanFortyPointsEvenOnANarrowerLine() throws {
        let attachment = try loaded(300, 150)
        XCTAssertEqual(bounds(attachment, 20), CGRect(x: 0, y: 0, width: 52, height: 32))
        XCTAssertEqual(bounds(attachment, 1), CGRect(x: 0, y: 0, width: 52, height: 32))
    }

    func testI9_TallPictureIsCappedAtHalfTheWindowHeight() throws {
        let attachment = try loaded(100, 1000)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 100, height: 1000))
        XCTAssertGreaterThan(halfWindow, 200)
        XCTAssertLessThan(halfWindow, 1000)
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 112, height: halfWindow + 12))
        let view = attachment.makeView(width: 112)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 112, height: halfWindow + 12))
    }

    // MARK: I10–I21 Loading

    func testI10_LocalFileLoadsOnceReportsOnMainAndAnnouncesTheSizeTwice() throws {
        let url = try MediaFixtures.png(300, 150, at: fileURL())
        let source = url.absoluteString
        let attachment = image(source)
        let notes = SizeChangeLog(source: source)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        XCTAssertNil(attachment.loadedImage, "a first load never finishes inside the call")
        XCTAssertEqual(log.count, 0)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 })
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1)
        XCTAssertTrue(log.allOnMain)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(attachment.loadedFingerprint, local(source), "a local file's key is the chat's own (fix round 1)")
        XCTAssertEqual(notes.count, 2, "once when the header was read, once when the picture was taken over")
        XCTAssertTrue(notes.allOnMain)
        XCTAssertEqual(NativeMediaImageCache.shared.size(forSource: source), CGSize(width: 300, height: 150))
        XCTAssertFalse(attachment.needsViewRebuild)
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1), "the text system still draws nothing itself")
    }

    func testI11_LargePictureIsDecodedAtDisplaySize() throws {
        let scale = max(1, WindowMetrics.displayScale())
        let attachment = try loaded(3000, 1500)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 400 * scale, height: 200 * scale))
        XCTAssertEqual(attachment.loadedImage?.scale, 1)
        XCTAssertEqual(bounds(attachment, 328), CGRect(x: 0, y: 0, width: 328, height: 170))
    }

    func testI12_SecondAttachmentForALoadedSourceTakesThePictureInsideTheCall() throws {
        let first = try loaded(300, 150)
        let second = image(first.source)
        let notes = SizeChangeLog(source: first.source)
        let log = LoadLog()
        second.onLoad = { log.note() }
        second.beginLoadingIfNeeded()
        XCTAssertTrue(second.loadedImage === first.loadedImage)
        XCTAssertEqual(second.loadedFingerprint, local(first.source))
        XCTAssertEqual(log.count, 1, "onLoad runs before the call returns")
        XCTAssertEqual(notes.count, 1, "the size change is announced before the call returns")
        MediaFixtures.spin(0.3)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(notes.count, 1)
    }

    func testI13_LoadingAgainWhenLoadedDoesNothing() throws {
        let attachment = try loaded(300, 150)
        let picture = attachment.loadedImage
        let notes = SizeChangeLog(source: attachment.source)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(0.3)
        XCTAssertEqual(log.count, 0)
        XCTAssertEqual(notes.count, 0)
        XCTAssertTrue(attachment.loadedImage === picture)
    }

    func testI14_CallsWhileALoadIsRunningStartNoSecondLoad() throws {
        let url = try MediaFixtures.png(300, 150, at: fileURL())
        let attachment = image(url.absoluteString)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        attachment.beginLoadingIfNeeded()
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 })
        MediaFixtures.spin(0.4)
        XCTAssertEqual(log.count, 1)
    }

    func testI15_MissingLocalFileReportsOnceAndKeepsThePlaceholder() {
        let source = fileURL("missing.png").absoluteString
        let attachment = image(source)
        let notes = SizeChangeLog(source: source)
        let log = load(attachment)
        MediaFixtures.spin(0.3)
        XCTAssertEqual(log.count, 1, "a failure is reported through onLoad too")
        XCTAssertTrue(log.allOnMain)
        XCTAssertNil(attachment.loadedImage)
        XCTAssertNil(attachment.loadedFingerprint)
        XCTAssertEqual(notes.count, 0, "nothing changed size")
        XCTAssertEqual(bounds(attachment, 328), CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertEqual(attachment.makeView(width: 328).frame, CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertTrue(NativeMediaImageCache.shared.isRecentlyFailed(local(source)))
        NativeMediaImageCache.shared.clearFailure(local(source))
    }

    func testI15_FileThatIsNotAPictureFailsTheSameWay() throws {
        let url = fileURL("text.png")
        try Data("not a picture".utf8).write(to: url)
        let attachment = image(url.absoluteString)
        let log = load(attachment)
        XCTAssertEqual(log.count, 1)
        XCTAssertNil(attachment.loadedImage)
        NativeMediaImageCache.shared.clearFailure(local(url.absoluteString))
    }

    func testI16_AfterAFailureNothingIsTriedForAMinuteThenALoadWorks() throws {
        let url = fileURL("late.png")
        let source = url.absoluteString
        let attachment = image(source)
        load(attachment)
        XCTAssertNil(attachment.loadedImage)

        try MediaFixtures.png(300, 150, at: url)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(0.5)
        XCTAssertEqual(log.count, 0, "inside the minute the file is not even looked at, and nothing is reported")
        XCTAssertNil(attachment.loadedImage)

        // The minute is kept by the shared cache; clearing its record is what its passing does.
        NativeMediaImageCache.shared.clearFailure(local(source))
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 })
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertFalse(NativeMediaImageCache.shared.isRecentlyFailed(local(source)))
    }

    func testI17_FifteenStartsUseUpTheAttachmentAndInvalidatingRenewsIt() throws {
        let url = fileURL("budget.png")
        let source = url.absoluteString
        let attachment = image(source)
        NativeMediaImageCache.shared.recordFailure(local(source))
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        for _ in 0..<15 { attachment.beginLoadingIfNeeded() }
        NativeMediaImageCache.shared.clearFailure(local(source))
        try MediaFixtures.png(300, 150, at: url)
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(0.6)
        XCTAssertEqual(log.count, 0, "the sixteenth start does nothing, although the file is there and nothing blocks it")
        XCTAssertNil(attachment.loadedImage)

        attachment.invalidateLoadedImage()
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 })
        XCTAssertNotNil(attachment.loadedImage)
    }

    func testI18_InvalidatingDropsThePictureSilentlyAndAsksForANewView() throws {
        let attachment = try loaded(300, 150)
        let notes = SizeChangeLog(source: attachment.source)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.invalidateLoadedImage()
        XCTAssertNil(attachment.loadedImage)
        XCTAssertNil(attachment.loadedFingerprint)
        XCTAssertTrue(attachment.needsViewRebuild)
        XCTAssertEqual(log.count, 0)
        XCTAssertEqual(notes.count, 0)
        XCTAssertNotNil(attachment.onLoad, "the callback is left in place")
        // The size stays remembered, so the reserved size does not fall back to the placeholder.
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertEqual(attachment.makeView(width: 312).frame, CGRect(x: 0, y: 0, width: 312, height: 200),
                       "the view is the placeholder again")
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 })
        XCTAssertNotNil(attachment.loadedImage)
        XCTAssertTrue(attachment.needsViewRebuild, "only the host clears the flag")
    }

    func testI19_ALoadOvertakenByInvalidatingReportsNothing() throws {
        let url = try MediaFixtures.png(300, 150, at: fileURL())
        let attachment = image(url.absoluteString)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        attachment.invalidateLoadedImage()
        MediaFixtures.spin(1.0)
        XCTAssertEqual(log.count, 0, "the overtaken load neither sets the picture nor calls onLoad")
        XCTAssertNil(attachment.loadedImage)
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { log.count > 0 })
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
    }

    func testI20_RelativeSourceIsReadFromTheChatsWorkspace() throws {
        try MediaFixtures.png(300, 150, at: MediaFixtures.sessionFolder(session).appendingPathComponent("sub dir/pic.png"))
        let attachment = image("./sub dir/pic.png", sessionId: session)
        let canonical = "senko://workspace/sub%20dir/pic.png"
        let notes = SizeChangeLog(source: canonical)
        let log = load(attachment)
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(attachment.loadedFingerprint, senkoMediaCacheKey(for: canonical, sessionID: session))
        XCTAssertEqual(attachment.loadedFingerprint?.hasPrefix(session + "|" + canonical + "|"), true)
        XCTAssertGreaterThanOrEqual(notes.count, 1, "announced under the canonical source")
        // The same link in another chat is another file: nothing is taken over from this one.
        let other = image("./sub dir/pic.png", sessionId: session + "-other")
        let otherLog = LoadLog()
        other.onLoad = { otherLog.note() }
        other.beginLoadingIfNeeded()
        XCTAssertNil(other.loadedImage)
        other.invalidateLoadedImage()
    }

    func testI21_SandboxFileWrittenLaterIsPickedUpWithoutAnotherCall() throws {
        let attachment = image("senko://workspace/soon.png", sessionId: session)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(0.4)
        XCTAssertEqual(log.count, 0, "a missing sandbox file is not reported while tries are left")
        try MediaFixtures.png(300, 150, at: MediaFixtures.sessionFolder(session).appendingPathComponent("soon.png"))
        XCTAssertTrue(MediaFixtures.spin(until: 6) { log.count > 0 }, "tried again about a second after each miss")
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
        XCTAssertFalse(NativeMediaImageCache.shared.isRecentlyFailed("senko://workspace/soon.png"),
                       "sandbox misses are never put on the one-minute list")
    }

    func testI22_SandboxFileThatNeverComesIsReportedOnceAfterFifteenTries() {
        let attachment = image("senko://workspace/never.png", sessionId: session)
        let log = LoadLog()
        attachment.onLoad = { log.note() }
        XCTAssertEqual(ImageAttachment.retryDelay, 1, "the app waits one second between tries")
        // The same fifteen tries, a fifth of a second apart.
        let wait: TimeInterval = 0.2
        ImageAttachment.retryDelay = wait
        defer { ImageAttachment.retryDelay = 1 }
        let start = Date()
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 40) { log.count > 0 })
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThan(elapsed, 13.5 * wait, "fourteen waits lie between the fifteen tries")
        XCTAssertLessThan(elapsed, 30 * wait)
        MediaFixtures.spin(1.5 * wait)
        XCTAssertEqual(log.count, 1)
        XCTAssertNil(attachment.loadedImage)
        attachment.beginLoadingIfNeeded()
        MediaFixtures.spin(1.5 * wait)
        XCTAssertEqual(log.count, 1, "used up: later calls do nothing")
    }

    func testI23_DataLinkLoads() {
        let source = "data:image/png;base64," + MediaFixtures.pngData(60, 40).base64EncodedString()
        let attachment = image(source)
        let log = load(attachment)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 60, height: 40))
        XCTAssertEqual(bounds(attachment, 330), CGRect(x: 0, y: 0, width: 72, height: 52))
        XCTAssertEqual(attachment.loadedFingerprint, source)
    }

    /// Fixed after the rewrite (known bug 13 of chat-markdown-media-attachments.md): a `data:` picture's size
    /// is remembered for this launch only; the link, which is the picture itself, is not saved with the sizes.
    func testI23_ADataLinksSizeIsNotSavedAcrossLaunches() {
        let source = "data:image/png;base64," + MediaFixtures.pngData(61, 41).base64EncodedString()
        let attachment = image(source)
        load(attachment)
        XCTAssertEqual(NativeMediaImageCache.shared.size(forSource: source), CGSize(width: 61, height: 41),
                       "remembered while the app runs")
        let file = MediaFixtures.pngData(62, 42)
        NativeMediaImageCache.shared.recordSize(CGSize(width: 62, height: 42), forSource: "file:///made-up/\(file.count).png")
        let saved = UserDefaults.standard.dictionary(forKey: "SenkoImageSizes_v1") ?? [:]
        XCTAssertNotNil(saved["file:///made-up/\(file.count).png"], "precondition: other sizes are saved")
        XCTAssertFalse(saved.keys.contains { $0.hasPrefix("data:") }, "no inline picture is in the preferences")
    }

    func testI24_RemoteLinkLoadsThroughTheSystemLoader() throws {
        let source = "https://media-contract.invalid/" + UUID().uuidString + "/remote.png"
        MediaStubProtocol.responses[source] = .success(MediaFixtures.pngData(300, 150))
        URLProtocol.registerClass(MediaStubProtocol.self)
        defer {
            URLProtocol.unregisterClass(MediaStubProtocol.self)
            MediaStubProtocol.responses[source] = nil
        }
        let attachment = image(source)
        let notes = SizeChangeLog(source: source)
        let log = load(attachment)
        MediaFixtures.spin(0.2)
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(attachment.loadedImage?.size, CGSize(width: 300, height: 150))
        XCTAssertEqual(attachment.loadedFingerprint, source)
        XCTAssertEqual(notes.count, 1, "a remote picture's header is not read ahead, so only the takeover is announced")
    }

    func testI25_RemoteFailureReportsOnceAndIsNotRetriedForAMinute() throws {
        let source = "https://media-contract.invalid/" + UUID().uuidString + "/broken.png"
        MediaStubProtocol.responses[source] = .failure(URLError(.cannotConnectToHost))
        URLProtocol.registerClass(MediaStubProtocol.self)
        defer {
            URLProtocol.unregisterClass(MediaStubProtocol.self)
            MediaStubProtocol.responses[source] = nil
            NativeMediaImageCache.shared.clearFailure(source)
        }
        let attachment = image(source)
        let log = load(attachment)
        XCTAssertEqual(log.count, 1)
        XCTAssertNil(attachment.loadedImage)
        XCTAssertTrue(NativeMediaImageCache.shared.isRecentlyFailed(source))
        let requests = MediaStubProtocol.requestCount(source)
        attachment.beginLoadingIfNeeded()
        image(source).beginLoadingIfNeeded()
        MediaFixtures.spin(0.5)
        XCTAssertEqual(MediaStubProtocol.requestCount(source), requests, "no new request from this or another attachment")
        XCTAssertEqual(log.count, 1)
    }

    // MARK: I30–I36 Views

    func testI30_PlaceholderViewIsAGreyBoxWithAPhotoIconAndTheFileName() {
        let attachment = image("senko://workspace/folder/My Photo.png?v=2")
        let view = attachment.makeView(width: 328)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertTrue(view.gestureRecognizers?.isEmpty ?? true)
        let box = view.subviews[0]
        XCTAssertEqual(box.frame, CGRect(x: 0, y: 0, width: 328, height: 200))
        XCTAssertEqual(box.backgroundColor, .secondarySystemBackground)
        XCTAssertEqual(box.layer.cornerRadius, 8)
        XCTAssertTrue(box.clipsToBounds)
        XCTAssertEqual(box.subviews.count, 2)
        let icon = try? XCTUnwrap(box.subviews.compactMap { $0 as? UIImageView }.first)
        XCTAssertEqual(icon?.image, MediaFixtures.symbol("photo", 32, .light))
        XCTAssertEqual(icon?.tintColor, .tertiaryLabel)
        XCTAssertEqual(icon?.center, CGPoint(x: 164, y: 88))
        let label = try? XCTUnwrap(box.subviews.compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(label?.text, "My Photo.png?v=2")
        XCTAssertEqual(label?.font, .systemFont(ofSize: 12))
        XCTAssertEqual(label?.textColor, .secondaryLabel)
        XCTAssertEqual(label?.textAlignment, .center)
        XCTAssertEqual(label?.frame.minX, 8)
        XCTAssertEqual(label?.frame.width, 312)
        XCTAssertEqual(label?.frame.height, 16)
        XCTAssertEqual(label?.frame.minY ?? 0, (icon?.frame.maxY ?? 0) + 8, accuracy: 0.01)
        XCTAssertTrue(MediaFixtures.descendants(of: view).allSatisfy { ($0.gestureRecognizers ?? []).isEmpty },
                      "a placeholder does nothing when tapped")
    }

    func testI31_PlaceholderViewIsAsWideAsAskedButItsBoxStopsAtFourHundred() {
        let view = image("plain-name.png").makeView(width: 600)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 600, height: 200))
        XCTAssertEqual(view.subviews[0].frame, CGRect(x: 0, y: 0, width: 400, height: 200))
        XCTAssertEqual(view.subviews[0].subviews.compactMap { $0 as? UILabel }.first?.text, "plain-name.png")
    }

    func testI32_LoadedViewIsAShadowedRoundedPictureInsideASixPointMargin() throws {
        let attachment = try loaded(300, 150)
        let view = attachment.makeView(width: 312)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 312, height: 162))
        XCTAssertEqual(view.frame.size, bounds(attachment, 330).size, "the view is exactly the reserved size")
        XCTAssertEqual(view.backgroundColor, .clear)
        XCTAssertFalse(view.clipsToBounds)
        XCTAssertEqual(view.subviews.count, 1)
        let shadow = view.subviews[0]
        XCTAssertEqual(shadow.frame, CGRect(x: 6, y: 6, width: 300, height: 150))
        XCTAssertEqual(shadow.layer.shadowOpacity, 0.15)
        XCTAssertEqual(shadow.layer.shadowRadius, 4)
        XCTAssertEqual(shadow.layer.shadowOffset, CGSize(width: 0, height: 2))
        XCTAssertEqual(shadow.layer.shadowColor, UIColor.black.cgColor)
        XCTAssertEqual(shadow.layer.shadowPath?.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 300, height: 150))
        XCTAssertFalse(shadow.clipsToBounds)
        XCTAssertEqual(shadow.subviews.count, 1)
        let picture = try XCTUnwrap(shadow.subviews[0] as? UIImageView)
        XCTAssertTrue(picture.image === attachment.loadedImage)
        XCTAssertEqual(picture.frame, CGRect(x: 0, y: 0, width: 300, height: 150))
        XCTAssertEqual(picture.contentMode, .scaleAspectFit)
        XCTAssertEqual(picture.backgroundColor, .black)
        XCTAssertEqual(picture.layer.cornerRadius, 8)
        XCTAssertTrue(picture.clipsToBounds)
        XCTAssertTrue(picture.isUserInteractionEnabled)
    }

    func testI33_LoadedViewFollowsTheAskedWidthWithTheSameRuleAsTheReservedSize() throws {
        let attachment = try loaded(1000, 500)
        XCTAssertEqual(attachment.makeView(width: 328).frame, CGRect(x: 0, y: 0, width: 328, height: 170))
        XCTAssertEqual(attachment.makeView(width: 330).frame, CGRect(x: 0, y: 0, width: 330, height: 171),
                       "the view does not round the width to a step of four as the reserved size does")
        XCTAssertEqual(attachment.makeView(width: 1000).frame, CGRect(x: 0, y: 0, width: 400, height: 206))
        XCTAssertEqual(attachment.makeView(width: 20).frame, CGRect(x: 0, y: 0, width: 52, height: 32))
    }

    func testI34_EveryCallBuildsANewViewWithOneTapRecogniserThatHasNoDelegate() throws {
        let attachment = try loaded(300, 150)
        let first = attachment.makeView(width: 312)
        let second = attachment.makeView(width: 312)
        XCTAssertFalse(first === second)
        let picture = try XCTUnwrap(first.subviews[0].subviews[0] as? UIImageView)
        XCTAssertEqual(picture.gestureRecognizers?.count, 1)
        let tap = try XCTUnwrap(picture.gestureRecognizers?.first as? UITapGestureRecognizer)
        XCTAssertNil(tap.delegate)
        XCTAssertEqual(tap.numberOfTapsRequired, 1)
        XCTAssertTrue(tap.cancelsTouchesInView)
        XCTAssertTrue(first.gestureRecognizers?.isEmpty ?? true)
        XCTAssertTrue(first.subviews[0].gestureRecognizers?.isEmpty ?? true)
    }

    func testI35_TapInAMessagePostsTheGalleryRequestWithTheSourceAsWritten() throws {
        let message = UUID()
        let url = try MediaFixtures.png(300, 150, at: MediaFixtures.sessionFolder(session).appendingPathComponent("tap.png"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let attachment = image("./tap.png", messageId: message, sessionId: session)
        load(attachment)
        let window = host()
        let view = attachment.makeView(width: 312)
        window.controller.view.addSubview(view)
        let taps = GalleryTapLog()
        let tap = try XCTUnwrap(view.subviews[0].subviews[0].gestureRecognizers?.first)
        MediaFixtures.tap(tap)
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.messages, [message])
        XCTAssertEqual(taps.sources, ["./tap.png"])
        XCTAssertTrue(taps.allOnMain)
        XCTAssertNil(window.controller.presentedViewController, "nothing is presented by the attachment itself")
    }

    func testI36_TapOutsideAMessagePresentsTheSinglePicturePreviewOverTheScreen() throws {
        let attachment = try loaded(300, 150)
        let window = host()
        let view = attachment.makeView(width: 312)
        window.controller.view.addSubview(view)
        let taps = GalleryTapLog()
        let tap = try XCTUnwrap(view.subviews[0].subviews[0].gestureRecognizers?.first)
        MediaFixtures.tap(tap)
        XCTAssertEqual(taps.count, 0)
        let presented = try XCTUnwrap(window.controller.presentedViewController)
        XCTAssertTrue(presented is UIHostingController<ScrollRestoringDismissWrapper<ImagePreviewView>>)
        XCTAssertEqual(presented.modalPresentationStyle, .overFullScreen)
        XCTAssertEqual(presented.modalTransitionStyle, .crossDissolve)
    }

    func testI37_AViewKeepsTheMessageItWasBuiltWith() throws {
        let attachment = try loaded(300, 150)
        let window = host()
        let view = attachment.makeView(width: 312)
        window.controller.view.addSubview(view)
        attachment.messageId = UUID()
        let taps = GalleryTapLog()
        MediaFixtures.tap(try XCTUnwrap(view.subviews[0].subviews[0].gestureRecognizers?.first))
        XCTAssertEqual(taps.count, 0, "the view was built before the message was known, so it still opens the single preview")
        XCTAssertNotNil(window.controller.presentedViewController)
    }

    func testI38_TapOnAViewThatIsInNoViewControllerDoesNothing() throws {
        let attachment = try loaded(300, 150)
        let loose = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        loose.isHidden = false
        defer { loose.isHidden = true }
        let view = attachment.makeView(width: 312)
        loose.addSubview(view)
        MediaFixtures.tap(try XCTUnwrap(view.subviews[0].subviews[0].gestureRecognizers?.first))
        XCTAssertNil(loose.rootViewController)
    }
}

/// Answers requests for registered addresses from memory; everything else is left to the system.
final class MediaStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: [String: Result<Data, URLError>] = [:]
    nonisolated(unsafe) private static var counts: [String: Int] = [:]

    static var responses: [String: Result<Data, URLError>] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    static func requestCount(_ address: String) -> Int {
        lock.lock(); defer { lock.unlock() }
        return counts[address] ?? 0
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let address = request.url?.absoluteString else { return false }
        return responses[address] != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let answer = Self.responses[url.absoluteString] else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.lock()
        Self.counts[url.absoluteString, default: 0] += 1
        Self.lock.unlock()
        switch answer {
        case .success(let data):
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "image/png"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
