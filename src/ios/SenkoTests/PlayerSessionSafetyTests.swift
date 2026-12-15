import XCTest
import AVFoundation
import UIKit
@testable import Senko

@MainActor private final class ControlledPlayerAudio: PlayerAudioChannel {
    var active: URL?, loading: URL?
    var loadsImmediately = true
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 12
    var rate: Float = 1
    var plays: [URL] = [], seeks: [Double] = []
    var stops = 0, toggles = 0
    func isActive(url: URL) -> Bool { active == url }
    func isLoading(url: URL) -> Bool { loading == url }
    func play(url: URL) {
        plays.append(url)
        if active == url { isPlaying = true; return }
        active = loadsImmediately ? url : nil
        loading = loadsImmediately ? nil : url
        isPlaying = loadsImmediately
    }
    func togglePlayPause() { toggles += 1; isPlaying.toggle() }
    func seek(to: Double) { seeks.append(to); currentTime = to }
    func stop() { stops += 1; active = nil; loading = nil; isPlaying = false }
}
@MainActor private final class ControlledPlayerVideo: PlayerVideoChannel {
    var currentTime: Double = 0, duration: Double = 30
    var rate: Float = 0
    var failed = false
    var nativePlayer: AVPlayer? { nil }
    var pauses = 0, plays = 0
    var seeks: [Double] = []
    func play() { plays += 1; rate = 1 }
    func pause() { pauses += 1; rate = 0 }
    func seek(to seconds: Double) { seeks.append(seconds); currentTime = seconds }
}
@MainActor private final class PlayerTestWorld {
    let audio = ControlledPlayerAudio()
    var videos: [ControlledPlayerVideo] = []
    var audioPresentations: [URL] = []
    var videoDismissals: [() -> Void] = []
    var holds = 0, releases = 0
    var classifier: @MainActor (URL) async -> PlayerMediaType? = { _ in nil }
    var metadata: @MainActor (URL, @escaping @MainActor @Sendable (PlayerMetadataUpdate) -> Void) async -> Void = { _, update in update(.duration(30)) }
    var time: TimeInterval = 100
    var next = 0
    func services() -> PlayerPlaybackServices {
        .init(audio: audio, makeVideo: { _ in
            let video = ControlledPlayerVideo(); self.videos.append(video); return video
        }, classify: classifier, loadMetadata: metadata,
        presentAudio: { self.audioPresentations.append($0); return nil },
        presentVideo: { _, _, dismissal in self.videoDismissals.append(dismissal); return nil },
        suspend: { self.holds += 1 }, resume: { self.releases += 1 },
        now: { self.time }, nextID: { self.next += 1; return String(format: "%08x", self.next) },
        openTimeout: 0.15, metadataTimeout: 0.08, pollInterval: 0.005)
    }
}

@MainActor final class PlayerSessionSafetyTests: XCTestCase {
    private let first = URL(fileURLWithPath: "/fixtures/first.m4a")
    private let second = URL(fileURLWithPath: "/fixtures/second.m4a")
    private let clip = URL(fileURLWithPath: "/fixtures/clip.mp4")
    private func value(_ result: PlayerBridgeResult) throws -> [String: Any] { try result.get().object }
    private func error(_ result: PlayerBridgeResult) -> String? {
        if case .failure(let error) = result { return error.message }; return nil
    }
    private func open(_ engine: PlayerSessions, _ url: URL) async throws -> [String: Any] {
        try await withCheckedContinuation { continuation in
            engine.open(url: url, guestPath: "/guest/" + url.lastPathComponent) { continuation.resume(returning: $0) }
        }.get().object
    }
    private func id(_ value: [String: Any]) throws -> String { try XCTUnwrap(value["session_id"] as? String) }

    func testNewAudioInvalidatesOlderIDWithoutStoppingSameFile() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let old = try id(await open(engine, first)), new = try id(await open(engine, first))
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(error(engine.status(old)), "Session '\(old)' not found")
        XCTAssertEqual(world.audio.stops, 0)
        XCTAssertEqual(engine.list().object["count"] as? Int, 1)
        _ = engine.stop(new)
        XCTAssertEqual(world.audio.stops, 1)
        XCTAssertEqual(world.holds, 0); XCTAssertEqual(world.releases, 0)
    }
    func testStaleSessionCannotPauseSeekOrStopChatPlayback() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let session = try id(await open(engine, first))
        world.audio.play(url: second); world.audio.currentTime = 7; world.audio.rate = 1.5
        let status = try value(engine.status(session))
        XCTAssertEqual(status["status"] as? String, "stopped")
        XCTAssertEqual(status["current_time"] as? Double, 0)
        XCTAssertEqual(status["duration"] as? Double, 0)
        XCTAssertEqual(status["rate"] as? Float, 1)
        let rows = try XCTUnwrap(engine.list().object["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["status"] as? String, "stopped")
        XCTAssertEqual(try value(engine.pause(session))["current_time"] as? Double, 7)
        XCTAssertEqual(try value(engine.seek(session, seconds: 80))["current_time"] as? Double, 80)
        XCTAssertEqual(world.audio.toggles, 0); XCTAssertTrue(world.audio.seeks.isEmpty)
        _ = engine.stop(session)
        XCTAssertEqual(world.audio.stops, 0); XCTAssertEqual(world.audio.active, second)
    }
    func testResumeRestartsTheSessionFileAfterChatTakesOver() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let session = try id(await open(engine, first))
        world.audio.play(url: second)
        XCTAssertEqual(try value(engine.resume(session))["status"] as? String, "playing")
        XCTAssertEqual(world.audio.plays, [first, second, first])
        XCTAssertEqual(world.audio.active, first)
        _ = engine.stop(session)
    }
    func testAudioTimeoutRepliesOnceAndCancelsItsPendingLoad() async throws {
        let world = PlayerTestWorld(); world.audio.loadsImmediately = false
        let engine = PlayerSessions(services: world.services())
        let completed = expectation(description: "deadline"), heartbeat = expectation(description: "main actor remains responsive")
        var replies: [PlayerBridgeResult] = []
        engine.open(url: first, guestPath: "/guest/a") { replies.append($0); completed.fulfill() }
        Task { @MainActor in heartbeat.fulfill() }
        await fulfillment(of: [completed, heartbeat], timeout: 1)
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(error(try XCTUnwrap(replies.first)), "Could not play /guest/a")
        XCTAssertEqual(engine.list().object["count"] as? Int, 0)
        XCTAssertEqual(world.audio.stops, 1); XCTAssertNil(world.audio.loading)
        world.audio.active = first
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(replies.count, 1)
    }
    func testAudioTimeoutPreservesANewerChatLoad() async throws {
        let world = PlayerTestWorld(); world.audio.loadsImmediately = false
        let engine = PlayerSessions(services: world.services())
        let completed = expectation(description: "deadline")
        engine.open(url: first, guestPath: "/a") { XCTAssertEqual(self.error($0), "Could not play /a"); completed.fulfill() }
        world.audio.play(url: second)
        await fulfillment(of: [completed], timeout: 1)
        XCTAssertEqual(world.audio.stops, 0); XCTAssertEqual(world.audio.loading, second)
    }
    func testSupersedingPendingAudioCompletesOldRequestExactlyOnce() async throws {
        let world = PlayerTestWorld(); world.audio.loadsImmediately = false
        let engine = PlayerSessions(services: world.services())
        var old: [PlayerBridgeResult] = []
        engine.open(url: first, guestPath: "/first") { old.append($0) }
        world.audio.loadsImmediately = true
        let session = try id(await open(engine, second))
        XCTAssertEqual(old.count, 1); XCTAssertEqual(error(try XCTUnwrap(old.first)), "Could not play /first")
        XCTAssertEqual(world.audio.active, second)
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(old.count, 1)
        _ = engine.stop(session)
    }
    func testStopDuringAudioLoadCompletesRequestAndPreventsLateSuccess() async throws {
        let world = PlayerTestWorld(); world.audio.loadsImmediately = false
        let engine = PlayerSessions(services: world.services())
        var replies: [PlayerBridgeResult] = []
        engine.open(url: first, guestPath: "/first") { replies.append($0) }
        let rows = try XCTUnwrap(engine.list().object["sessions"] as? [[String: Any]])
        let session = try id(XCTUnwrap(rows.first))
        _ = engine.stop(session)
        XCTAssertEqual(replies.count, 1); XCTAssertEqual(world.audio.stops, 1)
        world.audio.active = first
        try await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(replies.count, 1)
    }
    func testDelayedAudioReplyReportsLoadedPausedState() async throws {
        let world = PlayerTestWorld(); world.audio.loadsImmediately = false
        let engine = PlayerSessions(services: world.services())
        let completed = expectation(description: "loaded")
        var output: PlayerBridgeResult?
        engine.open(url: first, guestPath: "/first") { output = $0; completed.fulfill() }
        XCTAssertNil(output)
        world.audio.active = first; world.audio.duration = 27; world.audio.isPlaying = false
        await fulfillment(of: [completed], timeout: 1)
        let reply = try value(XCTUnwrap(output))
        XCTAssertEqual(reply["duration"] as? Double, 27)
        XCTAssertEqual(reply["status"] as? String, "paused")
        _ = engine.stop(try id(reply))
    }
    func testMetadataTimeoutDoesNotWaitForUncooperativeLoaderAndIgnoresLateResults() async throws {
        let world = PlayerTestWorld()
        var finish: CheckedContinuation<Void, Never>?
        var publish: (@MainActor @Sendable (PlayerMetadataUpdate) -> Void)?
        world.metadata = { _, update in
            publish = update; update(.duration(9))
            await withCheckedContinuation { finish = $0 }
            update(.duration(999))
        }
        let engine = PlayerSessions(services: world.services())
        let done = expectation(description: "bounded metadata")
        var replies: [PlayerBridgeResult] = []
        engine.open(url: clip, guestPath: "/clip") { replies.append($0); done.fulfill() }
        await fulfillment(of: [done], timeout: 1)
        let output = try value(XCTUnwrap(replies.first)), session = try id(output)
        XCTAssertEqual(output["duration"] as? Double, 9)
        XCTAssertEqual(output["codec"] as? String, "unknown")
        XCTAssertEqual(world.videoDismissals.count, 1)
        publish?(.track(index: 0, video: true, codec: "late", width: 5, height: 5))
        finish?.resume(); finish = nil
        await Task.yield()
        XCTAssertEqual(replies.count, 1); XCTAssertEqual(world.videoDismissals.count, 1)
        _ = engine.stop(session)
        XCTAssertEqual(world.holds, 1); XCTAssertEqual(world.releases, 1)
    }
    func testClassificationTimeoutCreatesNoSessionAndCannotStartLatePlayback() async throws {
        let world = PlayerTestWorld()
        var finish: CheckedContinuation<PlayerMediaType?, Never>?
        world.classifier = { _ in await withCheckedContinuation { finish = $0 } }
        let engine = PlayerSessions(services: world.services())
        let done = expectation(description: "bounded classification")
        var replies: [PlayerBridgeResult] = []
        engine.open(url: URL(fileURLWithPath: "/a.unknown"), guestPath: "/guest/unknown") { replies.append($0); done.fulfill() }
        await fulfillment(of: [done], timeout: 1)
        XCTAssertEqual(error(try XCTUnwrap(replies.first)), "Unsupported media file: /guest/unknown")
        finish?.resume(returning: .audio); finish = nil
        await Task.yield()
        XCTAssertEqual(replies.count, 1); XCTAssertTrue(world.audio.plays.isEmpty)
        XCTAssertEqual(engine.list().object["count"] as? Int, 0)
    }
    func testStopDuringMetadataPreventsPresentationAndBalancesHold() async throws {
        let world = PlayerTestWorld()
        var finish: CheckedContinuation<Void, Never>?
        let started = expectation(description: "loader started")
        world.metadata = { _, _ in await withCheckedContinuation { finish = $0; started.fulfill() } }
        let engine = PlayerSessions(services: world.services())
        var replies: [PlayerBridgeResult] = []
        engine.open(url: clip, guestPath: "/clip") { replies.append($0) }
        await fulfillment(of: [started], timeout: 1)
        let rows = try XCTUnwrap(engine.list().object["sessions"] as? [[String: Any]])
        let session = try id(XCTUnwrap(rows.first))
        _ = engine.stop(session)
        finish?.resume(); finish = nil
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(replies.count, 1)
        XCTAssertEqual(error(try XCTUnwrap(replies.first)), "Session '\(session)' not found")
        XCTAssertTrue(world.videoDismissals.isEmpty)
        XCTAssertEqual(world.holds, 1); XCTAssertEqual(world.releases, 1)
        XCTAssertEqual(world.videos.first?.pauses, 1)
    }
    func testOverlappingVideoDismissalAndStopReleaseEachHoldOnce() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let a = try id(await open(engine, clip)), b = try id(await open(engine, clip))
        XCTAssertEqual(world.holds, 2); XCTAssertEqual(world.releases, 0)
        world.videoDismissals[0]()
        XCTAssertEqual(world.releases, 1); XCTAssertNotNil(error(engine.status(a)))
        _ = engine.stop(a); world.videoDismissals[0]()
        XCTAssertEqual(world.releases, 1)
        _ = engine.stop(b); world.videoDismissals[1]()
        XCTAssertEqual(world.releases, 2)
        XCTAssertEqual(world.videos.map(\.pauses), [1, 1])
    }
    func testListIsOldestFirstWhenCreationTimesTie() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let a = try id(await open(engine, clip)), b = try id(await open(engine, clip)), c = try id(await open(engine, clip))
        let rows = try XCTUnwrap(engine.list().object["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["session_id"] as? String }, [a, b, c])
        for id in [a, b, c] { _ = engine.stop(id) }
    }
    func testVideoFailureIsOnlyInStatusAndAllNumbersStayJSONSafe() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let session = try id(await open(engine, clip)), video = try XCTUnwrap(world.videos.first)
        video.failed = true; video.currentTime = .nan; video.duration = .infinity; video.rate = .nan
        let status = try value(engine.status(session)), list = engine.list().object
        XCTAssertEqual(status["status"] as? String, "error")
        let rows = try XCTUnwrap(list["sessions"] as? [[String: Any]])
        XCTAssertEqual(rows.first?["status"] as? String, "paused")
        XCTAssertNil(rows.first?["rate"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(status)); XCTAssertTrue(JSONSerialization.isValidJSONObject(list))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(try value(engine.pause(session))))
        _ = engine.stop(session)
    }
    func testSeekClampsBothPlayersAndMissingIDTakesPrecedenceOverNaN() async throws {
        let world = PlayerTestWorld(), engine: PlayerSessions
        engine = PlayerSessions(services: world.services())
        let audioID = try id(await open(engine, first)), videoID = try id(await open(engine, clip))
        for (id, upper) in [(audioID, 12.0), (videoID, 30.0)] {
            XCTAssertEqual(try value(engine.seek(id, seconds: -3))["current_time"] as? Double, 0)
            XCTAssertEqual(try value(engine.seek(id, seconds: 999))["current_time"] as? Double, upper)
            for invalid in [Double.nan, .infinity, -.infinity] { XCTAssertEqual(error(engine.seek(id, seconds: invalid)), "Invalid seek position") }
        }
        XCTAssertEqual(world.audio.seeks, [0, 12]); XCTAssertEqual(world.videos.first?.seeks, [0, 30])
        XCTAssertEqual(error(engine.seek("absent", seconds: .nan)), "Session 'absent' not found")
        _ = engine.stop(audioID); _ = engine.stop(videoID)
    }
    func testUnknownExtensionUsesTheInspectedTrackKind() async throws {
        for kind in [PlayerMediaType.audio, .video] {
            let world = PlayerTestWorld()
            world.classifier = { _ in kind }
            let engine = PlayerSessions(services: world.services())
            let result = try await open(engine, URL(fileURLWithPath: "/fixture/unknown.container"))
            XCTAssertEqual(result["media_type"] as? String, kind.rawValue)
            XCTAssertEqual(world.audio.plays.count, kind == .audio ? 1 : 0)
            XCTAssertEqual(world.videos.count, kind == .video ? 1 : 0)
            _ = engine.stop(try id(result))
        }
    }
    func testReentrantSupersededCallbackCannotRestoreAnOlderAudioRequest() async throws {
        let world = PlayerTestWorld(); world.audio.loadsImmediately = false
        let engine = PlayerSessions(services: world.services())
        let newest = URL(fileURLWithPath: "/fixtures/newest.m4a")
        var replies: [String: PlayerBridgeResult] = [:]
        engine.open(url: first, guestPath: "/first") {
            replies["first"] = $0
            engine.open(url: newest, guestPath: "/newest") { replies["newest"] = $0 }
        }
        world.audio.loadsImmediately = true
        engine.open(url: second, guestPath: "/second") { replies["second"] = $0 }
        XCTAssertEqual(error(try XCTUnwrap(replies["first"])), "Could not play /first")
        XCTAssertEqual(error(try XCTUnwrap(replies["second"])), "Could not play /second")
        let current = try value(XCTUnwrap(replies["newest"]))
        XCTAssertEqual(world.audio.active, newest)
        XCTAssertEqual(engine.list().object["count"] as? Int, 1)
        _ = engine.stop(try id(current))
    }
    func testAnOlderClassificationCannotSupersedeNewerAudio() async throws {
        let world = PlayerTestWorld()
        var finish: CheckedContinuation<PlayerMediaType?, Never>?
        let started = expectation(description: "classifying")
        world.classifier = { _ in await withCheckedContinuation { finish = $0; started.fulfill() } }
        let engine = PlayerSessions(services: world.services())
        var old: PlayerBridgeResult?
        engine.open(url: URL(fileURLWithPath: "/old.data"), guestPath: "/old") { old = $0 }
        await fulfillment(of: [started], timeout: 1)
        let current = try id(await open(engine, second))
        finish?.resume(returning: .audio); finish = nil
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(error(try XCTUnwrap(old)), "Could not play /old")
        XCTAssertEqual(world.audio.active, second)
        XCTAssertEqual(engine.list().object["count"] as? Int, 1)
        _ = engine.stop(current)
    }

}

final class PlayerMetadataAndSceneTests: XCTestCase {
    func testFirstVideoCodecWinsRegardlessOfCallbackOrderAndLastVideoSizeTruncates() {
        var metadata = PlayerMetadataSummary()
        metadata.accept(.track(index: 2, video: false, codec: "aac", width: nil, height: nil))
        metadata.accept(.track(index: 1, video: true, codec: "hvc1", width: 160.9, height: 90.8))
        metadata.accept(.track(index: 0, video: true, codec: "avc1", width: 320, height: 240))
        XCTAssertEqual(metadata.codec, "avc1"); XCTAssertEqual(metadata.width, 160); XCTAssertEqual(metadata.height, 90)
    }
    func testMissingVideoFormatDoesNotBorrowAnAudioCodec() {
        var metadata = PlayerMetadataSummary()
        metadata.accept(.track(index: 1, video: false, codec: "aac", width: nil, height: nil))
        metadata.accept(.track(index: 0, video: true, codec: nil, width: nil, height: nil))
        XCTAssertEqual(metadata.codec, "unknown")
    }
    func testWithoutVideoTheFirstAvailableTrackFormatWinsAndInvalidNumbersAreSafe() {
        var metadata = PlayerMetadataSummary()
        metadata.accept(.track(index: 2, video: false, codec: "last", width: nil, height: nil))
        metadata.accept(.track(index: 0, video: false, codec: nil, width: nil, height: nil))
        metadata.accept(.track(index: 1, video: false, codec: "aac", width: nil, height: nil))
        XCTAssertEqual(metadata.codec, "aac")
        metadata.accept(.duration(.infinity)); XCTAssertEqual(metadata.duration, 0)
        metadata.accept(.track(index: 3, video: true, codec: "avc1", width: .nan, height: .greatestFiniteMagnitude))
        XCTAssertEqual(metadata.width, 0); XCTAssertEqual(metadata.height, 0)
    }
    func testActiveKeyWindowWinsOverEarlierBackgroundAndForegroundScenes() {
        let scenes: [PlayerSceneCandidate] = [
            .init(activation: .background, hasKeyWindow: true, hasWindow: true),
            .init(activation: .inactive, hasKeyWindow: true, hasWindow: true),
            .init(activation: .active, hasKeyWindow: false, hasWindow: true),
            .init(activation: .active, hasKeyWindow: true, hasWindow: true)]
        XCTAssertEqual(PlayerSceneSelection.index(in: scenes), 3)
        XCTAssertEqual(PlayerSceneSelection.index(in: Array(scenes.prefix(3))), 1)
        XCTAssertEqual(PlayerSceneSelection.index(in: Array(scenes.prefix(1))), 0)
    }
    func testSceneWithoutUsableWindowIsSkippedAndEmptyScenesHaveNoPresenter() {
        XCTAssertNil(PlayerSceneSelection.index(in: []))
        XCTAssertNil(PlayerSceneSelection.index(in: [.init(activation: .active, hasKeyWindow: true, hasWindow: false)]))
        XCTAssertEqual(PlayerSceneSelection.index(in: [
            .init(activation: .active, hasKeyWindow: true, hasWindow: false),
            .init(activation: .background, hasKeyWindow: false, hasWindow: true)]), 1)
    }
}
