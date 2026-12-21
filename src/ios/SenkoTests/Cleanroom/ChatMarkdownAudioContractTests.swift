import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Contract for the audio attachment, written against
/// `docs/cleanroom/ios/chat-markdown-media-attachments.md`. Test names carry the rule ids (A…) of that spec.
/// The sound fixture is a silent WAV file; playback goes through the app's one shared player.
@MainActor
final class ChatMarkdownAudioContractTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    private var folder: URL!
    private var session: String!
    private var hosts: [(window: UIWindow, controller: UIViewController)] = []

    override func setUp() async throws {
        folder = try MediaFixtures.folder()
        session = "media-contract-" + UUID().uuidString
        GlobalAudioPlayer.shared.stop()
    }

    override func tearDown() async throws {
        GlobalAudioPlayer.shared.stop()
        for host in hosts { MediaFixtures.close(host) }
        hosts = []
        try? FileManager.default.removeItem(at: folder)
        MediaFixtures.removeSession(session)
    }

    // MARK: Helpers

    private func audio(_ source: String, sessionId: String? = nil) -> AudioAttachment {
        AudioAttachment(source: source, theme: theme, sessionId: sessionId)
    }

    private func soundURL(seconds: Int = 2, name: String = "clip.wav") throws -> URL {
        try MediaFixtures.wav(seconds: seconds, at: folder.appendingPathComponent(UUID().uuidString).appendingPathComponent(name))
    }

    @MainActor private struct Parts {
        let root: UIView
        let card: UIView
        let wave: UIImageView
        let name: UILabel
        let play: UIButton
        let slider: UISlider
        let duration: UILabel
        let expand: UIButton
        let titleArea: UIView
    }

    /// The seven subviews of the card, in the order the spec gives (A4).
    private func parts(_ view: UIView, file: StaticString = #filePath, line: UInt = #line) throws -> Parts {
        let card = try XCTUnwrap(view.subviews.first, file: file, line: line)
        XCTAssertEqual(card.subviews.count, 7, file: file, line: line)
        guard card.subviews.count == 7 else { throw CocoaError(.coderInvalidValue) }
        return Parts(
            root: view, card: card,
            wave: try XCTUnwrap(card.subviews[0] as? UIImageView, file: file, line: line),
            name: try XCTUnwrap(card.subviews[1] as? UILabel, file: file, line: line),
            play: try XCTUnwrap(card.subviews[2] as? UIButton, file: file, line: line),
            slider: try XCTUnwrap(card.subviews[3] as? UISlider, file: file, line: line),
            duration: try XCTUnwrap(card.subviews[4] as? UILabel, file: file, line: line),
            expand: try XCTUnwrap(card.subviews[5] as? UIButton, file: file, line: line),
            titleArea: card.subviews[6])
    }

    private var playIcon: UIImage? { MediaFixtures.symbol("play.circle.fill", 22, .regular) }
    private var pauseIcon: UIImage? { MediaFixtures.symbol("pause.circle.fill", 22, .regular) }
    private var player: GlobalAudioPlayer { GlobalAudioPlayer.shared }

    private func host() -> (window: UIWindow, controller: UIViewController) {
        let made = MediaFixtures.host()
        hosts.append(made)
        return made
    }

    // MARK: A1–A3 The object and its reserved size

    func testA1_NewAttachmentHoldsItsInputs() {
        let attachment = audio("senko://attachments/a.mp3?auto_play=true", sessionId: "chat-1")
        XCTAssertEqual(attachment.source, "senko://attachments/a.mp3?auto_play=true")
        XCTAssertEqual(attachment.theme.baseFontSize, 16)
        XCTAssertEqual(attachment.sessionId, "chat-1")
        XCTAssertEqual(attachment.image?.size, CGSize(width: 1, height: 1))
        XCTAssertNil(AudioAttachment(source: "a.mp3", theme: theme).sessionId)
        XCTAssertEqual(AudioAttachment.attachmentHeight, 70)
        XCTAssertTrue((attachment as NSTextAttachment) is any ChatScopedAttachment)
        XCTAssertTrue((attachment as NSTextAttachment) is any AttachmentViewProviding)
    }

    func testA2_ReservedSizeIsTheWholeLineAndSeventyPoints() throws {
        let missing = audio("senko://attachments/missing.mp3", sessionId: session)
        XCTAssertEqual(MediaFixtures.bounds(missing, 330), CGRect(x: 0, y: 0, width: 330, height: 70))
        XCTAssertEqual(MediaFixtures.bounds(missing, 329.5), CGRect(x: 0, y: 0, width: 329.5, height: 70))
        XCTAssertEqual(MediaFixtures.bounds(missing, 1000), CGRect(x: 0, y: 0, width: 1000, height: 70))
        let present = audio(try soundURL().absoluteString)
        XCTAssertEqual(MediaFixtures.bounds(present, 330), CGRect(x: 0, y: 0, width: 330, height: 70))
    }

    // MARK: A4–A7 The view

    func testA4_ViewIsACardWithSevenSubviewsInThisOrder() throws {
        let view = audio("senko://attachments/voice/My Sound.mp3?auto_play=true", sessionId: session).makeView(width: 330)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 330, height: 70))
        XCTAssertEqual(view.backgroundColor, .clear)
        XCTAssertEqual(view.subviews.count, 1)
        XCTAssertTrue(view.gestureRecognizers?.isEmpty ?? true)
        let p = try parts(view)
        XCTAssertEqual(p.card.frame, CGRect(x: 0, y: 0, width: 330, height: 70))
        XCTAssertEqual(p.card.backgroundColor, .secondarySystemBackground)
        XCTAssertEqual(p.card.layer.cornerRadius, 10)
        XCTAssertTrue(p.card.clipsToBounds)

        XCTAssertEqual(p.wave.image, UIImage(systemName: "waveform"))
        XCTAssertEqual(p.wave.tintColor, .secondaryLabel)
        XCTAssertEqual(p.wave.frame, CGRect(x: 10, y: 8, width: 14, height: 14))

        XCTAssertEqual(p.name.text, "My Sound.mp3", "the last path part, cut at the first question mark")
        XCTAssertEqual(p.name.font, .systemFont(ofSize: 12))
        XCTAssertEqual(p.name.textColor, .secondaryLabel)
        XCTAssertEqual(p.name.lineBreakMode, .byTruncatingMiddle)
        XCTAssertEqual(p.name.frame, CGRect(x: 28, y: 8, width: 268, height: 16))

        XCTAssertEqual(p.play.buttonType, .system)
        XCTAssertEqual(p.play.image(for: .normal), playIcon)
        XCTAssertEqual(p.play.tintColor, .systemOrange)
        XCTAssertEqual(p.play.frame, CGRect(x: 10, y: 30, width: 30, height: 30))

        XCTAssertEqual(p.slider.frame, CGRect(x: 46, y: 34, width: 230, height: 22))
        #if targetEnvironment(macCatalyst)
        XCTAssertEqual(p.slider.tintColor, .systemOrange)
        #else
        XCTAssertEqual(p.slider.minimumTrackTintColor, .systemOrange)
        #endif
        XCTAssertEqual(p.slider.value, 0)
        XCTAssertEqual(p.slider.minimumValue, 0)
        XCTAssertEqual(p.slider.maximumValue, 1)
        XCTAssertEqual(p.slider.semanticContentAttribute, .forceLeftToRight)

        XCTAssertEqual(p.duration.text, "--:--")
        XCTAssertEqual(p.duration.font, .monospacedDigitSystemFont(ofSize: 11, weight: .regular))
        XCTAssertEqual(p.duration.textColor, .secondaryLabel)
        XCTAssertEqual(p.duration.textAlignment, .right)
        XCTAssertEqual(p.duration.frame, CGRect(x: 280, y: 36, width: 40, height: 16))

        XCTAssertEqual(p.expand.buttonType, .system)
        XCTAssertEqual(p.expand.image(for: .normal), MediaFixtures.symbol("arrow.up.left.and.arrow.down.right", 11, .medium))
        XCTAssertEqual(p.expand.tintColor, .secondaryLabel)
        XCTAssertEqual(p.expand.frame, CGRect(x: 302, y: 6, width: 22, height: 22))

        XCTAssertEqual(p.titleArea.frame, CGRect(x: 0, y: 0, width: 330, height: 26))
        XCTAssertEqual(p.titleArea.backgroundColor, .clear)
        XCTAssertTrue(p.titleArea.isUserInteractionEnabled)
        XCTAssertEqual(p.titleArea.gestureRecognizers?.count, 1)
        let tap = try XCTUnwrap(p.titleArea.gestureRecognizers?.first as? UITapGestureRecognizer)
        XCTAssertNil(tap.delegate)
        XCTAssertEqual(tap.numberOfTapsRequired, 1)
        XCTAssertTrue(p.card.gestureRecognizers?.isEmpty ?? true)
    }

    func testA5_ViewIsNeverCappedInWidth() throws {
        let view = audio("plain.mp3").makeView(width: 1000)
        let p = try parts(view)
        XCTAssertEqual(view.frame, CGRect(x: 0, y: 0, width: 1000, height: 70))
        XCTAssertEqual(p.card.frame, CGRect(x: 0, y: 0, width: 1000, height: 70))
        XCTAssertEqual(p.name.text, "plain.mp3")
        XCTAssertEqual(p.name.frame.width, 938)
        XCTAssertEqual(p.slider.frame.width, 900)
        XCTAssertEqual(p.duration.frame.minX, 950)
        XCTAssertEqual(p.expand.frame.minX, 972)
        XCTAssertEqual(p.titleArea.frame.width, 1000)
    }

    func testA6_LengthOfAReadableFileFillsTheSliderAndTheTimeLabel() throws {
        let short = try parts(audio(try soundURL(seconds: 2).absoluteString).makeView(width: 330))
        let long = try parts(audio(try soundURL(seconds: 75).absoluteString + "?auto_play=true").makeView(width: 330))
        XCTAssertEqual(short.duration.text, "--:--", "the length is read off the main thread")
        XCTAssertTrue(MediaFixtures.spin(until: 10) { short.duration.text == "0:02" && long.duration.text == "1:15" })
        XCTAssertEqual(short.slider.maximumValue, 2, accuracy: 0.01)
        XCTAssertEqual(long.slider.maximumValue, 75, accuracy: 0.01)
        XCTAssertEqual(short.slider.value, 0)
        XCTAssertNil(player.activeFileURL, "reading the length plays nothing")
    }

    func testA7_FileThatCannotBeReadKeepsTheDashes() throws {
        let unreadable = folder.appendingPathComponent("text.wav")
        try Data("not a sound".utf8).write(to: unreadable)
        let bad = try parts(audio(unreadable.absoluteString).makeView(width: 330))
        let missing = try parts(audio("senko://attachments/missing.mp3", sessionId: session).makeView(width: 330))
        MediaFixtures.spin(1.0)
        XCTAssertEqual(bad.duration.text, "--:--")
        XCTAssertEqual(missing.duration.text, "--:--")
        XCTAssertEqual(bad.slider.maximumValue, 1)
    }

    // MARK: A8–A14 Playback

    func testA8_PlayButtonStartsTheSharedPlayerAndTurnsIntoPause() throws {
        let url = try soundURL(seconds: 30)
        let p = try parts(audio(url.absoluteString).makeView(width: 330))
        MediaFixtures.spin(0.2)
        p.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isActive(url: url) && self.player.isPlaying })
        XCTAssertEqual(player.activeFileURL, url)
        XCTAssertTrue(MediaFixtures.spin(until: 3) { p.play.image(for: .normal) == self.pauseIcon })
        XCTAssertEqual(p.slider.maximumValue, 30, accuracy: 0.01)
        XCTAssertEqual(p.duration.text, "0:30")

        p.play.sendActions(for: .touchUpInside)
        XCTAssertFalse(player.isPlaying, "the second press pauses")
        XCTAssertTrue(player.isActive(url: url))
        XCTAssertTrue(MediaFixtures.spin(until: 3) { p.play.image(for: .normal) == self.playIcon })

        p.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(player.isPlaying, "the third resumes")
    }

    func testA9_AViewBuiltWhileItsFilePlaysShowsTheCurrentState() throws {
        let url = try soundURL(seconds: 30)
        let attachment = audio(url.absoluteString)
        let first = try parts(attachment.makeView(width: 330))
        MediaFixtures.spin(0.2)
        first.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isPlaying })
        player.seek(to: 12)

        // The message scrolled away and came back: a new view for the same attachment.
        let second = try parts(attachment.makeView(width: 330))
        XCTAssertEqual(second.play.image(for: .normal), playIcon, "nothing is shown inside the call")
        XCTAssertEqual(second.slider.value, 0)
        XCTAssertEqual(second.duration.text, "--:--")
        XCTAssertTrue(MediaFixtures.spin(until: 5) {
            second.play.image(for: .normal) == self.pauseIcon && second.slider.value >= 12 && second.duration.text == "0:30"
        })
        XCTAssertEqual(second.slider.maximumValue, 30, accuracy: 0.01)
        XCTAssertLessThan(second.slider.value, 20)
        XCTAssertEqual(first.play.image(for: .normal), pauseIcon, "every view for the file follows the player")
        player.togglePlayPause()
        XCTAssertTrue(MediaFixtures.spin(until: 3) {
            second.play.image(for: .normal) == self.playIcon && first.play.image(for: .normal) == self.playIcon
        })
    }

    func testA10_AViewForAnotherFileStaysAtRest() throws {
        let playing = try soundURL(seconds: 30)
        let other = try soundURL(seconds: 4, name: "other.wav")
        player.play(url: playing)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isPlaying })
        player.seek(to: 9)
        let p = try parts(audio(other.absoluteString).makeView(width: 330))
        XCTAssertTrue(MediaFixtures.spin(until: 10) { p.duration.text == "0:04" })
        MediaFixtures.spin(0.3)
        XCTAssertEqual(p.play.image(for: .normal), playIcon)
        XCTAssertEqual(p.slider.value, 0)
        XCTAssertEqual(p.slider.maximumValue, 4, accuracy: 0.01)
    }

    func testA11_DiscardingTheViewLeavesPlaybackRunning() throws {
        let url = try soundURL(seconds: 30)
        let attachment = audio(url.absoluteString)
        weak var card: UIView?
        try autoreleasepool {
            let p = try parts(attachment.makeView(width: 330))
            card = p.card
            MediaFixtures.spin(0.2)
            p.play.sendActions(for: .touchUpInside)
            XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isPlaying })
        }
        XCTAssertTrue(MediaFixtures.spin(until: 5) { card == nil }, "nothing keeps a discarded view alive")
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.activeFileURL, url)
    }

    func testA12_SliderSeeksOnlyWhileItsFileIsTheActiveOne() throws {
        let url = try soundURL(seconds: 30)
        let p = try parts(audio(url.absoluteString).makeView(width: 330))
        XCTAssertTrue(MediaFixtures.spin(until: 10) { p.duration.text == "0:30" })
        p.slider.value = 7
        p.slider.sendActions(for: .valueChanged)
        XCTAssertNil(player.activeFileURL, "moving the slider of a file that is not loaded starts nothing")
        XCTAssertEqual(player.currentTime, 0)
        XCTAssertEqual(p.slider.value, 7, "and the slider is not put back")

        p.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isPlaying })
        player.togglePlayPause()
        p.slider.value = 11
        p.slider.sendActions(for: .valueChanged)
        XCTAssertEqual(player.currentTime, 11, accuracy: 0.01)
    }

    func testA13_PlayButtonOfAnotherFileSwitchesThePlayerToIt() throws {
        let one = try soundURL(seconds: 30, name: "one.wav")
        let two = try soundURL(seconds: 30, name: "two.wav")
        let first = try parts(audio(one.absoluteString).makeView(width: 330))
        let second = try parts(audio(two.absoluteString).makeView(width: 330))
        MediaFixtures.spin(0.2)
        first.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isActive(url: one) && self.player.isPlaying })
        second.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isActive(url: two) && self.player.isPlaying })
        XCTAssertTrue(MediaFixtures.spin(until: 3) {
            first.play.image(for: .normal) == self.playIcon && second.play.image(for: .normal) == self.pauseIcon
        })
    }

    func testA14_ControlsOfAnUnresolvedSandboxLinkDoNothing() throws {
        let window = host()
        let view = audio("senko://attachments/missing.mp3", sessionId: session).makeView(width: 330)
        window.controller.view.addSubview(view)
        let p = try parts(view)
        p.play.sendActions(for: .touchUpInside)
        p.slider.value = 0.5
        p.slider.sendActions(for: .valueChanged)
        p.expand.sendActions(for: .touchUpInside)
        MediaFixtures.tap(try XCTUnwrap(p.titleArea.gestureRecognizers?.first))
        MediaFixtures.spin(0.3)
        XCTAssertNil(player.activeFileURL)
        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(window.controller.presentedViewController)
    }

    // MARK: A15–A18 Resolving the file and opening the full player

    func testA15_QueryIsDroppedBeforeTheFileIsLookedUp() throws {
        let url = try soundURL(seconds: 30)
        let p = try parts(audio(url.absoluteString + "?auto_play=true&x=1").makeView(width: 330))
        MediaFixtures.spin(0.2)
        p.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isPlaying })
        XCTAssertEqual(player.activeFileURL?.absoluteString, url.absoluteString)
    }

    func testA16_SandboxLinkIsLookedUpWhenCreatedAndAgainWhenTheChatChanges() throws {
        try MediaFixtures.wav(seconds: 3, at: MediaFixtures.sessionFolder(session, host: "attachments").appendingPathComponent("voice.wav"))
        let attachment = audio("senko://attachments/voice.wav?auto_play=true", sessionId: session + "-empty")
        let before = try parts(attachment.makeView(width: 330))
        attachment.sessionId = session
        let after = try parts(attachment.makeView(width: 330))
        XCTAssertTrue(MediaFixtures.spin(until: 10) { after.duration.text == "0:03" })
        XCTAssertEqual(before.duration.text, "--:--", "a view keeps the file it was built with")

        // A file that appears later is not found without a change of chat.
        let late = audio("senko://attachments/late.wav", sessionId: session)
        try MediaFixtures.wav(seconds: 3, at: MediaFixtures.sessionFolder(session, host: "attachments").appendingPathComponent("late.wav"))
        late.sessionId = session
        let stillMissing = try parts(late.makeView(width: 330))
        MediaFixtures.spin(1.0)
        XCTAssertEqual(stillMissing.duration.text, "--:--")
    }

    func testA17_ExpandButtonItselfPresentsNothing() throws {
        let url = try soundURL(seconds: 30)
        let window = host()
        let view = audio(url.absoluteString).makeView(width: 330)
        window.controller.view.addSubview(view)
        let p = try parts(view)
        p.expand.sendActions(for: .touchUpInside)
        MediaFixtures.spin(0.3)
        XCTAssertNil(window.controller.presentedViewController,
                     "kept bug: the button's own action finds no view to present from")
        XCTAssertNil(player.activeFileURL)
        // What a finger on the button reaches is the title row above it, for all but its lowest two points.
        XCTAssertTrue(p.card.hitTest(CGPoint(x: 313, y: 17), with: nil) === p.titleArea)
        #if !targetEnvironment(macCatalyst)
        XCTAssertTrue(p.card.hitTest(CGPoint(x: 313, y: 27), with: nil) === p.expand)
        #endif
    }

    func testA18_TapOnTheTitleRowPresentsTheSameSheet() throws {
        let url = try soundURL(seconds: 30)
        let window = host()
        let view = audio(url.absoluteString).makeView(width: 330)
        window.controller.view.addSubview(view)
        MediaFixtures.tap(try XCTUnwrap(try parts(view).titleArea.gestureRecognizers?.first))
        let presented = try XCTUnwrap(window.controller.presentedViewController)
        XCTAssertTrue(presented is UIHostingController<SenkoAudioPreviewView>)
        XCTAssertEqual(presented.sheetPresentationController?.detents.map(\.identifier), [.large])
        XCTAssertEqual(presented.sheetPresentationController?.prefersGrabberVisible, false)
        XCTAssertNotEqual(presented.modalPresentationStyle, .overFullScreen)
    }
}
