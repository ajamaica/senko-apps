import XCTest
import UIKit
@testable import Senko

@MainActor final class NativeAudioPreviewTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audio-preview-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func cover(_ color: UIColor) -> AudioPreviewArtwork {
        .init(data: AudioPreviewFixtures.png(color), red: 1, green: 0, blue: 0)
    }
    func testProgressAndTimeHandleInvalidValuesAndRateLabelsRemainDistinct() {
        for invalid in [Double.nan, .infinity, -.infinity, -1, .greatestFiniteMagnitude] {
            XCTAssertEqual(AudioPreviewFormat.time(invalid), "0:00")
        }
        XCTAssertEqual(AudioPreviewFormat.time(65.9), "1:05")
        XCTAssertEqual(AudioPreviewFormat.position(100, duration: 60), 60)
        XCTAssertEqual(AudioPreviewFormat.position(-1, duration: 60), 0)
        XCTAssertEqual(AudioPreviewFormat.position(.nan, duration: 60), 0)
        XCTAssertEqual(AudioPreviewFormat.position(30, duration: .infinity), 0)
        XCTAssertEqual(AudioPreviewFormat.rates.map(AudioPreviewFormat.rate), ["0.5x", "0.75x", "1x", "1.25x", "1.5x", "2x"])
    }
    func testAVFoundationFindsEmbeddedArtworkAndCoreImageSamplesItsColor() async throws {
        let wave = try AudioPreviewFixtures.wave(in: folder(), seconds: 1)
        let url = try await AudioPreviewFixtures.covered(wave, data: AudioPreviewFixtures.png(.red))
        let result = await AudioPreviewArtworkLoader.shared.load(url)
        let art = try XCTUnwrap(result)
        XCTAssertNotNil(UIImage(data: art.data))
        XCTAssertEqual(art.red, 1, accuracy: 0.02)
        XCTAssertEqual(art.green, 0, accuracy: 0.02)
        XCTAssertEqual(art.blue, 0, accuracy: 0.02)
    }
    func testMissingAndUnillustratedMediaReturnNoArtwork() async throws {
        let directory = try folder()
        let wave = try AudioPreviewFixtures.wave(in: directory, seconds: 1)
        let plain = await AudioPreviewArtworkLoader.shared.load(wave)
        let absent = await AudioPreviewArtworkLoader.shared.load(directory.appendingPathComponent("missing.mp3"))
        XCTAssertNil(plain); XCTAssertNil(absent)
    }
    private actor Gate {
        let started: XCTestExpectation
        var continuation: CheckedContinuation<AudioPreviewArtwork?, Never>?
        init(_ started: XCTestExpectation) { self.started = started }
        func read() async -> AudioPreviewArtwork? {
            await withCheckedContinuation { continuation = $0; started.fulfill() }
        }
        func finish(_ value: AudioPreviewArtwork?) { continuation?.resume(returning: value); continuation = nil }
    }
    func testAnOlderArtworkResponseCannotReplaceTheNewSource() async throws {
        let state = AudioPreviewArtworkState()
        let directory = try folder()
        let started = expectation(description: "old artwork started")
        let gate = Gate(started)
        let old = Task { await state.load(directory.appendingPathComponent("old"), using: { _ in await gate.read() }) }
        await fulfillment(of: [started], timeout: 2)
        let blue = cover(.blue), red = cover(.red)
        await state.load(directory.appendingPathComponent("new"), using: { _ in blue })
        let current = try XCTUnwrap(state.image)
        await gate.finish(red)
        await old.value
        XCTAssertTrue(state.image === current)
    }
    func testCancellationPreventsArtworkPublication() async throws {
        let state = AudioPreviewArtworkState()
        let url = try folder().appendingPathComponent("held")
        let started = expectation(description: "artwork started"), gate = Gate(started)
        let task = Task { await state.load(url, using: { _ in await gate.read() }) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        await gate.finish(cover(.red))
        await task.value
        XCTAssertNil(state.image)
    }
    func testChangingToMissingOrMalformedArtworkClearsPreviousImage() async throws {
        let state = AudioPreviewArtworkState(), url = try folder()
        let red = cover(.red)
        await state.load(url, using: { _ in red })
        XCTAssertNotNil(state.image)
        await state.load(url, using: { _ in nil })
        XCTAssertNil(state.image)
        let invalid = AudioPreviewArtwork(data: Data([1, 2, 3]), red: 0, green: 0, blue: 0)
        await state.load(url, using: { _ in invalid })
        XCTAssertNil(state.image)
    }
    private actor DecodeHold {
        let started: XCTestExpectation
        private var waiter: CheckedContinuation<Void, Never>?
        init(_ started: XCTestExpectation) { self.started = started }
        func wait() async {
            await withCheckedContinuation { waiter = $0; started.fulfill() }
        }
        func release() { waiter?.resume(); waiter = nil }
    }
    func testCancellationDuringTheDecodeStillDropsTheResult() async throws {
        let state = AudioPreviewArtworkState()
        let url = try folder().appendingPathComponent("held"), red = cover(.red)
        let started = expectation(description: "decode started")
        let hold = DecodeHold(started)
        let task = Task {
            await state.load(url, using: { _ in red }, decode: { data in
                await hold.wait()
                return UIImage(data: data)
            })
        }
        await fulfillment(of: [started], timeout: 5)
        task.cancel()
        await hold.release()
        await task.value
        XCTAssertNil(state.image, "the decode finished after the cancel, so nothing publishes")
    }
    func testArtworkPublishesItsTintAndADecodedImage() async throws {
        let state = AudioPreviewArtworkState(), url = try folder(), red = cover(.red)
        await state.load(url, using: { _ in red })
        XCTAssertNotNil(try XCTUnwrap(state.image).cgImage)
    }
    func testFormatLabelTakesTheUppercasedExtensionAsAnArgument() {
        XCTAssertEqual(AudioPreviewFormat.kind(of: URL(fileURLWithPath: "/a/song.mp3")),
                       AppLocalized("\("MP3") audio"))
        XCTAssertTrue(AudioPreviewFormat.kind(of: URL(fileURLWithPath: "/a/song.m4a")).contains("M4A"))
        XCTAssertEqual(AudioPreviewFormat.kind(of: URL(fileURLWithPath: "/a/song")), AppLocalized("Audio"))
    }
    func testTimeKeepsMinutesPastAnHourAndPadsSeconds() {
        XCTAssertEqual(AudioPreviewFormat.time(3_725), "62:05")
        XCTAssertEqual(AudioPreviewFormat.time(0), "0:00")
        XCTAssertEqual(AudioPreviewFormat.time(6_000_000_000), "100000000:00")
    }
    func testExportUsesTheNativeCopyDocumentPicker() throws {
        let url = try AudioPreviewFixtures.wave(in: folder(), seconds: 1)
        let picker = AudioPreviewExport.controller(for: url)
        XCTAssertEqual(picker.documentPickerMode, .exportToService)
        XCTAssertFalse(picker.allowsMultipleSelection)
    }
}
