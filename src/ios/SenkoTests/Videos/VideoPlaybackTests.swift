import AVFoundation
import QuartzCore
import UIKit
import XCTest
@testable import Senko

/// A small project in the managed Videos library: a 4 s color matte under a 2 s title, 320x180 at
/// 24 fps, playhead at `frame`. No media decode, so playback starts as soon as frames render.
enum VideoPlaybackFixture {
    static let fps: Int64 = 24
    static func make(frame: Int64 = 0) throws -> VideoProject {
        let id = UUID()
        let root = try VideosWorker.directory().appendingPathComponent(id.uuidString)
        let session = try VideoSession(root: root, create: VideoJSON.object(["name": .string("Playback fixture"), "width": .integer(320), "height": .integer(180), "fps": .integer(fps), "video": .integer(2), "audio": .integer(1)]).data())
        func edit(_ command: String, _ params: [String: VideoJSON]) throws -> VideoJSON {
            try JSONDecoder().decode(VideoJSON.self, from: session.call(5, VideoJSON.object(["id": .string(command), "params": .object(params)]).data()).bytes)
        }
        let matte = try edit("file.newColorMatte", ["color": .string("#c03020"), "seconds": .integer(4)])["output"]["item"]
        _ = try edit("timeline.place", ["item": matte, "track": .string("V1"), "audio": .bool(false)])
        _ = try edit("playhead.set", ["frame": .integer(0)])
        _ = try edit("graphics.newText", ["text": .string("Senko"), "size": .integer(18), "seconds": .integer(2), "position": .array([.integer(160), .integer(90)])])
        _ = try edit("playhead.set", ["frame": .integer(frame)])
        try session.close()
        return VideoProject(id: id, title: "Playback fixture", modified: Date(), root: root, duration: 4, thumbnail: root.appendingPathComponent("thumbnail.png"))
    }

    /// Polls the main actor (the display link keeps running) until `done` or `seconds` pass.
    @MainActor static func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
}

@MainActor
final class VideoPlaybackTests: XCTestCase {
    private var model: VideosModel!
    private var project: VideoProject!

    override func setUp() async throws {
        project = try VideoPlaybackFixture.make(frame: 6)
        model = VideosModel()
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { self.model.open && !self.model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        XCTAssertEqual(model.frame, 6)
    }

    override func tearDown() async throws {
        if let model {
            _ = model.playback.stop()
            _ = await VideoPlaybackFixture.wait(10) { !model.busy }
            model.close()
            _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
        }
        if let project { try? FileManager.default.removeItem(at: project.root) }
        model = nil; project = nil
    }

    private func committedFrame() -> Int64 { model.snapshot["sequence"]["playhead"].int / model.ticksPerFrame }

    /// Never auto-play: opening a project leaves playback idle and starts no player.
    func testOpenDoesNotPlay() async throws {
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.playback.phase, .idle)
        XCTAssertFalse(model.isPlaying)
        let calls = await model.worker.playCalls
        XCTAssertEqual(calls, 0, "SV_PLAY after open")
    }

    /// Never auto-play: an import leaves playback idle and starts no player.
    func testImportDoesNotPlay() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let still = folder.appendingPathComponent("still.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 18)).image { context in
            UIColor.systemOrange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
        }
        try XCTUnwrap(image.pngData()).write(to: still)
        let before = model.media.count
        let clips = model.tracks.flatMap { $0["items"].array }.count
        model.importMedia(still)
        let imported = await VideoPlaybackFixture.wait(10) { !self.model.busy && self.model.media.count > before }
        XCTAssertTrue(imported, model.error ?? "import timed out")
        XCTAssertEqual(model.tracks.flatMap { $0["items"].array }.count, clips + 1, "the import is placed on the timeline")
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.playback.phase, .idle)
        XCTAssertFalse(model.isPlaying)
        let calls = await model.worker.playCalls
        XCTAssertEqual(calls, 0, "SV_PLAY after import")
    }

    /// Item and clip ids restart per project, so the filmstrip store is cleared when a project opens or closes and after
    /// a relink: no strip or clip header shows another project's (or the old file's) pictures.
    func testFilmstripStoreClearsWithTheProjectAndOnRelink() async throws {
        let store = model.filmstrips
        let clip = try XCTUnwrap(model.tracks.first?["items"].array.first)
        func seed() async {
            let request = VideoFilmstripRequest(clip: clip["clip"].int, start: clip["start"].int, duration: model.ticksPerFrame * 24, count: 2, height: 48)
            let span = VideoFilmstripSpan(item: clip["item"].int, from: 0, to: 1, count: 2, height: 48)
            let images = await store.frames(request, span: span)
            XCTAssertEqual(images?.count, 2, "the matte's tiles")
            store.remember(clip: clip["clip"].int, [span])
            XCTAssertFalse(store.last(clip: clip["clip"].int).isEmpty)
        }
        await seed()
        var generation = store.generation
        model.close()
        let closed = await VideoPlaybackFixture.wait(10) { !self.model.open && !self.model.busy }
        XCTAssertTrue(closed)
        XCTAssertGreaterThan(store.generation, generation, "closing clears")
        XCTAssertTrue(store.last(clip: clip["clip"].int).isEmpty)
        generation = store.generation
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { self.model.open && !self.model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        XCTAssertGreaterThan(store.generation, generation, "opening clears")
        await seed()
        // Relink the matte's neighbour: a still, relinked to another file.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func still(_ name: String, _ color: UIColor) throws -> URL {
            let url = folder.appendingPathComponent(name)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 18)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
            }
            try XCTUnwrap(image.pngData()).write(to: url)
            return url
        }
        let before = model.media.count
        model.importMedia(try still("a.png", .systemOrange))
        let imported = await VideoPlaybackFixture.wait(10) { !self.model.busy && self.model.media.count > before }
        XCTAssertTrue(imported, model.error ?? "import timed out")
        let item = try XCTUnwrap(model.media.last?["item"].int)
        store.remember(clip: clip["clip"].int, store.last(clip: clip["clip"].int).map(\.span))
        XCTAssertFalse(store.last(clip: clip["clip"].int).isEmpty, "an import keeps the tiles")
        generation = store.generation
        model.importMedia(try still("b.png", .systemTeal), relink: item, force: true)
        let relinked = await VideoPlaybackFixture.wait(10) { !self.model.busy && self.store(generation) }
        XCTAssertTrue(relinked, model.error ?? "relink timed out")
        XCTAssertTrue(store.last(clip: clip["clip"].int).isEmpty, "a relink clears")
    }
    private func store(_ before: Int) -> Bool { model.filmstrips.generation > before }

    /// VoiceOver hears "Playing" when playback starts and when it resumes after a stall.
    func testAnnouncements() {
        XCTAssertEqual(VideoTransport.announcement(from: .idle, to: .preparing(progress: 0)), AppLocalized("Preparing preview"))
        XCTAssertEqual(VideoTransport.announcement(from: .playing, to: .stalled(progress: 0.2)), AppLocalized("Preparing preview"))
        XCTAssertEqual(VideoTransport.announcement(from: .preparing(progress: 0.9), to: .playing), AppLocalized("Playing"))
        XCTAssertEqual(VideoTransport.announcement(from: .stalled(progress: 0.9), to: .playing), AppLocalized("Playing"))
        XCTAssertNil(VideoTransport.announcement(from: .preparing(progress: 0.1), to: .preparing(progress: 0.2)))
        XCTAssertNil(VideoTransport.announcement(from: .playing, to: .idle))
    }

    private func playUntilPlaying() async {
        model.togglePlay()
        XCTAssertTrue(model.isPlaying)
        let playing = await VideoPlaybackFixture.wait(3) { self.model.playback.phase == .playing }
        XCTAssertTrue(playing, "phase \(model.playback.phase) after 3 s")
    }

    func testPlayStartsAndAdvancesClock() async throws {
        await playUntilPlaying()
        XCTAssertNotNil(model.playback.frameImage, "the monitor shows a rendered frame")
        print("VideoPlaybackTests clock:", model.playback.timerClock ? "timer" : "audio engine")
        XCTAssertTrue([640, 480, 360].contains(model.playback.maxEdge), "maxEdge \(model.playback.maxEdge)")
        let first = model.playback.clockFrame
        XCTAssertGreaterThanOrEqual(first, 6, "plays from the playhead")
        // Measured, not nominal, time: a loaded simulator may oversleep.
        let began = CACurrentMediaTime()
        try await Task.sleep(for: .seconds(1))
        let advanced = Double(model.playback.clockFrame - first), elapsed = CACurrentMediaTime() - began
        let expected = elapsed * Double(VideoPlaybackFixture.fps)
        XCTAssertGreaterThanOrEqual(advanced, Double(VideoPlaybackFixture.fps) * 0.8, "clock advanced \(advanced) frames in 1 s")
        XCTAssertEqual(advanced, expected, accuracy: expected * 0.25, "clock advanced \(advanced) frames in \(elapsed) s")
        XCTAssertEqual(model.frame, model.playback.clockFrame, "the ruler follows the playback clock")
        if let range = model.playback.readyRange { XCTAssertLessThanOrEqual(range.lowerBound, model.playback.clockFrame + 1) }
    }

    func testToggleWhilePreparingCancels() async throws {
        model.togglePlay()
        guard case .preparing = model.playback.phase else { return XCTFail("phase \(model.playback.phase) right after Play") }
        model.togglePlay()
        XCTAssertEqual(model.playback.phase, .idle)
        XCTAssertFalse(model.isPlaying)
        let committed = await VideoPlaybackFixture.wait(5) { !self.model.busy }
        XCTAssertTrue(committed)
        XCTAssertEqual(committedFrame(), 6, "the playhead stays where playback was asked to start")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.playback.phase, .idle, "a cancelled start never comes back")
        XCTAssertNil(model.error)
    }

    func testPauseCommitsPlayhead() async throws {
        await playUntilPlaying()
        try await Task.sleep(for: .milliseconds(500))
        model.togglePlay()
        XCTAssertEqual(model.playback.phase, .idle)
        let stopped = model.frame
        XCTAssertGreaterThan(stopped, 6)
        let committed = await VideoPlaybackFixture.wait(5) { !self.model.busy && self.committedFrame() == stopped }
        XCTAssertTrue(committed, "playhead \(committedFrame()), stopped at \(stopped)")
        XCTAssertEqual(model.frame, stopped)
    }

    func testExternalChangeStopsPlayback() async throws {
        let media = model.media.count
        await playUntilPlaying()
        let library = try VideosWorker.directory()
        let inspected = try JSONDecoder().decode(VideoJSON.self, from: VideoSession.agent(["inspect", project.id.uuidString], library: library))
        let version = inspected["version"].text.isEmpty ? inspected["output"]["version"] : inspected["version"]
        let request = try String(decoding: VideoJSON.object(["version": version, "id": .string("file.newColorMatte"), "params": .object(["color": .string("#2040c0"), "seconds": .integer(1)])]).data(), as: UTF8.self)
        _ = try VideoSession.agent(["run", project.id.uuidString, request], library: library)
        // The model's own observer picks this up, as it does for the agent tool.
        NotificationCenter.default.post(name: .senkoVideosChanged, object: nil)
        let synced = await VideoPlaybackFixture.wait(5) { self.model.playback.phase == .idle && !self.model.busy }
        XCTAssertTrue(synced, "phase \(model.playback.phase)")
        let latest = try await model.worker.inspect()
        XCTAssertEqual(model.snapshot["revision"], latest["revision"], "the preview shows the agent's edit")
        XCTAssertEqual(model.media.count, media + 1, "the agent's matte is in Media")
    }

    func testInterruptionPausesWithoutResume() async throws {
        await playUntilPlaying()
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        XCTAssertEqual(model.playback.phase, .idle)
        let paused = model.frame
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue, AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue])
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.playback.phase, .idle, "never resumes by itself")
        let committed = await VideoPlaybackFixture.wait(5) { !self.model.busy }
        XCTAssertTrue(committed)
        XCTAssertEqual(committedFrame(), paused)
    }

    func testSessionDeactivationPauses() async throws {
        await playUntilPlaying()
        NotificationCenter.default.post(name: AVAudioSession.didBecomeInactiveNotification, object: AVAudioSession.sharedInstance())
        XCTAssertEqual(model.playback.phase, .idle)
    }

    func testNewOutputKeepsPlaying() async throws {
        await playUntilPlaying()
        let engine = try XCTUnwrap(model.playback.engine)
        // Headphones plugged in: a new route, then the engine stops for the new hardware format.
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue])
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
        XCTAssertTrue(model.isPlaying, "phase \(model.playback.phase)")
        XCTAssertNotNil(model.playback.engine)
        XCTAssertFalse(model.playback.engine === engine, "a new engine pulls from the same player")
        let before = model.playback.clockFrame
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertGreaterThan(model.playback.clockFrame, before, "the clock keeps running")
        XCTAssertTrue(model.isPlaying)
    }

    func testRouteLossPauses() async throws {
        await playUntilPlaying()
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: AVAudioSession.sharedInstance(), userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        XCTAssertEqual(model.playback.phase, .idle)
    }

    // MARK: Task 6: lighter paused preview, scrub frames, ready band

    func testUpdateSkipsUnchangedPreview() async throws {
        let before = await model.worker.previewLog.count
        try await model.update()
        try await model.update()
        var log = await model.worker.previewLog
        XCTAssertEqual(log.count, before, "same revision, frame and renderer: no new still")
        // Selecting a clip bumps the revision but never changes the picture.
        let clip = try XCTUnwrap(model.tracks.flatMap { $0["items"].array }.first)["clip"]
        model.run("timeline.select", ["clips": .array([clip])])
        _ = await VideoPlaybackFixture.wait(5) { !self.model.busy }
        log = await model.worker.previewLog
        XCTAssertEqual(log.count, before, "a selection renders nothing")
        XCTAssertNotEqual(model.selectedClip, .null)
        // A new frame renders once, at full size.
        model.run("playhead.set", ["frame": .integer(12)])
        _ = await VideoPlaybackFixture.wait(5) { !self.model.busy }
        try await model.update()
        log = await model.worker.previewLog
        XCTAssertEqual(log.count, before + 1, "one still for the moved playhead")
        XCTAssertEqual(log.last?.frame, 12)
        XCTAssertNil(log.last?.size ?? nil, "the paused still is full size")
        XCTAssertNil(model.error)
    }

    func testScrubRequestsSmallLatestWins() async throws {
        let before = await model.worker.previewLog.count
        for frame in [10, 20, 30, 40, 50] as [Int64] { model.scrub(to: frame) }
        let shown = await VideoPlaybackFixture.wait(5) { self.model.scrubImage != nil }
        XCTAssertTrue(shown, "a scrub frame appears")
        // Let the newest request land (and nothing after it).
        var polls = 0
        while await model.worker.previewLog.count < before + 2, polls < 100 { polls += 1; try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(300))
        let scrubs = Array(await model.worker.previewLog.dropFirst(before))
        XCTAssertEqual(scrubs.map(\.frame), [10, 50], "one in flight, then only the newest")
        XCTAssertEqual(scrubs.map(\.size), [VideosModel.scrubEdge, VideosModel.scrubEdge])
        let image = try XCTUnwrap(model.scrubImage)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height) * image.scale, CGFloat(VideosModel.scrubEdge))
        // Release: the playhead commits and the full still replaces the small frame.
        model.endScrub(at: 50)
        let released = await VideoPlaybackFixture.wait(5) { !self.model.busy && self.model.scrubImage == nil }
        XCTAssertTrue(released)
        let last = await model.worker.previewLog.last
        XCTAssertEqual(last?.frame, 50)
        XCTAssertNil(last?.size ?? nil, "full size on release")
        XCTAssertEqual(committedFrame(), 50)
    }

    func testScrubWhilePlayingStopsPlayback() async throws {
        await playUntilPlaying()
        model.scrub(to: 30)
        XCTAssertFalse(model.isPlaying, "grabbing the playhead stops playback")
        model.endScrub(at: 30)
        let committed = await VideoPlaybackFixture.wait(5) { !self.model.busy && self.committedFrame() == 30 }
        XCTAssertTrue(committed)
    }

    /// A cancelled drag (no onEnded): the timeline's GestureState reset ends the scrub at the last
    /// dragged frame; a late onEnded for the same drag does nothing more.
    func testCancelledDragCommitsOnceAndClears() async throws {
        await playUntilPlaying()
        model.scrub(to: 30)
        XCTAssertEqual(model.frame, 30, "the playhead follows the drag")
        _ = await VideoPlaybackFixture.wait(5) { self.model.scrubImage != nil }
        model.endScrub(at: 30)   // the cancellation
        model.endScrub(at: 70)   // a stray end for the same drag: ignored
        let committed = await VideoPlaybackFixture.wait(5) { !self.model.busy && self.model.scrubImage == nil }
        XCTAssertTrue(committed, "the small frame gives way to the full still")
        XCTAssertEqual(committedFrame(), 30)
        XCTAssertFalse(model.isPlaying)
        // A later edit still re-renders normally (scrubbing is over).
        model.run("playhead.set", ["frame": .integer(40)])
        _ = await VideoPlaybackFixture.wait(5) { !self.model.busy }
        XCTAssertEqual(committedFrame(), 40)
        XCTAssertNil(model.scrubImage)
    }

    /// Safety net: a drag that never reports its end does not freeze the monitor on a small frame.
    func testUnfinishedScrubIsClearedByPlay() async throws {
        model.scrub(to: 30)
        _ = await VideoPlaybackFixture.wait(5) { self.model.scrubImage != nil }
        model.togglePlay()
        XCTAssertNil(model.scrubImage)
        XCTAssertTrue(model.isPlaying)
        XCTAssertGreaterThanOrEqual(model.playback.clockFrame, 30, "plays from the dragged frame")
    }

    /// §4.1: selecting stays usable while the preview prepares or plays.
    func testSelectionWhilePlayingKeepsPlaying() async throws {
        await playUntilPlaying()
        let before = await model.worker.previewLog.count
        let clip = try XCTUnwrap(model.tracks.flatMap { $0["items"].array }.first)["clip"]
        model.run("timeline.select", ["clips": .array([clip])])
        XCTAssertTrue(model.isPlaying)
        let selected = await VideoPlaybackFixture.wait(5) { !self.model.busy && self.model.selectedClip != .null }
        XCTAssertTrue(selected)
        XCTAssertTrue(model.isPlaying, "phase \(model.playback.phase)")
        let log = await model.worker.previewLog
        XCTAssertEqual(log.count, before, "selection renders no still")
        // Nor scans the paused band while playing (it shows the live range; frames are cached).
        XCTAssertTrue(model.readyRanges.isEmpty, "ranges \(model.readyRanges) refreshed while playing")
        XCTAssertNil(model.error)
    }

    func testMergeReadyRanges() {
        XCTAssertEqual(VideosModel.merge([20...30, 0...5, 6...9, 25...40, 50...50]), [0...9, 20...40, 50...50])
        XCTAssertEqual(VideosModel.merge([]), [])
    }

    func testReadyRangesAfterPause() async throws {
        await playUntilPlaying()
        try await Task.sleep(for: .milliseconds(600))
        model.togglePlay()
        let stopped = model.frame
        let refreshed = await VideoPlaybackFixture.wait(5) { !self.model.busy && !self.model.readyRanges.isEmpty }
        XCTAssertTrue(refreshed, "the paused band reads the cache after a pause")
        XCTAssertTrue(model.readyRanges.contains { $0.contains(stopped) || $0.contains(stopped - 1) }, "ranges \(model.readyRanges) around \(stopped)")
    }
}
