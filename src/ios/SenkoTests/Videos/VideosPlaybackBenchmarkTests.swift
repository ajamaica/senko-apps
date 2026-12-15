import AVFoundation
import Darwin
import QuartzCore
import SwiftUI
import SenkoVideos
import XCTest
@testable import Senko

/// The V1 playback gate: a light project starts playing within 1 s of Play. The project is a
/// 1920x1080 30 fps sequence of three 4 s H.264 1080p30 clips (made here with VideoNativeEncoder: a
/// moving gradient and a 440 Hz tone), a title over clip 2 and 1 s cross dissolves between the
/// clips. The test plays it through VideosModel from frame 0 and prints one line:
///
///     VIDEOS_BENCH ttf_ms=… fps=… stalls=… max_edge=… renderer=gpu|cpu hw_frames=… load=…
///
/// ttf_ms is Play → `.playing`; fps is the frames the monitor received over the next 3 s; stalls
/// counts Playing → Stalled in that window; load is the host's 1-minute load average (the simulator
/// shares the host kernel). A VIDEOS_BENCH_DETAIL line breaks the start up for diagnosis.
///
/// `testFilmstripsOnScreenStartWithinOneSecond` runs the same project with the timeline on screen in a window, waits for
/// the three clips' filmstrips to fill, then plays: it checks that filmstrip reads stay out of the way of playback (no
/// reads while preparing or playing). Its lines carry `filmstrips=<tiles>`.
///
/// `testPlayRightAfterOpenWithFilmstripsUnread` puts the timeline on screen and presses Play as soon as the first tile read
/// is sent, with the clips' filmstrips still unread: tile reads share the engine's worker with Play, so this is the start
/// they could hold up most. It checks the 600 ms gate, no stalls, and that no tile read is sent after Play. Its lines
/// carry `unread=<clips without tiles at Play> queued=<tile reads waiting at Play>`.
///
/// A perf gate, not a CI test: it runs only with SENKO_VIDEOS_BENCH=1
/// (`TEST_RUNNER_SENKO_VIDEOS_BENCH=1 xcodebuild test …`). Android twin:
/// src/android/app/src/androidTest/java/com/usesenko/app/videos/VideosPlaybackBenchmarkTest.kt.
@MainActor
final class VideosPlaybackBenchmarkTests: XCTestCase {
    private static let width = 1920, height = 1080, fps = 30, clipSeconds = 4, sampleRate = 48_000
    private static let clipFrames = clipSeconds * fps

    func testLightProjectStartsWithinOneSecond() async throws {
        try await benchmark(filmstrips: false)
    }

    func testFilmstripsOnScreenStartWithinOneSecond() async throws {
        try await benchmark(filmstrips: true)
    }

    func testPlayRightAfterOpenWithFilmstripsUnread() async throws {
        try await benchmark(filmstrips: true, immediately: true)
    }

    /// `filmstrips`: the timeline is on screen (a window over the app) and its three clips' filmstrips have filled before
    /// Play. `immediately`: Play is pressed as soon as the first tile read is sent instead, the strips unread.
    private func benchmark(filmstrips: Bool, immediately: Bool = false) async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SENKO_VIDEOS_BENCH"] == "1", "Set SENKO_VIDEOS_BENCH=1 to run the playback benchmark.")
        let clips = try await Self.clips()
        let project = try Self.project(clips: clips)
        defer { try? FileManager.default.removeItem(at: project.root) }
        let model = VideosModel()
        var closed = false
        defer {
            // An early failure must not leave the model playing or the project open.
            if !closed {
                model.pausePlayback()
                model.close()
            }
        }
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(60) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        XCTAssertEqual(model.snapshot["sequence"]["durationFrames"].int, Int64(3 * Self.clipFrames))
        // Asked before the timeline shows: the worker call would otherwise wait behind tile reads.
        let renderer = model.useGPU ? "gpu" : "cpu"
        let hwBefore = try await model.worker.host(["op": .string("gpu")])["hw"]
        var host: UIWindow?
        defer { host?.isHidden = true }
        var tiles = 0, unread = 0, queuedAtPlay = 0
        if filmstrips {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
            let shown = UIWindow(windowScene: scene)
            shown.rootViewController = UIHostingController(rootView: VideoTimeline(model: model, scrollsTracks: true).padding(.horizontal, 8))
            shown.makeKeyAndVisible()
            host = shown
            let ids = model.snapshot["sequence"]["video"].array[0]["items"].array.map { $0["clip"].int }
            XCTAssertEqual(ids.count, 3)
            func filled() -> Int { ids.map { model.filmstrips.last(clip: $0).reduce(0) { $0 + $1.images.count } }.reduce(0, +) }
            if immediately {
                // No waiting for the strips: Play right behind the first tile read.
                let reading = await VideoPlaybackFixture.wait(10) { model.filmstrips.fetches > 0 }
                XCTAssertTrue(reading, "no filmstrip read started")
                unread = ids.filter { model.filmstrips.last(clip: $0).isEmpty }.count
                queuedAtPlay = model.filmstrips.queued
                XCTAssertGreaterThanOrEqual(unread, 2, "several clips' strips unread at Play")
            }
            let ready = immediately ? true : await VideoPlaybackFixture.wait(30) { ids.allSatisfy { !model.filmstrips.last(clip: $0).isEmpty } }
            XCTAssertTrue(ready, "the three clips' filmstrips did not fill")
            // Let the last batches land and the view settle.
            if !immediately { try await Task.sleep(for: .milliseconds(500)) }
            tiles = filled()
        }
        // Frames cached by an earlier player in this process would make the start look faster. (Right after open it also
        // drops the strips' decoded tiles: they are read again after the run.)
        if !immediately { sv_play_clear_cache() }
        let load = Self.hostLoad()

        let fetchesBefore = model.filmstrips.fetches
        let began = CACurrentMediaTime()
        model.togglePlay()
        var firstFrame: Double?, clockStart: Double?, playing: Double?
        let startClock = model.playback.clockFrame
        while playing == nil {
            let now = CACurrentMediaTime()
            if firstFrame == nil, model.playback.frameImage != nil { firstFrame = now }
            if clockStart == nil, model.playback.clockFrame > startClock { clockStart = now }
            if model.playback.phase == .playing { playing = now; break }
            if case .failed(let message) = model.playback.phase { return XCTFail("playback failed: \(message)") }
            if now - began > 20 { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        guard let playing else { return XCTFail("not playing 20 s after Play: \(model.playback.phase)") }
        let ttf = (playing - began) * 1000

        // The next 3 s: every new frame the monitor gets, and every stall.
        var frames = 0, stalls = 0
        var last = model.playback.frameImage, wasStalled = false
        let window = CACurrentMediaTime()
        let clockAtStart = model.playback.clockFrame
        // Diagnosis: how often the audible clock moves (the host copies at most one frame per move).
        var clockSteps = 0, maxStep: Int64 = 0, lastClock = clockAtStart
        while CACurrentMediaTime() - window < 3 {
            let now = CACurrentMediaTime()
            let image = model.playback.frameImage
            if let image, image !== last { frames += 1; last = image }
            if firstFrame == nil, image != nil { firstFrame = now }
            if clockStart == nil, model.playback.clockFrame > startClock { clockStart = now }
            let stalled: Bool
            if case .stalled = model.playback.phase { stalled = true } else { stalled = false }
            if stalled && !wasStalled { stalls += 1 }
            let clock = model.playback.clockFrame
            if clock != lastClock { clockSteps += 1; maxStep = max(maxStep, clock - lastClock); lastClock = clock }
            wasStalled = stalled
            if !model.playback.isActive { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        let elapsed = CACurrentMediaTime() - window
        let delivered = Double(frames) / elapsed
        let clockFps = Double(model.playback.clockFrame - clockAtStart) / elapsed
        let maxEdge = model.playback.maxEdge, renderRate = model.playback.renderRate, timerClock = model.playback.timerClock
        // Filmstrip reads started while preparing or playing (the gate allows none).
        let readsWhilePlaying = model.filmstrips.fetches - fetchesBefore
        model.pausePlayback()
        _ = await VideoPlaybackFixture.wait(10) { !model.busy }
        let hwAfter = try await model.worker.host(["op": .string("gpu")])["hw"]
        // Pictures from the hardware decoder; platform decoders running in software are counted apart.
        let hwFrames = hwAfter["frames"].int - hwBefore["frames"].int
        let platformSoftwareFrames = hwAfter["softwareFrames"].int - hwBefore["softwareFrames"].int

        // Start-up breakdown on the same (now warm) sources, straight through the C ABI with an empty
        // frame cache: the SV_PLAY call, the engine reaching Playing (1 s ready ahead) and the first
        // rendered frame, without the host's audio start or display link.
        sv_play_clear_cache()
        let sessionBegan = CACurrentMediaTime()
        _ = await VideoAudioSession.shared.activate()
        let sessionMs = (CACurrentMediaTime() - sessionBegan) * 1000
        VideoAudioSession.shared.deactivate()
        let callBegan = CACurrentMediaTime()
        let reply = try await model.worker.play(frame: 0, maxEdge: VideoPlayback.previewEdge, gpu: model.useGPU)
        let callMs = (CACurrentMediaTime() - callBegan) * 1000
        let player = UInt64(bitPattern: reply["player"].int)
        var status = SvPlayStatus()
        var firstRender: Double?, engineReady: Double?, engineRate: Float = 0
        while CACurrentMediaTime() - callBegan < 20 {
            guard sv_play_status(player, &status) == 0 else { break }
            if firstRender == nil, status.render_rate > 0 { firstRender = (CACurrentMediaTime() - callBegan) * 1000 }
            if status.state == 1 { engineReady = (CACurrentMediaTime() - callBegan) * 1000; engineRate = status.render_rate; break }
            if status.state > 2 { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        await Task.detached { sv_play_stop(player) }.value

        let strips = (filmstrips ? " filmstrips=\(tiles) filmstrip_reads_playing=\(readsWhilePlaying)" : "")
            + (immediately ? " unread=\(unread) queued=\(queuedAtPlay)" : "")
        let line = "VIDEOS_BENCH ttf_ms=\(Int(ttf.rounded())) fps=\(Self.format(delivered)) stalls=\(stalls) max_edge=\(maxEdge) renderer=\(renderer) hw_frames=\(hwFrames) load=\(Self.format(load))\(strips)"
        let detail = "VIDEOS_BENCH_DETAIL platform=ios platform_sw_frames=\(platformSoftwareFrames) first_frame_ms=\(Self.ms(firstFrame, since: began)) clock_start_ms=\(Self.ms(clockStart, since: began)) clock_fps=\(Self.format(clockFps)) clock_steps_hz=\(Self.format(Double(clockSteps) / elapsed)) max_clock_step=\(maxStep) render_rate=\(Self.format(Double(renderRate))) clock=\(timerClock ? "timer" : "audio") audio_session_ms=\(Int(sessionMs.rounded())) play_call_ms=\(Int(callMs.rounded())) engine_first_render_ms=\(firstRender.map { String(Int($0.rounded())) } ?? "-") engine_playing_ms=\(engineReady.map { String(Int($0.rounded())) } ?? "-") engine_render_rate=\(Self.format(Double(engineRate))) hw_before=\(try Self.json(hwBefore)) hw_after=\(try Self.json(hwAfter))"
        print(line)
        print(detail)
        XCTContext.runActivity(named: line) { activity in activity.add(XCTAttachment(string: line + "\n" + detail)) }

        model.close(); closed = true
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
        XCTAssertLessThanOrEqual(ttf, immediately ? 600 : 1000, line)
        XCTAssertEqual(stalls, 0, line)
        XCTAssertGreaterThanOrEqual(delivered, 24, line)
        if filmstrips { XCTAssertEqual(readsWhilePlaying, 0, line) }
    }

    // MARK: - The project

    /// 1920x1080 at 30 fps: the clips back to back on V1 (their tone on A1), a title over clip 2 and
    /// 1 s cross dissolves at both cuts. The playhead is at frame 0.
    private static func project(clips: [URL]) throws -> VideoProject {
        let id = UUID()
        let root = try VideosWorker.directory().appendingPathComponent(id.uuidString)
        let session = try VideoSession(root: root, create: VideoJSON.object(["name": .string("Playback benchmark"), "width": .integer(Int64(width)), "height": .integer(Int64(height)), "fps": .integer(Int64(fps)), "video": .integer(2), "audio": .integer(1)]).data())
        func call(_ action: UInt32, _ input: VideoJSON) throws -> VideoJSON {
            try JSONDecoder().decode(VideoJSON.self, from: session.call(action, input.data()).bytes)
        }
        func inspect() throws -> VideoJSON { try JSONDecoder().decode(VideoJSON.self, from: session.call(3).bytes) }
        func edit(_ command: String, _ params: [String: VideoJSON]) throws -> VideoJSON {
            try call(5, .object(["id": .string(command), "params": .object(params)]))
        }
        for (index, clip) in clips.enumerated() {
            let name = "bench-\(index + 1).mp4"
            try FileManager.default.copyItem(at: clip, to: root.appendingPathComponent("assets/\(name)"))
            let item = try call(7, .object(["name": .string(name)]))["output"]["items"].array[0]
            _ = try edit("timeline.place", ["item": item, "track": .string("V1"), "frame": .integer(Int64(index * clipFrames)), "duration": .integer(Int64(clipSeconds) * 254_016_000_000)])
        }
        let placed = try inspect()["sequence"]["video"].array[0]["items"].array
        XCTAssertEqual(placed.count, 3)
        for clip in placed.dropFirst() {
            _ = try edit("sequence.applyVideoTransition", ["clip": clip["clip"], "edge": .string("in"), "effect": .string("cross_dissolve"), "frames": .integer(Int64(fps))])
        }
        _ = try edit("playhead.set", ["frame": .integer(Int64(clipFrames))])
        _ = try edit("graphics.newText", ["text": .string("Senko"), "size": .integer(96), "seconds": .integer(Int64(clipSeconds)), "position": .array([.integer(Int64(width / 2)), .integer(Int64(height / 2))])])
        _ = try edit("playhead.set", ["frame": .integer(0)])
        let transitions = try inspect()["sequence"]["video"].array[0]["transitions"].array
        XCTAssertEqual(transitions.count, 2, "two cross dissolves")
        try session.close()
        return VideoProject(id: id, title: "Playback benchmark", modified: Date(), root: root, duration: Double(3 * clipSeconds), thumbnail: root.appendingPathComponent("thumbnail.png"))
    }

    /// The three clips, encoded once per simulator and kept in Caches (they only depend on this file;
    /// bump the folder name when the clips change).
    private static func clips() async throws -> [URL] {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("videos-bench-v3")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        for index in 0..<3 {
            let url = folder.appendingPathComponent("clip-\(index + 1).mp4")
            if !FileManager.default.fileExists(atPath: url.path) {
                // Encoded under another name and moved once complete, so a failed run leaves nothing.
                let partial = folder.appendingPathComponent("partial-\(index + 1).mp4")
                try? FileManager.default.removeItem(at: partial)
                let began = CACurrentMediaTime()
                try await encodeClip(to: partial, hue: index)
                try FileManager.default.moveItem(at: partial, to: url)
                print("VideosPlaybackBenchmark: encoded \(url.lastPathComponent) in \(format(CACurrentMediaTime() - began)) s")
            }
            urls.append(url)
        }
        return urls
    }

    /// clipSeconds of H.264 1080p30 through the app's platform encoder: a gradient that moves right
    /// 8 px per frame (a different tint per clip) and a 440 Hz tone as long as the picture.
    private static func encodeClip(to url: URL, hue: Int) async throws {
        let encoder = try VideoNativeEncoder(url: url, width: width, height: height, sampleRate: Int32(sampleRate))
        let transfer = try VideoTransfer()
        var picture = Data(count: 8 + width * height * 4)
        let samplesPerFrame = sampleRate / fps
        var audio = Data(count: 8 + samplesPerFrame * 4)
        var audioFrames = 0
        // AVAssetWriter interleaves its inputs and holds the video input back until the audio
        // covers a window past the picture: the tone is fed whenever the video waits for it.
        let audioTotal = clipFrames
        func appendAudio(through end: Int) throws {
            while audioFrames < min(end, audioTotal) {
                let start = audioFrames * samplesPerFrame
                audio.withUnsafeMutableBytes { raw in
                    let samples = (raw.baseAddress! + 8).assumingMemoryBound(to: Int16.self)
                    for i in 0..<samplesPerFrame {
                        let value = Int16(sin(Double(start + i) * 2 * .pi * 440 / Double(sampleRate)) * 8000).littleEndian
                        samples[2 * i] = value; samples[2 * i + 1] = value
                    }
                }
                try encoder.appendAudio(audio, start: Int64(start), frames: samplesPerFrame, transfer: transfer)
                audioFrames += 1
            }
        }
        func feedAudio() throws -> Bool {
            guard audioFrames < audioTotal else { encoder.finishAudio(); return false }
            try appendAudio(through: audioFrames + 1); return true
        }
        for frame in 0..<clipFrames {
            picture.withUnsafeMutableBytes { raw in
                let bytes = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
                let row = UnsafeMutablePointer<UInt8>.allocate(capacity: width * 4)
                defer { row.deallocate() }
                for y in 0..<height {
                    let green = UInt8(y * 255 / (height - 1))
                    for x in 0..<width {
                        row[x * 4] = UInt8(truncatingIfNeeded: x / 8 + frame * 8)
                        row[x * 4 + 1] = green
                        row[x * 4 + 2] = UInt8(truncatingIfNeeded: 60 + hue * 80 + x / 16)
                        row[x * 4 + 3] = 255
                    }
                    (bytes + 8 + y * width * 4).update(from: row, count: width * 4)
                }
            }
            do {
                try encoder.appendVideo(picture, time: CMTime(value: Int64(frame), timescale: Int32(fps)), transfer: transfer, feedAudio: feedAudio)
                while audioFrames < frame + 1 && encoder.wantsAudio { _ = try feedAudio() }
            } catch { encoder.cancel(); throw VideoSession.Failure(message: "frame \(frame): \(error)") }
        }
        encoder.finishVideo()
        while try feedAudio() {}
        try await encoder.finish()
    }

    // MARK: - Formatting

    /// The host's 1-minute load average (the simulator runs on the host kernel).
    private static func hostLoad() -> Double {
        var averages = [Double](repeating: 0, count: 3)
        return getloadavg(&averages, 3) > 0 ? averages[0] : -1
    }
    private static func format(_ value: Double) -> String { String(format: "%.1f", value) }
    private static func ms(_ time: Double?, since start: Double) -> String { time.map { String(Int((($0 - start) * 1000).rounded())) } ?? "-" }
    private static func json(_ value: VideoJSON) throws -> String { String(decoding: try value.data(), as: UTF8.self).replacingOccurrences(of: " ", with: "") }
}
