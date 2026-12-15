import UIKit
import XCTest
@testable import Senko

/// Rules added to `docs/cleanroom/ios/chat-markdown-media-attachments.md` by the behaviour review of the rewrite
/// (A19, A20, V16 and the second half of I2). Each passes on the code the spec was written from.
@MainActor
final class ChatMarkdownMediaReviewTests: XCTestCase {
    private let theme = SelectableMarkdownTheme(baseFontSize: 16)
    private var folder: URL!

    override func setUp() async throws {
        folder = try MediaFixtures.folder()
        GlobalAudioPlayer.shared.stop()
    }

    override func tearDown() async throws {
        GlobalAudioPlayer.shared.stop()
        kept = []
        try? FileManager.default.removeItem(at: folder)
    }

    private var player: GlobalAudioPlayer { GlobalAudioPlayer.shared }

    private var kept: [UIView] = []

    /// The controls of a sound card. The card itself is kept until the test ends, as the host keeps it.
    private func card(_ url: URL) throws -> (play: UIButton, slider: UISlider, time: UILabel, wave: UIImageView) {
        let view = AudioAttachment(source: url.absoluteString, theme: theme).makeView(width: 330)
        kept.append(view)
        let inner = try XCTUnwrap(view.subviews.first)
        return (try XCTUnwrap(inner.subviews[2] as? UIButton), try XCTUnwrap(inner.subviews[3] as? UISlider),
                try XCTUnwrap(inner.subviews[4] as? UILabel), try XCTUnwrap(inner.subviews[0] as? UIImageView))
    }

    func testI2_LettersOfAnyScriptBeforeTheColonCountAsAScheme() {
        XCTAssertEqual(ImageAttachment.canonicalizeMarkdownImageSource("图:a.png"), "图:a.png")
        XCTAssertEqual(ImageAttachment.canonicalizeMarkdownImageSource("été:a.png"), "été:a.png")
        XCTAssertEqual(ImageAttachment.canonicalizeMarkdownImageSource("图1:a.png"), "senko://workspace/%E5%9B%BE1%3Aa.png",
                       "a digit is not a letter")
    }

    func testA19_CardWhoseFileStopsBeingTheActiveOneFallsBackToZero() throws {
        let one = try MediaFixtures.wav(seconds: 30, at: folder.appendingPathComponent("one.wav"))
        let two = try MediaFixtures.wav(seconds: 20, at: folder.appendingPathComponent("two.wav"))
        let first = try card(one)
        let second = try card(two)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { first.time.text == "0:30" && second.time.text == "0:20" })
        first.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isActive(url: one) && self.player.isPlaying })
        player.seek(to: 12)
        XCTAssertTrue(MediaFixtures.spin(until: 5) { first.slider.value >= 12 })

        second.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isActive(url: two) && self.player.isPlaying })
        XCTAssertTrue(MediaFixtures.spin(until: 3) { first.slider.value == 0 && first.time.text == "0:00" },
                      "the player's reset to zero reaches the card it is leaving")
        XCTAssertEqual(first.slider.maximumValue, 0)
        XCTAssertEqual(second.time.text, "0:20")
        XCTAssertEqual(second.slider.maximumValue, 20, accuracy: 0.01)
    }

    func testA19_StoppingThePlayerResetsTheCardOfTheStoppedFile() throws {
        let one = try MediaFixtures.wav(seconds: 30, at: folder.appendingPathComponent("stop.wav"))
        let first = try card(one)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { first.time.text == "0:30" })
        first.play.sendActions(for: .touchUpInside)
        XCTAssertTrue(MediaFixtures.spin(until: 10) { self.player.isActive(url: one) && self.player.isPlaying })
        player.seek(to: 12)
        XCTAssertTrue(MediaFixtures.spin(until: 5) { first.slider.value >= 12 })
        player.stop()
        XCTAssertTrue(MediaFixtures.spin(until: 3) { first.slider.value == 0 && first.time.text == "0:00" })
        XCTAssertEqual(first.slider.maximumValue, 0)
    }

    func testM19_ViewOfAFormulaMarkedFailedByADirectRenderStillQueuesOne() {
        let saved = MathAttachment.beginCount
        defer { MathAttachment.beginCount = saved }
        let formula = MathAttachment(latex: "x^2", isBlock: false, theme: SelectableMarkdownTheme(baseFontSize: 600))
        var calls = 0
        formula.onLoad = { calls += 1 }
        formula.performRender()
        XCTAssertTrue(formula.renderFailed)
        XCTAssertEqual(calls, 1)
        MathAttachment.beginCount = 0
        _ = formula.makeView(width: 330)
        XCTAssertEqual(MathAttachment.beginCount, 1)
        XCTAssertTrue(MediaFixtures.spin(until: 5) { calls == 2 }, "the queued render reports once more")
        _ = formula.makeView(width: 330)
        MediaFixtures.spin(0.2)
        XCTAssertEqual(MathAttachment.beginCount, 1, "now it counts as attempted")
        XCTAssertEqual(calls, 2)
    }

    func testA20_TheWaveIconIsStretchedToItsFrame() throws {
        let wave = try card(folder.appendingPathComponent("none.wav")).wave
        XCTAssertEqual(wave.contentMode, .scaleToFill)
        XCTAssertEqual(wave.frame, CGRect(x: 10, y: 8, width: 14, height: 14))
    }

    func testV16_TheFilmIconIsStretchedToItsFrame() throws {
        let url = folder.appendingPathComponent("clip.mp4")
        try MediaFixtures.writeMovie(320, 180, at: url)
        let attachment = VideoAttachment(source: url.absoluteString, theme: theme)
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 20) { attachment.thumbnail != nil })
        let view = attachment.makeView(width: 330)
        let film = try XCTUnwrap(view.subviews[3] as? UIImageView)
        XCTAssertEqual(film.contentMode, .scaleToFill)
        XCTAssertEqual(try XCTUnwrap(view.subviews[2] as? UIImageView).contentMode, .scaleToFill)
    }

    /// The size recorded when the track was read: what the cache holds at the first announcement for the source.
    private func trackSize(turnedBy angle: CGFloat, name: String) throws -> CGSize {
        let url = folder.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
        try MediaFixtures.writeMovie(320, 180, at: url, turned: CGAffineTransform(rotationAngle: angle))
        let source = url.absoluteString
        let log = RecordedSizeLog(source: source)
        let attachment = VideoAttachment(source: source, theme: theme)
        var reports = 0
        attachment.onLoad = { reports += 1 }
        attachment.beginLoadingIfNeeded()
        XCTAssertTrue(MediaFixtures.spin(until: 20) { reports > 0 }, "the load never reported")
        return try XCTUnwrap(try XCTUnwrap(log.sizes.first, "the track size was never announced"))
    }

    func testV5_TrackTurnedAQuarterIsRecordedUpright() throws {
        let size = try trackSize(turnedBy: .pi / 2, name: "portrait.mp4")
        XCTAssertEqual(size.width, 180, accuracy: 0.01)
        XCTAssertEqual(size.height, 320, accuracy: 0.01)
    }

    func testV5_TrackTurnedByAnOddAngleIsRecordedAsItsBoundingBox() throws {
        let size = try trackSize(turnedBy: .pi / 4, name: "tilted.mp4")
        XCTAssertEqual(size.width, 353.553, accuracy: 0.01, "(320 + 180) x cos 45°")
        XCTAssertEqual(size.height, 353.553, accuracy: 0.01)
    }
}
