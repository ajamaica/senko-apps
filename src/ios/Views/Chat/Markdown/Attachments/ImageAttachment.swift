import ImageIO
import UIKit

/// A picture inside a chat reply: one attachment character in the text.
///
/// It reserves room for the picture (the final room as soon as the picture's size is known), loads the picture
/// when the host asks, and builds the view the host lays over that room: a grey box until the picture is there,
/// the picture afterwards. All state is read and written on the main thread; only reading and decoding happen
/// elsewhere. Spec: `docs/cleanroom/ios/chat-markdown-media-attachments.md`, rules I.
final class ImageAttachment: NSTextAttachment, ChatScopedAttachment {
    /// The link as the reply wrote it.
    let source: String
    let theme: SelectableMarkdownTheme
    /// The message the picture belongs to, once known. A tap then opens the message's gallery.
    var messageId: UUID?
    /// The chat whose files a relative or `senko` link is read from. Nil means the active chat.
    var sessionId: String?
    /// The cache key the held picture was loaded under. The host compares it to notice a rewritten file.
    var loadedFingerprint: String?
    /// The picture was dropped since the host last built a view. The host sets it back to false.
    var needsViewRebuild: Bool = false
    private(set) var loadedImage: UIImage?
    /// Called on the main thread when a picture was taken over, and once when loading is given up.
    var onLoad: (() -> Void)?

    /// `source` as a full link; relative paths point into the chat's workspace.
    private let fullLink: String
    /// Sandbox files can appear late (a tool is still writing them); other links fail for good.
    private let isSandboxFile: Bool
    private var loadRunning = false
    private var startsLeft = Limits.starts
    /// Tells the newest load from one that was overtaken.
    private var loadNumber = 0
    /// Tells whether anything happened since a retry was scheduled.
    private var retryTicket = 0

    /// How long a sandbox file that is not there yet is left alone before it is looked for again.
    nonisolated(unsafe) static var retryDelay: TimeInterval = 1

    private enum Limits {
        /// How often one attachment may start a load before it stays as it is.
        static let starts = 15
        /// Room around the picture, for its shadow: 6 on each side.
        static let margin: CGFloat = 12
        static let narrowestPicture: CGFloat = 40
    }

    init(source: String, theme: SelectableMarkdownTheme, messageId: UUID? = nil, sessionId: String? = nil) {
        self.source = source
        self.theme = theme
        self.messageId = messageId
        self.sessionId = sessionId
        fullLink = Self.canonicalizeMarkdownImageSource(source)
        isSandboxFile = URL(string: fullLink)?.scheme == "senko"
        super.init(data: nil, ofType: nil)
        image = ChatMediaParts.blankPixel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ImageAttachment is never archived") }

    // MARK: Links

    /// A link short enough for a log line: the end of it, where the file name is.
    static func shortSrc(_ s: String) -> String {
        s.count <= 60 ? s : "…" + s.suffix(59)
    }

    /// Turns what a reply wrote into a full link. A link that names a scheme is kept; anything else is a path
    /// in the chat's workspace.
    static func canonicalizeMarkdownImageSource(_ src: String) -> String {
        if let colon = src.firstIndex(of: ":") {
            let scheme = src[..<colon]
            if !scheme.isEmpty, scheme.allSatisfy(\.isLetter) {
                if src.hasPrefix("senko://"), URL(string: src) == nil, let repaired = encodeRawSenkoURL(src) {
                    return repaired.absoluteString
                }
                return src
            }
        }
        var path = Substring(src)
        while path.hasPrefix("./") { path = path.dropFirst(2) }
        while path.hasPrefix("/") { path = path.dropFirst() }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map { part -> String in
            part.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(part)
        }
        return "senko://workspace/" + parts.joined(separator: "/")
    }

    // MARK: Size

    /// The size of the whole view for a picture of `picture` points when `available` points are on offer.
    private func fittedSize(for picture: CGSize, available: CGFloat) -> CGSize {
        let outer = min(available, picture.width + Limits.margin, ChatMediaParts.widestPicture)
        let width = max(outer - Limits.margin, Limits.narrowestPicture)
        let height = min(width * picture.height / max(picture.width, 1), ChatMediaParts.tallestPicture())
        return CGSize(width: width + Limits.margin, height: height + Limits.margin)
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint, characterIndex charIndex: Int
    ) -> CGRect {
        // Line widths differ by fractions between layout passes; steps of four keep the box still.
        let line = (lineFrag.width / 4).rounded(.toNearestOrAwayFromZero) * 4
        let known = loadedImage?.size ?? NativeMediaImageCache.shared.size(forSource: fullLink)
        guard let known else {
            return CGRect(
                x: 0, y: 0, width: min(line, ChatMediaParts.widestPicture), height: ChatMediaParts.waitingHeight)
        }
        return CGRect(origin: .zero, size: fittedSize(for: known, available: line))
    }

    // MARK: Loading

    func beginLoadingIfNeeded() {
        let cache = NativeMediaImageCache.shared
        let key = senkoMediaCacheKey(for: fullLink, sessionID: sessionId)
        // A local file is checked against this chat's folders before anything is taken from memory.
        let localFile = URL(string: fullLink)?.isFileURL == true
        // Asked only while no picture is held: the host calls this on every pass.
        let allowed = loadedImage == nil
            && (!localFile || URL(string: fullLink).flatMap { checkedMediaLinkForNativeText($0, sessionId: sessionId) } != nil)
        // A local file's failure is this chat's alone, like its picture.
        let failureKey = localFile ? key : fullLink
        if loadedImage == nil, allowed, let ready = cache.image(for: key) {
            // Another attachment for the same file already decoded it.
            hold(ready, key: key)
            return
        }
        guard loadedImage == nil, !loadRunning else { return }
        // The host asks on every pass, so a used-up attachment stays quiet here.
        guard startsLeft > 0 else { return }
        startsLeft -= 1
        loadRunning = true
        loadNumber += 1
        retryTicket += 1
        if !isSandboxFile, cache.isRecentlyFailed(failureKey) {
            loadRunning = false
            return
        }
        let number = loadNumber
        let link = fullLink
        let sandbox = isSandboxFile
        let chat = sessionId
        let scale = WindowMetrics.displayScale()
        // The attachment stays alive until the load has reported back.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let picture = Self.readPicture(link: link, sandbox: sandbox, chat: chat, scale: scale)
            // The file may have been written while it was read; the key follows the file.
            let freshKey = senkoMediaCacheKey(for: link, sessionID: chat)
            if let picture {
                cache.set(picture, for: freshKey)
                cache.recordSize(picture.size, forSource: link)
                if !sandbox { cache.clearFailure(failureKey) }
            } else if !sandbox {
                cache.recordFailure(failureKey)
            }
            DispatchQueue.main.async { self.loadEnded(number: number, picture: picture, key: freshKey) }
        }
    }

    /// Drops the picture so the next load reads the file again. Says nothing to anyone.
    func invalidateLoadedImage() {
        loadedImage = nil
        loadedFingerprint = nil
        needsViewRebuild = true
        startsLeft = Limits.starts
        loadNumber += 1
        retryTicket += 1
        loadRunning = false
    }

    private func hold(_ picture: UIImage, key: String) {
        retryTicket += 1
        loadedImage = picture
        loadedFingerprint = key
        onLoad?()
        NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: fullLink)
    }

    private func loadEnded(number: Int, picture: UIImage?, key: String) {
        // Overtaken by an invalidation or a newer load. What it decoded is in the shared cache.
        guard number == loadNumber else { return }
        loadRunning = false
        if let picture {
            hold(picture, key: key)
        } else if isSandboxFile, startsLeft > 0 {
            lookAgainSoon()
        } else {
            if isSandboxFile { imgLogger.error("picture never arrived: \(Self.shortSrc(source))") }
            onLoad?()
        }
    }

    /// A sandbox file that is not there yet is looked for again by itself, unless something else happens to the
    /// attachment first. Waiting does not keep the attachment alive.
    private func lookAgainSoon() {
        retryTicket += 1
        let ticket = retryTicket
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
            guard let self, self.retryTicket == ticket else { return }
            self.beginLoadingIfNeeded()
        }
    }

    // Off the main thread from here to the next mark.

    private static func readPicture(link: String, sandbox: Bool, chat: String?, scale: CGFloat) -> UIImage? {
        guard let address = URL(string: link) else { return nil }
        let place: URL
        if sandbox {
            guard let file = resolveSenkoFileURLForNativeText(url: address, sessionId: chat) else { return nil }
            place = file
        } else {
            guard let checked = checkedMediaLinkOffMain(address, sessionId: chat) else { return nil }
            place = checked
        }
        let remote = ["http", "https"].contains(address.scheme?.lowercased() ?? "")
        // A remote picture would have to be fetched twice to know its size ahead.
        if !remote { announceHeaderSize(at: place, link: link) }
        guard let bytes = try? Data(contentsOf: place) else { return nil }
        return downsampleImageData(bytes, maxPixelSize: displayTargetPixels(for: bytes, screenScale: scale))
    }

    /// Reads the picture's size from the file header, which is quick, so the reply can reserve the final room
    /// before the picture is decoded.
    private static func announceHeaderSize(at place: URL, link: String) {
        let cache = NativeMediaImageCache.shared
        guard cache.size(forSource: link) == nil,
            let reader = CGImageSourceCreateWithURL(place as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
            let header = CGImageSourceCopyPropertiesAtIndex(reader, 0, nil) as? [CFString: Any],
            let across = (header[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
            let down = (header[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
            across > 0, down > 0
        else { return }
        // Orientations 5 to 8 are stored lying on their side.
        let onItsSide = (5...8).contains((header[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1)
        cache.recordSize(onItsSide ? CGSize(width: down, height: across) : CGSize(width: across, height: down), forSource: link)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .senkoAttachmentSizeChanged, object: link)
        }
    }

    // MARK: View

    func makeView(width: CGFloat) -> UIView {
        guard let picture = loadedImage else {
            return ChatMediaParts.waitingView(
                width: width, icon: ChatMediaParts.symbol("photo", size: 32, weight: .light),
                caption: ChatMediaParts.fileName(of: source))
        }
        let outer = UIView(frame: CGRect(origin: .zero, size: fittedSize(for: picture.size, available: width)))
        outer.backgroundColor = .clear
        outer.clipsToBounds = false

        // The shadow needs a view that does not clip; the rounded picture needs one that does.
        let lifted = UIView(frame: outer.bounds.insetBy(dx: Limits.margin / 2, dy: Limits.margin / 2))
        lifted.backgroundColor = .clear
        lifted.clipsToBounds = false
        // style: exception (Camera and media overlays: the photo tile in a message)
        lifted.layer.shadowColor = UIColor.black.cgColor
        lifted.layer.shadowOpacity = 0.15
        lifted.layer.shadowRadius = 4
        lifted.layer.shadowOffset = CGSize(width: 0, height: 2)
        // style: exception (Camera and media overlays: the photo tile in a message)
        lifted.layer.shadowPath = UIBezierPath(roundedRect: lifted.bounds, cornerRadius: 8).cgPath
        outer.addSubview(lifted)

        let shown = UIImageView(image: picture)
        shown.frame = lifted.bounds
        shown.contentMode = .scaleAspectFit
        // style: exception (Camera and media overlays: the photo tile in a message)
        shown.backgroundColor = .black
        // style: exception (Camera and media overlays: the photo tile in a message)
        shown.layer.cornerRadius = 8
        shown.clipsToBounds = true
        shown.isUserInteractionEnabled = true
        lifted.addSubview(shown)

        // The tap acts on what this view shows, not on what the attachment holds later.
        let message = messageId
        let written = source
        shown.addGestureRecognizer(ChatMediaTap { tapped in
            if let message {
                MarkdownImageTapRouter.postTap(messageId: message, sourceURL: written)
            } else {
                ChatMediaParts.presentOverScreen(from: tapped) { ImagePreviewView(image: picture) }
            }
        })
        return outer
    }
}
