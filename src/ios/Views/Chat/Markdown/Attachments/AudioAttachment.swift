import AVFoundation
import Combine
import SwiftUI
import UIKit

/// A sound inside a chat reply: one attachment character in the text, shown as a small player card.
///
/// Playback belongs to the app's one shared player. A card only sends it commands and mirrors it while the
/// card's own file is the one loaded there. Spec: `docs/cleanroom/ios/chat-markdown-media-attachments.md`,
/// rules A.
final class AudioAttachment: NSTextAttachment, ChatScopedAttachment {
    /// The link as the reply wrote it, query and all.
    let source: String
    let theme: SelectableMarkdownTheme
    /// The chat whose files a `senko` link is read from. Another chat means another file, so it is looked up again.
    var sessionId: String? {
        didSet { if sessionId != oldValue { file = Self.soundFile(source: source, chat: sessionId) } }
    }

    static let attachmentHeight: CGFloat = 70

    /// Where the sound is, as found at the last lookup. A sandbox file that was not there then stays unknown.
    private var file: URL?

    init(source: String, theme: SelectableMarkdownTheme, sessionId: String? = nil) {
        self.source = source
        self.theme = theme
        self.sessionId = sessionId
        file = Self.soundFile(source: source, chat: sessionId)
        super.init(data: nil, ofType: nil)
        image = ChatMediaParts.blankPixel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("AudioAttachment is never archived") }

    /// The link without its query (the query carries hints such as auto-play, not part of the file).
    private static func withoutQuery(_ link: String) -> String {
        link.firstIndex(of: "?").map { String(link[..<$0]) } ?? link
    }

    private static func soundFile(source: String, chat: String?) -> URL? {
        guard let address = URL(string: withoutQuery(source)) else { return nil }
        guard address.scheme == "senko" else { return checkedMediaLinkForNativeText(address, sessionId: chat) }
        return resolveSenkoFileURLForNativeText(url: address, sessionId: chat)
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint, characterIndex charIndex: Int
    ) -> CGRect {
        CGRect(x: 0, y: 0, width: lineFrag.width, height: Self.attachmentHeight)
    }

    func makeView(width: CGFloat) -> UIView {
        let frame = CGRect(x: 0, y: 0, width: width, height: Self.attachmentHeight)
        let outer = UIView(frame: frame)
        outer.backgroundColor = .clear
        let card = SoundCard(
            frame: frame, name: Self.withoutQuery(ChatMediaParts.fileName(of: source)), file: file, chat: sessionId)
        outer.addSubview(card)
        card.readLength()
        // Not inside this call: the host is in the middle of placing views.
        Task { @MainActor [weak card] in card?.followPlayer() }
        return outer
    }
}

/// The player card of one sound, for one file. It never changes file; the host builds a new card instead.
private final class SoundCard: UIView {
    private let file: URL?
    private let chat: String?
    /// False until the full check, off the main thread, passed a Files or iCloud link that the main thread only
    /// looked at; other files had their full check when the card was made.
    private var cleared: Bool
    private let playButton = UIButton(type: .system)
    private let position = UISlider()
    private let length = UILabel()
    /// Ends with the card, so a card that scrolled away stops listening. Playback goes on.
    private var listening: Set<AnyCancellable> = []

    // style: exception (Camera and media overlays: the audio player in a message)
    private static let accent = UIColor.systemOrange

    init(frame: CGRect, name: String, file: URL?, chat: String?) {
        self.file = file
        self.chat = chat
        cleared = !(file.map(mediaLinkNeedsOffMainCheck) ?? false)
        super.init(frame: frame)
        let width = frame.width
        backgroundColor = .secondarySystemBackground
        // style: exception (Camera and media overlays: the audio player in a message)
        layer.cornerRadius = 10
        clipsToBounds = true

        let wave = UIImageView(image: UIImage(systemName: "waveform"))
        // style: exception (Camera and media overlays: the audio player in a message)
        wave.tintColor = .secondaryLabel
        wave.frame = CGRect(x: 10, y: 8, width: 14, height: 14)
        addSubview(wave)

        let title = ChatMediaParts.smallCaption(name)
        title.lineBreakMode = .byTruncatingMiddle
        title.frame = CGRect(x: 28, y: 8, width: width - 62, height: 16)
        addSubview(title)

        playButton.setImage(Self.playImage(playing: false), for: .normal)
        playButton.tintColor = Self.accent
        playButton.frame = CGRect(x: 10, y: 30, width: 30, height: 30)
        playButton.addTarget(self, action: #selector(playPressed), for: .touchUpInside)
        addSubview(playButton)

        position.frame = CGRect(x: 46, y: 34, width: width - 100, height: 22)
        #if targetEnvironment(macCatalyst)
        position.tintColor = Self.accent
        #else
        position.minimumTrackTintColor = Self.accent
        #endif
        position.addTarget(self, action: #selector(positionMoved), for: .valueChanged)
        addSubview(position)
        position.keepsLeftToRight() // time runs left to right in every language

        length.text = "--:--"
        // style: exception (Camera and media overlays: the audio player in a message)
        length.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        // style: exception (Camera and media overlays: the audio player in a message)
        length.textColor = .secondaryLabel
        length.textAlignment = .right
        length.frame = CGRect(x: width - 50, y: 36, width: 40, height: 16)
        addSubview(length)

        // Kept as it was found: the button has no action of its own. A finger on it lands on the title row
        // below, which lies over it and opens the full player.
        let expand = UIButton(type: .system)
        expand.setImage(
            ChatMediaParts.symbol("arrow.up.left.and.arrow.down.right", size: 11, weight: .medium), for: .normal)
        // style: exception (Camera and media overlays: the audio player in a message)
        expand.tintColor = .secondaryLabel
        expand.frame = CGRect(x: width - 28, y: 6, width: 22, height: 22)
        addSubview(expand)

        let titleRow = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 26))
        titleRow.backgroundColor = .clear
        titleRow.isUserInteractionEnabled = true
        titleRow.addGestureRecognizer(ChatMediaTap { [weak self] tapped in
            guard let self, self.cleared, let file = self.file, let presenter = tapped.nearestViewController() else { return }
            let player = UIHostingController(rootView: SenkoAudioPreviewView(fileURL: file))
            player.modalPresentationStyle = .pageSheet
            player.sheetPresentationController?.detents = [.large()]
            player.sheetPresentationController?.prefersGrabberVisible = false
            presenter.present(player, animated: true)
        })
        addSubview(titleRow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("SoundCard is built in code") }

    private static func playImage(playing: Bool) -> UIImage? {
        ChatMediaParts.symbol(playing ? "pause.circle.fill" : "play.circle.fill", size: 22)
    }

    private static func show(seconds: TimeInterval, on slider: UISlider, _ label: UILabel) {
        guard seconds.isFinite, seconds >= 0, seconds < TimeInterval(Int32.max) else { return }
        slider.maximumValue = Float(seconds)
        let whole = Int(seconds)
        label.text = "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    /// Reads how long the file is without loading it into the shared player. The slider and the label are kept
    /// until the answer is in, even when the card is gone by then.
    func readLength() {
        guard let file else { return }
        let slider = position
        let label = length
        let needsCheck = !cleared
        let chat = chat
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if needsCheck {
                guard checkedMediaLinkOffMain(file, sessionId: chat) != nil else { return }
                DispatchQueue.main.async { self?.cleared = true }
            }
            guard let seconds = (try? AVAudioPlayer(contentsOf: file))?.duration else { return }
            DispatchQueue.main.async { Self.show(seconds: seconds, on: slider, label) }
        }
    }

    /// Mirrors the shared player from now on. Each change is shown a main-queue turn after it happened, and the
    /// player's values as they are now arrive the same way.
    func followPlayer() {
        guard file != nil, listening.isEmpty else { return }
        let player = GlobalAudioPlayer.shared
        player.$isPlaying.combineLatest(player.$activeFileURL)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.showPlayState() }
            .store(in: &listening)
        // Time and length are judged by the file the player named when it published them, not by what it holds
        // when the card gets its turn. The player zeroes both just before it lets a file go, so the card of that
        // file falls back to zero (kept as found), and a card whose file comes in takes the player's time at once.
        player.$currentTime.combineLatest(player.$activeFileURL)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] seconds, active in
                guard let self, active != nil, active == self.file else { return }
                self.position.value = Float(seconds)
            }
            .store(in: &listening)
        player.$duration.combineLatest(player.$activeFileURL)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] seconds, active in
                guard let self, active != nil, active == self.file else { return }
                Self.show(seconds: seconds, on: self.position, self.length)
            }
            .store(in: &listening)
    }

    /// The shared player has this card's file loaded.
    private var isMine: Bool {
        guard let file else { return false }
        return GlobalAudioPlayer.shared.isActive(url: file)
    }

    private func showPlayState() {
        playButton.setImage(Self.playImage(playing: isMine && GlobalAudioPlayer.shared.isPlaying), for: .normal)
    }

    @objc private func playPressed() {
        guard cleared, let file else { return }
        let player = GlobalAudioPlayer.shared
        if player.isActive(url: file) {
            player.togglePlayPause()
        } else {
            player.play(url: file)
        }
    }

    @objc private func positionMoved() {
        // Moving the slider of a file that is not loaded starts nothing; the slider stays where it was put.
        guard isMine else { return }
        GlobalAudioPlayer.shared.seek(to: TimeInterval(position.value))
    }
}
