import UIKit
import XCTest
@testable import Senko

/// Contract shared by the media attachments and the code block's two holes, written against
/// `docs/cleanroom/ios/chat-markdown-media-attachments.md`. Test names carry the rule ids of that spec:
/// RF the review-focus tests (the attachments inside the chat text view), X what all kinds share, C the code block.
/// The rules of each kind are in `ChatMarkdownImageContractTests`, `ChatMarkdownVideoContractTests`,
/// `ChatMarkdownAudioContractTests` and `ChatMarkdownMathContractTests`.
@MainActor
final class ChatMarkdownMediaContractTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    private var folder: URL!
    private var windows: [UIWindow] = []
    private var session: String!

    override func setUp() async throws {
        folder = try MediaFixtures.folder()
        session = "media-contract-" + UUID().uuidString
    }

    override func tearDown() async throws {
        for window in windows { window.isHidden = true }
        windows = []
        try? FileManager.default.removeItem(at: folder)
        MediaFixtures.removeSession(session)
    }

    // MARK: Helpers

    @MainActor private struct Hosted {
        let scroll: UIScrollView
        let text: SelectableMarkdownTextView
    }

    /// The chat text view, 360 points wide, inside a scroll view that is scrolled down by 120 points.
    private func hosted(_ markdown: String, session: String? = nil) -> Hosted {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        windows.append(window)
        let scroll = UIScrollView(frame: window.bounds)
        scroll.contentSize = CGSize(width: 390, height: 4000)
        window.addSubview(scroll)
        let text = SelectableMarkdownTextView()
        text.frame = CGRect(x: 0, y: 0, width: 360, height: 2000)
        scroll.addSubview(text)
        window.isHidden = false
        let rendered = renderMarkdownBlocks(MarkdownContent(markdown).blocks)
        if let session { rendered.stampCardContext(messageId: nil, sessionId: session) }
        text.attributedText = rendered
        text.layoutIfNeeded()
        text.updateAttachmentViews()
        scroll.contentOffset = CGPoint(x: 0, y: 120)
        return Hosted(scroll: scroll, text: text)
    }

    private func attachment<T: NSTextAttachment>(_ type: T.Type, in text: SelectableMarkdownTextView) throws -> T {
        var found: T?
        let storage = text.attributedText ?? NSAttributedString()
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if found == nil, let match = value as? T { found = match }
        }
        return try XCTUnwrap(found)
    }

    private func labels(in view: UIView) -> [String] {
        MediaFixtures.descendants(of: view).compactMap { ($0 as? UILabel)?.text }
    }

    private func pictureView(showing image: UIImage?, in view: UIView) -> UIImageView? {
        guard let image else { return nil }
        return MediaFixtures.descendants(of: view).compactMap { $0 as? UIImageView }.first { $0.image === image }
    }

    /// The direct subview of the text view that holds `view`.
    private func hostedRoot(of view: UIView, in text: UIView) -> UIView {
        var current = view
        while let parent = current.superview, parent !== text { current = parent }
        return current
    }

    // MARK: RF3 Missing files, then a later load

    func testRF3_MissingSandboxPictureKeepsItsReservedPlaceAndIsReplacedWhenTheFileArrivesWithoutMovingTheList() throws {
        // A name of its own: the size of a source seen before is remembered across chats and launches (I5).
        let file = "late-" + UUID().uuidString + ".png"
        let made = hosted("Before the picture.\n\n![photo](senko://workspace/\(file))\n\nAfter the picture.", session: session)
        let picture = try attachment(ImageAttachment.self, in: made.text)
        XCTAssertEqual(picture.sessionId, session)
        MediaFixtures.spin(1.3)
        XCTAssertNil(picture.loadedImage)
        XCTAssertEqual(MediaFixtures.bounds(picture, 360).size, CGSize(width: 360, height: 200))
        let name = try XCTUnwrap(MediaFixtures.descendants(of: made.text).first { ($0 as? UILabel)?.text == file })
        let placeholder = hostedRoot(of: name, in: made.text)
        XCTAssertEqual(placeholder.frame.size, CGSize(width: 360, height: 200), "the placeholder fills the reserved box")
        XCTAssertEqual(made.scroll.contentOffset, CGPoint(x: 0, y: 120))

        // The file arrives; nobody calls anything.
        try MediaFixtures.png(300, 150, at: MediaFixtures.sessionFolder(session).appendingPathComponent(file))
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.pictureView(showing: picture.loadedImage, in: made.text) != nil },
                      "the loaded picture takes the placeholder's place")
        MediaFixtures.spin(0.3)
        XCTAssertFalse(labels(in: made.text).contains(file), "the placeholder is gone")
        XCTAssertNil(placeholder.superview)
        let shown = try XCTUnwrap(pictureView(showing: picture.loadedImage, in: made.text))
        XCTAssertEqual(hostedRoot(of: shown, in: made.text).frame.size, CGSize(width: 312, height: 162))
        XCTAssertEqual(MediaFixtures.bounds(picture, 360).size, CGSize(width: 312, height: 162))
        XCTAssertEqual(made.scroll.contentOffset, CGPoint(x: 0, y: 120), "nothing scrolled the list")
    }

    func testRF3_LocalPictureThatFailedThenLoadedHasItsFinalSizeAndShowsOnTheNextRebuild() throws {
        let url = folder.appendingPathComponent("failed-first.png")
        let source = url.absoluteString
        // A local file's failure is kept under the chat's own key (fix round 1).
        let failure = senkoMediaCacheKey(for: source, sessionID: nil)
        defer { NativeMediaImageCache.shared.clearFailure(failure) }
        let made = hosted("Before the picture.\n\n![photo](\(source))\n\nAfter the picture.")
        let picture = try attachment(ImageAttachment.self, in: made.text)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { NativeMediaImageCache.shared.isRecentlyFailed(failure) },
                      "the host started the load when it built the view")
        MediaFixtures.spin(0.4)
        XCTAssertTrue(labels(in: made.text).contains("failed-first.png"), "the placeholder stays after the failure")

        try MediaFixtures.png(300, 150, at: url)
        NativeMediaImageCache.shared.clearFailure(failure)
        picture.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 10) { picture.loadedImage != nil })
        MediaFixtures.spin(0.4)
        XCTAssertEqual(MediaFixtures.bounds(picture, 360).size, CGSize(width: 312, height: 162))
        XCTAssertEqual(made.scroll.contentOffset, CGPoint(x: 0, y: 120), "nothing scrolled the list")
        made.text.clearAllAttachmentViews()
        made.text.updateAttachmentViews()
        XCTAssertNotNil(pictureView(showing: picture.loadedImage, in: made.text))
        XCTAssertFalse(labels(in: made.text).contains("failed-first.png"))
    }

    func testRF3_MissingSandboxVideoKeepsItsReservedPlaceAndALaterLoadReplacesItWithoutMovingTheList() throws {
        let file = "late-" + UUID().uuidString + ".mp4"
        let made = hosted("Before the clip.\n\n![clip](senko://workspace/\(file))\n\nAfter the clip.", session: session)
        let clip = try attachment(VideoAttachment.self, in: made.text)
        XCTAssertEqual(clip.sessionId, session)
        MediaFixtures.spin(1.0)
        XCTAssertNil(clip.thumbnail)
        XCTAssertEqual(MediaFixtures.bounds(clip, 360).size, CGSize(width: 360, height: 200))
        let name = try XCTUnwrap(MediaFixtures.descendants(of: made.text).first { ($0 as? UILabel)?.text == file })
        let placeholder = hostedRoot(of: name, in: made.text)
        XCTAssertEqual(placeholder.frame.size, CGSize(width: 360, height: 200))

        // The file arrives; the next pass of the host asks for the load again.
        try MediaFixtures.writeMovie(320, 180, at: MediaFixtures.sessionFolder(session).appendingPathComponent(file))
        clip.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 30) { self.pictureView(showing: clip.thumbnail, in: made.text) != nil },
                      "the thumbnail takes the placeholder's place")
        MediaFixtures.spin(0.3)
        XCTAssertNil(placeholder.superview)
        let shown = try XCTUnwrap(pictureView(showing: clip.thumbnail, in: made.text))
        XCTAssertEqual(hostedRoot(of: shown, in: made.text).frame.size, CGSize(width: 360, height: 226.5))
        XCTAssertEqual(labels(in: made.text).filter { $0 == file }.count, 1, "now the caption under the thumbnail")
        XCTAssertEqual(made.scroll.contentOffset, CGPoint(x: 0, y: 120), "nothing scrolled the list")
    }

    func testRF3_MissingSoundShowsItsCardAtTheReservedSize() throws {
        let source = folder.appendingPathComponent("missing-sound.mp3").absoluteString
        let made = hosted("Before the sound.\n\n![sound](\(source))\n\nAfter the sound.")
        let sound = try attachment(AudioAttachment.self, in: made.text)
        MediaFixtures.spin(0.8)
        XCTAssertEqual(MediaFixtures.bounds(sound, 360).size, CGSize(width: 360, height: 70))
        let name = try XCTUnwrap(MediaFixtures.descendants(of: made.text).first { ($0 as? UILabel)?.text == "missing-sound.mp3" })
        XCTAssertEqual(hostedRoot(of: name, in: made.text).frame.size, CGSize(width: 360, height: 70))
        XCTAssertTrue(labels(in: made.text).contains("--:--"))
        XCTAssertEqual(made.scroll.contentOffset, CGPoint(x: 0, y: 120))
    }

    // MARK: X What all four kinds share

    func testX1_EveryKindDrawsNothingThroughTheTextSystemAndLeavesTheStoredBoundsAtZero() {
        let all: [NSTextAttachment] = [
            ImageAttachment(source: "a.png", theme: theme), VideoAttachment(source: "a.mp4", theme: theme),
            AudioAttachment(source: "a.mp3", theme: theme), MathAttachment(latex: "x", isBlock: true, theme: theme),
        ]
        XCTAssertEqual(all.map { String(describing: type(of: $0)) },
                       ["ImageAttachment", "VideoAttachment", "AudioAttachment", "MathAttachment"])
        for one in all {
            XCTAssertEqual(one.image?.size, CGSize(width: 1, height: 1))
            XCTAssertEqual(one.bounds, .zero)
            XCTAssertNil(one.contents)
            XCTAssertNil(one.fileType)
            XCTAssertTrue(one is any AttachmentViewProviding)
            _ = MediaFixtures.bounds(one, 330)
            XCTAssertEqual(one.bounds, .zero, "answering a size request stores nothing")
        }
    }

    func testX2_TheContainerAndThePositionArgumentsDoNotChangeTheReservedSize() {
        let attachment = ImageAttachment(source: folder.appendingPathComponent("none.png").absoluteString, theme: theme)
        let container = NSTextContainer(size: CGSize(width: 100, height: 20))
        container.lineFragmentPadding = 17
        XCTAssertEqual(MediaFixtures.bounds(attachment, 330, container: container), MediaFixtures.bounds(attachment, 330))
        let sound = AudioAttachment(source: "a.mp3", theme: theme)
        XCTAssertEqual(MediaFixtures.bounds(sound, 330, container: container), CGRect(x: 0, y: 0, width: 330, height: 70))
        let clip = VideoAttachment(source: folder.appendingPathComponent("none.mp4").absoluteString, theme: theme)
        XCTAssertEqual(MediaFixtures.bounds(clip, 330, container: container), CGRect(x: 0, y: 0, width: 330, height: 200))
    }

    // MARK: C The code block's two holes

    func testC1_CodeBlockIsATextAttachmentHoldingItsCodeLanguageAndTheme() {
        let block = CodeBlockAttachment(code: "let x = 1", language: "swift", theme: theme)
        XCTAssertTrue((block as AnyObject) is NSTextAttachment)
        XCTAssertEqual(block.code, "let x = 1")
        XCTAssertEqual(block.language, "swift")
        XCTAssertEqual(block.theme.baseFontSize, 16)
        block.code = "let x = 2"
        XCTAssertEqual(block.code, "let x = 2", "the code can be replaced while a reply streams")
        XCTAssertNil(CodeBlockAttachment(code: "", language: nil, theme: theme).language)
    }

    func testC2_CodeBlockInitialiserStoresEveryArgumentAndStartsAsAnEmptyAttachment() {
        let quoted = CodeBlockAttachment(code: "a", language: "c", theme: SelectableMarkdownTheme(baseFontSize: 20),
                                         quoteDepth: 2, contentFingerprint: 77)
        XCTAssertEqual(quoted.language, "c")
        XCTAssertEqual(quoted.theme.baseFontSize, 20)
        XCTAssertEqual(quoted.quoteDepth, 2)
        XCTAssertEqual(quoted.leftInset, 26)
        XCTAssertEqual(quoted.contentFingerprint, 77)
        XCTAssertEqual(quoted.blockIndex, 0)
        XCTAssertNil(quoted.contents)
        XCTAssertNil(quoted.fileType)
        XCTAssertEqual(quoted.image?.size, CGSize(width: 1, height: 1))
        let plain = CodeBlockAttachment(code: "a", language: nil, theme: theme)
        XCTAssertEqual(plain.quoteDepth, 0)
        XCTAssertEqual(plain.contentFingerprint, 0)
        XCTAssertEqual(plain.leftInset, 0)
    }

    func testC3_CodeBlockStillReservesAndBuildsItsCard() {
        let block = CodeBlockAttachment(code: "let x = 1", language: "swift", theme: theme, quoteDepth: 1)
        let reserved = MediaFixtures.bounds(block, 330)
        XCTAssertEqual(reserved.origin, .zero)
        XCTAssertEqual(reserved.width, 330)
        let view = block.makeView(width: 330)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 330, height: reserved.height))
        XCTAssertEqual(view.subviews.first?.frame.minX, 13)
        XCTAssertEqual(view.subviews.first?.frame.width, 317)
        XCTAssertEqual(MediaFixtures.descendants(of: view).compactMap { ($0 as? UILabel)?.text }, ["swift"])
        XCTAssertEqual(MediaFixtures.descendants(of: view).compactMap { ($0 as? UITextView)?.text }, ["let x = 1"])
    }
}
