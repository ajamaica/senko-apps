import AVFoundation
import UIKit

/// A video inside a chat reply: one attachment character in the text.
///
/// It shows a still of the first frame with a play mark; a tap opens the full-screen player. Until the still is
/// there it shows a grey box. Spec: `docs/cleanroom/ios/chat-markdown-media-attachments.md`, rules V.
final class VideoAttachment: NSTextAttachment, ChatScopedAttachment {
    /// The link as the reply wrote it. Sizes are remembered under exactly this text.
    let source: String
    let theme: SelectableMarkdownTheme
    /// The chat whose files a `senko` link is read from, looked at when a load starts. Nil means the active chat.
    var sessionId: String?
    private(set) var thumbnail: UIImage?
    /// Called on the main thread at the end of every load that had a file to look at, with or without a still.
    var onLoad: (() -> Void)?

    private var loadRunning = false
    /// The file `thumbnail` was made from; what a tap plays.
    private var stillFile: URL?

    private enum Shape {
        /// The row under the still, with the film mark and the file name.
        static let captionRow: CGFloat = 24
        static let stillPixels = CGSize(width: 400, height: 400)
    }

    private struct Outcome: @unchecked Sendable {
        let file: URL
        let still: UIImage?
    }

    /// Carries the attachment past the background work. Nothing there touches it; its state is used again only
    /// back on the main thread.
    private struct Waiting: @unchecked Sendable {
        let attachment: VideoAttachment
    }

    init(source: String, theme: SelectableMarkdownTheme, sessionId: String? = nil) {
        self.source = source
        self.theme = theme
        self.sessionId = sessionId
        super.init(data: nil, ofType: nil)
        image = ChatMediaParts.blankPixel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("VideoAttachment is never archived") }

    // MARK: Size

    /// How high a frame of `frame` points is shown when `width` points are on offer.
    private func stillHeight(for frame: CGSize, width: CGFloat) -> CGFloat {
        let across = min(width, ChatMediaParts.widestPicture)
        return min(across * frame.height / max(frame.width, 1), ChatMediaParts.tallestPicture())
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint, characterIndex charIndex: Int
    ) -> CGRect {
        let line = lineFrag.width
        var frame = thumbnail?.size
        if frame == nil, let remembered = NativeMediaImageCache.shared.size(forSource: source), remembered.width > 0 {
            frame = remembered
        }
        guard let frame else { return CGRect(x: 0, y: 0, width: line, height: ChatMediaParts.waitingHeight) }
        return CGRect(x: 0, y: 0, width: line, height: stillHeight(for: frame, width: line) + Shape.captionRow)
    }

    // MARK: Loading

    func beginLoadingIfNeeded() {
        guard thumbnail == nil, !loadRunning else { return }
        loadRunning = true
        let written = source
        let chat = sessionId
        // The load is never cancelled and always applied; it keeps the attachment alive until then.
        let waiting = Waiting(attachment: self)
        Task.detached(priority: .userInitiated) {
            let outcome = await VideoAttachment.makeStill(source: written, chat: chat)
            await MainActor.run { waiting.attachment.loadEnded(outcome) }
        }
    }

    private func loadEnded(_ outcome: Outcome?) {
        loadRunning = false
        // No file to look at: nothing to report. A later call looks again.
        guard let outcome else { return }
        thumbnail = outcome.still
        stillFile = outcome.still == nil ? nil : outcome.file
        onLoad?()
        if outcome.still != nil {
            NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: source)
        }
    }

    // Off the main thread from here to the next mark.

    private static func movieFile(source: String, chat: String?) -> URL? {
        guard let address = URL(string: source) else { return nil }
        guard address.scheme == "senko" else { return checkedMediaLinkOffMain(address, sessionId: chat) }
        return resolveSenkoFileURLForNativeText(url: address, sessionId: chat)
    }

    private static func makeStill(source: String, chat: String?) async -> Outcome? {
        guard let file = movieFile(source: source, chat: chat) else { return nil }
        let cache = NativeMediaImageCache.shared
        let movie = AVURLAsset(url: file)
        if cache.size(forSource: source) == nil, let shown = await shownSize(of: movie) {
            // Known before the still is made, so the reply can reserve the final room early.
            cache.recordSize(shown, forSource: source)
            imgLogger.info("video is \(Int(shown.width))x\(Int(shown.height)): \(ImageAttachment.shortSrc(source))")
            await MainActor.run {
                NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: source)
            }
        }
        let camera = AVAssetImageGenerator(asset: movie)
        camera.appliesPreferredTrackTransform = true
        camera.maximumSize = Shape.stillPixels
        guard let frame = try? await camera.image(at: .zero).image else { return Outcome(file: file, still: nil) }
        let still = UIImage(cgImage: frame)
        cache.recordSize(still.size, forSource: source)
        return Outcome(file: file, still: still)
    }

    /// The size the first video track is shown at, with its rotation applied.
    private static func shownSize(of movie: AVURLAsset) async -> CGSize? {
        guard let track = try? await movie.loadTracks(withMediaType: .video).first,
            let (natural, turn) = try? await track.load(.naturalSize, .preferredTransform)
        else { return nil }
        // The upright box around the turned frame: a quarter turn swaps the sides, any other angle widens both.
        let shown = CGRect(origin: .zero, size: natural).applying(turn).standardized.size
        return shown.width > 0 && shown.height > 0 ? shown : nil
    }

    // MARK: View

    func makeView(width: CGFloat) -> UIView {
        let name = ChatMediaParts.fileName(of: source)
        let playMark = ChatMediaParts.symbol("play.circle.fill", size: 44)
        guard let still = thumbnail else {
            // Nothing to tap here: without a still there is no file known to play.
            return ChatMediaParts.waitingView(width: width, icon: playMark, caption: name)
        }
        let across = min(width, ChatMediaParts.widestPicture)
        let down = stillHeight(for: still.size, width: width)
        let frame = CGRect(x: 0, y: 0, width: across, height: down)

        let outer = UIView(frame: CGRect(x: 0, y: 0, width: width, height: down + Shape.captionRow))
        outer.backgroundColor = .clear
        outer.isUserInteractionEnabled = true

        let picture = UIImageView(image: still)
        picture.frame = frame
        picture.contentMode = .scaleAspectFill
        // style: exception (Camera and media overlays: the video tile in a message)
        picture.layer.cornerRadius = 8
        picture.clipsToBounds = true
        outer.addSubview(picture)

        // Darkens the frame so the white play mark shows on a bright one.
        let shade = UIView(frame: frame)
        // style: exception (Camera and media overlays: the video tile in a message)
        shade.backgroundColor = UIColor.black.withAlphaComponent(0.3)
        // style: exception (Camera and media overlays: the video tile in a message)
        shade.layer.cornerRadius = 8
        shade.clipsToBounds = true
        outer.addSubview(shade)

        let play = UIImageView(image: playMark)
        // style: exception (Camera and media overlays: the video tile in a message)
        play.tintColor = UIColor.white.withAlphaComponent(0.9)
        play.sizeToFit()
        play.center = CGPoint(x: across / 2, y: down / 2)
        outer.addSubview(play)

        let film = UIImageView(image: ChatMediaParts.symbol("film", size: 10))
        // style: exception (Camera and media overlays: the video tile in a message)
        film.tintColor = .secondaryLabel
        film.frame = CGRect(x: 0, y: down + 6, width: 14, height: 12)
        outer.addSubview(film)

        let caption = ChatMediaParts.smallCaption(name)
        caption.lineBreakMode = .byTruncatingMiddle
        caption.frame = CGRect(x: 18, y: down + 4, width: across - 18, height: 16)
        outer.addSubview(caption)

        // The tap plays the file this view's still came from, whatever the attachment holds later.
        if let file = stillFile {
            outer.addGestureRecognizer(ChatMediaTap { tapped in
                ChatMediaParts.presentOverScreen(from: tapped) { SenkoVideoFullscreenPlayer(fileURL: file) }
            })
        }
        return outer
    }
}
