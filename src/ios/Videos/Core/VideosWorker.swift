import Foundation
import CryptoKit
import AVFoundation
import SenkoVideos

/// One serial owner per editor. Native IO and rendering never block the main actor.
actor VideosWorker {
    private var session: VideoSession?
    private var root: URL?
    static func directory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Videos", isDirectory: true) // l10n-ok: a folder name
           
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    /// A project folder being deleted: renamed out of the library first (not a UUID, so `list()` skips it and sweeps it).
    static let deletingPrefix = ".deleting-" // l10n-ok: a folder name
    func list() throws -> [VideoProject] {
        let folders = try FileManager.default.contentsOfDirectory(at: Self.directory(), includingPropertiesForKeys: [.contentModificationDateKey])
        // A delete the app did not finish (killed mid-removal): the folder was already out of the library (Android twin).
        for folder in folders where folder.lastPathComponent.hasPrefix(Self.deletingPrefix) { try? FileManager.default.removeItem(at: folder) }
        return folders.compactMap { root in
            guard let id = UUID(uuidString: root.lastPathComponent),
                  let attributes = try? root.appendingPathComponent("project.fcproj").resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = attributes.fileSize, size <= 16 << 20,
                  let bytes = try? Data(contentsOf: root.appendingPathComponent("project.fcproj")),
                  let value = try? JSONDecoder().decode(VideoJSON.self, from: bytes) else { return nil }
            let sequence = value["project"]["items"][String(value["view"]["active_sequence"].int)]["kind"]["Sequence"] // l10n-ok: an engine key
            let clips = (sequence["video_tracks"].array + sequence["audio_tracks"].array).flatMap { $0["items"].array }
            let duration = clips.map { ($0["start"].double + $0["duration"].double) / 254_016_000_000 }.max() ?? 0
            let version = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            return VideoProject(id: id, title: value["project"]["name"].text, modified: attributes.contentModificationDate ?? .distantPast, root: root, duration: max(0, duration), thumbnail: root.appendingPathComponent("thumbnail-\(version).png"))
        }.sorted { $0.modified > $1.modified }
    }
    /// The open project's id: its folder's name (`VideoProject.id`); nil with none open.
    func openProjectID() -> UUID? { root.flatMap { UUID(uuidString: $0.lastPathComponent) } }
    func open(_ project: VideoProject) throws -> VideoJSON {
        try close(); session = try VideoSession(root: project.root); root = project.root
        return try inspect()
    }
    /// Removes a project's folder with its imported media. Never the one this worker has open.
    func delete(_ project: VideoProject) throws {
        guard root?.standardizedFileURL != project.root.standardizedFileURL,
              project.root.deletingLastPathComponent().standardizedFileURL == (try Self.directory()).standardizedFileURL
        else { throw VideoSession.Failure(message: AppLocalized("Close this project before deleting it.")) }
        try FileManager.default.removeItem(at: project.root)
    }
    /// Deletes the open project with its media: the folder moves out of the library first (when that fails the project
    /// stays open), then the session is released without saving and the moved folder is removed.
    func deleteOpen() throws {
        guard let root, root.deletingLastPathComponent().standardizedFileURL == (try Self.directory()).standardizedFileURL
        else { throw VideoSession.Failure(message: AppLocalized("Open a video project first.")) }
        // Not a UUID name: `list()` never shows it, even if the removal below is interrupted.
        let trash = root.deletingLastPathComponent().appendingPathComponent(Self.deletingPrefix + UUID().uuidString)
        try FileManager.default.moveItem(at: root, to: trash)
        session = nil; self.root = nil
        try? FileManager.default.removeItem(at: trash)
        // Releasing the engine may flush state to the old path: nothing of the project stays behind.
        if FileManager.default.fileExists(atPath: root.path) { try? FileManager.default.removeItem(at: root) }
    }
    /// Host op `rename` (an undoable edit): the inspected project after the rename. The same name changes nothing and
    /// keeps the revision (`output.unchanged`).
    func rename(_ name: String) throws -> VideoJSON { try host(["op": .string("rename"), "name": .string(name)]) }
    func create(name: String, preset: String, fps: Int64) throws -> VideoJSON {
        try close()
        let root = try Self.directory().appendingPathComponent(UUID().uuidString)
        let params = VideoJSON.object(["name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalized("Untitled Video") : name), "preset": .string(preset), "fps": .integer(fps), "video": .integer(3), "audio": .integer(3)])
        do { session = try VideoSession(root: root, create: params.data()); self.root = root; return try inspect() }
        catch { try? FileManager.default.removeItem(at: root); throw error }
    }
    private func current() throws -> VideoSession {
        guard let session else { throw VideoSession.Failure(message: AppLocalized("Open a video project first.")) }; return session
    }
    func inspect() throws -> VideoJSON { try JSONDecoder().decode(VideoJSON.self, from: current().call(3).bytes) }
    func commands() throws -> [VideoCommand] { try JSONDecoder().decode([VideoCommand].self, from: current().call(4).bytes) }
    /// `expected`: checked against that revision instead of the last one seen (Ask Senko's guarded Undo).
    func execute(_ id: String, _ params: [String: VideoJSON], expected: UInt64? = nil) throws -> VideoJSON {
        try JSONDecoder().decode(VideoJSON.self, from: current().call(5, VideoJSON.object(["id": .string(id), "params": .object(params)]).data(), expected: expected).bytes)
    }
    /// A PNG still at `frame`; `size` caps its long edge (the engine's default and maximum is 640).
    func preview(frame: Int64, gpu: Bool = false, size: Int? = nil) throws -> Data {
        var params: [String: VideoJSON] = ["frame": .integer(frame), "gpu": .bool(gpu)]
        if let size { params["size"] = .integer(Int64(size)) }
        #if DEBUG
        if Self.recordsPreviews { previewLog.append((frame, size)); if previewLog.count > 256 { previewLog.removeFirst(previewLog.count - 256) } }
        #endif
        return try current().call(6, VideoJSON.object(params).data()).bytes
    }
    #if DEBUG
    /// Test hook: the last 256 stills requested, in order; recorded only under XCTest.
    private(set) var previewLog: [(frame: Int64, size: Int?)] = []
    private static let recordsPreviews = NSClassFromString("XCTestCase") != nil // l10n-ok: a class name
    /// Test hook: SV_PLAY calls made so far (nothing may auto-play after open or import).
    private(set) var playCalls = 0
    #endif
    /// SV_PLAY: starts the session's streaming player at `frame` (its earlier player stops). The
    /// reply's size bounds every frame `sv_play_video` copies.
    func play(frame: Int64, maxEdge: Int, gpu: Bool) throws -> VideoJSON {
        #if DEBUG
        playCalls += 1
        #endif
        return try JSONDecoder().decode(VideoJSON.self, from: current().call(21, VideoJSON.object(["frame": .integer(frame), "maxEdge": .integer(Int64(maxEdge)), "gpu": .bool(gpu)]).data()).bytes)
    }
    func nativeExport(transfer: VideoTransfer, gpu: Bool, hdr: Bool = false) async throws -> URL {
        let info = try host(["op": .string("renderInfo")])
        // The run's media (decoded stills, whole audio files) goes when it ends, however it ends.
        defer { _ = try? host(["op": .string("renderEnd")]) }
        let file = URL(fileURLWithPath: info["path"].text)
        let scale = 1.0
        let width = max(2, Int(Double(info["width"].int) * scale)), height = max(2, Int(Double(info["height"].int) * scale))
        let frames = info["frames"].int, rateNum = info["rateNum"].int, rateDen = max(1, info["rateDen"].int), rate = Int32(info["sampleRate"].int)
        guard frames > 0 else { throw VideoSession.Failure(message: AppLocalized("The sequence is empty. Add a clip before exporting.")) }
        guard rateNum > 0, rateNum <= Int32.max, width % 2 == 0, height % 2 == 0, (!hdr || info["hdr"].flag) else { throw VideoSession.Failure(message: AppLocalized("The native codec cannot encode these sequence settings.")) }
        let encoder: VideoNativeEncoder
        do { encoder = try VideoNativeEncoder(url: file, width: width, height: height, sampleRate: rate, hdr: hdr) }
        catch { try? FileManager.default.removeItem(at: file); throw error }
        do {
            // Audio is written exactly up to the picture's end, with no tail. It is kept up with
            // each frame, and goes further ahead whenever the writer holds the video input back
            // for it (AVAssetWriter interleaves its inputs).
            let audioTotal = Int64((Double(frames) * Double(rateDen) / Double(rateNum) * Double(rate)).rounded())
            var audioStart: Int64 = 0
            // A block the audio input turned down (no longer ready), appended on the next try.
            var pending: Data?
            /// Appends the next audio block; true when it did. Without `wait` it never waits for
            /// the audio input (it runs inside the encoder's wait for video).
            func feedAudio(wait: Bool) throws -> Bool {
                guard audioStart < audioTotal else { encoder.finishAudio(); return false }
                let count = min(4096, audioTotal - audioStart)
                let audio = try pending ?? current().call(19, VideoJSON.object(["expected": info["revision"], "start": .integer(audioStart), "frames": .integer(count)]).data()).bytes
                guard try encoder.appendAudio(audio, start: audioStart, frames: Int(count), transfer: transfer, wait: wait) else { pending = audio; return false }
                pending = nil; audioStart += count
                return true
            }
            for frame in 0..<frames {
                try transfer.check()
                let picture = try current().call(18, VideoJSON.object(["frame": .integer(frame), "scale": .number(scale), "gpu": .bool(gpu), "hdr": .bool(hdr), "expected": info["revision"]]).data()).bytes
                try encoder.appendVideo(picture, time: CMTime(value: frame * rateDen, timescale: Int32(rateNum)), transfer: transfer, feedAudio: { try feedAudio(wait: false) })
                let audioEnd = min(audioTotal, Int64((Double(frame + 1) * Double(rateDen) / Double(rateNum) * Double(rate)).rounded()))
                while audioStart < audioEnd && encoder.wantsAudio, try feedAudio(wait: false) {}
                _ = sv_transfer_update(transfer.token, UInt64(frame + 1), UInt64(frames))
            }
            encoder.finishVideo()
            while try feedAudio(wait: true) {}
            try transfer.check(); try await encoder.finish(); return file
        } catch { encoder.cancel(); try? FileManager.default.removeItem(at: file); throw error }
    }
    func importMedia(_ source: URL, transfer: VideoTransfer, relink: Int64? = nil, force: Bool = false, interchange: Bool = false) throws -> VideoJSON {
        guard let root else { throw VideoSession.Failure(message: AppLocalized("Open a project first.")) }
        let scoped = source.startAccessingSecurityScopedResource(); defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var original = source.lastPathComponent.replacingOccurrences(of: "\\", with: "_")
        while original.utf8.count > 120 { original.removeFirst() }
        let name = UUID().uuidString + "__" + original
        let destination = root.appendingPathComponent("assets").appendingPathComponent(name)
        try transfer.copy(source, to: destination)
        do {
            try transfer.check()
            let input: VideoJSON = relink.map { .object(["op": .string("relink"), "item": .integer($0), "name": .string(name), "force": .bool(force)]) } ?? (interchange ? .object(["op": .string("interchangeImport"), "name": .string(name)]) : .object(["name": .string(name)]))
            let result = try JSONDecoder().decode(VideoJSON.self, from: current().call(relink == nil && !interchange ? 7 : 17, input.data()).bytes)
            return result
        } catch { try? FileManager.default.removeItem(at: destination); throw error }
    }
    func importProject(_ source: URL, transfer: VideoTransfer) throws -> VideoJSON {
        guard session == nil else { throw VideoSession.Failure(message: AppLocalized("Return to Projects before importing another project.")) }
        let scoped = source.startAccessingSecurityScopedResource(); defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let folder = try Self.directory().appendingPathComponent(UUID().uuidString)
        do {
            let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0 && size <= 2 << 30 else { throw VideoSession.Failure(message: AppLocalized("Choose a Senko project bundle smaller than 2 GiB.")) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try transfer.copy(source, to: folder.appendingPathComponent("incoming.zip"))
            try transfer.check()
            session = try VideoSession(root: folder, bundle: true, transfer: transfer.token); root = folder
            return try inspect()
        } catch { try? session?.close(); session = nil; root = nil; try? FileManager.default.removeItem(at: folder); throw error }
    }
    func package(transfer: VideoTransfer) throws -> URL {
        guard let root else { throw VideoSession.Failure(message: AppLocalized("Open a project first.")) }
        let reply = try JSONDecoder().decode(VideoJSON.self, from: current().call(14, VideoJSON.object(["transfer": .integer(Int64(transfer.token))]).data()).bytes)
        return root.appendingPathComponent("exports").appendingPathComponent(reply["file"].text)
    }
    func export(format: String, gpu: Bool = false) throws -> URL {
        guard let root else { throw VideoSession.Failure(message: AppLocalized("Open a project first.")) }
        let options = VideoJSON.object(["format": .string(format), "audio": .bool(true), "scale": .number(1), "burnCaptions": .bool(true), "gpu": .bool(gpu)])
        let reply = try JSONDecoder().decode(VideoJSON.self, from: current().call(8, options.data()).bytes)
        return root.appendingPathComponent("exports").appendingPathComponent(reply["file"].text)
    }
    func jobs() throws -> VideoJSON { try JSONDecoder().decode(VideoJSON.self, from: current().call(9).bytes) }
    /// Host op `params["op"]` (action 17). `expected`: checked against that revision instead of the last one seen, so a
    /// step Ask Senko computed from an older read is refused stale ("This project changed…") even after another read.
    func host(_ params: [String: VideoJSON], expected: UInt64? = nil) throws -> VideoJSON {
        try JSONDecoder().decode(VideoJSON.self, from: current().call(17, VideoJSON.object(params).data(), expected: expected).bytes)
    }
    // Ask Senko (action 17; plan 2026-10-21 V5 Task 1): one all-or-nothing batch, and the History mark that folds a whole
    // request into one "Senko Edit" step.
    /// One `batch` of `steps` as one History step named `label` (none when only editor state moved); the snapshot, with
    /// `output.changed`. A failure leaves the project as it was: `Command index:N (id) failed: …`.
    func batch(_ steps: [VideoCommandStep], label: String = VideosAsk.editLabel, selection: [Int64]? = nil, expected: UInt64? = nil) throws -> VideoJSON {
        try host(VideosAsk.batch(steps, label: label, selection: selection), expected: expected)
    }
    /// Ask Senko's `inspect` read (`VideosAsk.inspect`) on the project as it is now.
    func askInspect(_ params: [String: VideoJSON]) throws -> VideoJSON {
        let latest = try inspect()
        return try host(params, expected: UInt64(clamping: latest["revision"].int))
    }
    /// Remembers the project and History's length (`{"marked":true}`); no revision.
    func historyMark(expected: UInt64? = nil) throws { _ = try host(["op": .string("historyMark")], expected: expected) }
    /// Folds every step since the mark into one `label` step: the snapshot with `squashed: true`, or
    /// `{"squashed":false,"revision"}` when nothing was pushed. Throws when the mark was lost (History unchanged).
    func historySquash(label: String = VideosAsk.editLabel, expected: UInt64? = nil) throws -> VideoJSON {
        try host(["op": .string("historySquash"), "label": .string(label)], expected: expected)
    }
    /// Drops the mark; runs at any revision and never fails.
    func historyUnmark() { _ = try? host(["op": .string("historyUnmark")]) }
    #if DEBUG
    /// Tests only (`historyLimitTest`): History's step limit lowered to `limit` (1–50) and trimmed to it now.
    func historyLimitTest(_ limit: Int) throws { _ = try host(["op": .string("historyLimitTest"), "limit": .integer(Int64(limit))]) }
    #endif
    func cameraPreview(angle: Int64, frame: Int64) throws -> Data { try current().call(20, VideoJSON.object(["angle": .integer(angle), "frame": .integer(frame)]).data()).bytes }
    func speechFile(item: VideoJSON, start: Int64, frames: Int64, expected: VideoJSON, transfer: VideoTransfer) throws -> URL {
        guard let root, frames > 0, frames <= 16000 * 30 else { throw VideoSession.Failure(message: AppLocalized("Choose an audio section up to 30 seconds.")) }
        let destination = root.appendingPathComponent("exports").appendingPathComponent("speech-\(UUID().uuidString).wav")
        let count = UInt32(frames * 2)
        var header = Data()
        func text(_ value: String) { header.append(contentsOf: value.utf8) }
        func word<T: FixedWidthInteger>(_ value: T) { var little = value.littleEndian; withUnsafeBytes(of: &little) { header.append(contentsOf: $0) } }
        text("RIFF"); word(count + 36); text("WAVEfmt "); word(UInt32(16)); word(UInt16(1)); word(UInt16(1)); word(UInt32(16000)); word(UInt32(32000)); word(UInt16(2)); word(UInt16(16)); text("data"); word(count) // l10n-ok: a WAV chunk id
        FileManager.default.createFile(atPath: destination.path, contents: header)
        do {
            let output = try FileHandle(forWritingTo: destination); defer { try? output.close() }
            try output.seekToEnd()
            var offset: Int64 = 0
            while offset < frames {
                try transfer.check()
                let count = min(4096, frames - offset)
                let block = try current().call(19, VideoJSON.object(["item": item, "expected": expected, "start": .integer(start + offset), "frames": .integer(count)]).data()).bytes
                guard block.count == 8 + Int(count) * 2 else { throw VideoSession.Failure(message: AppLocalized("The audio decoder returned an incomplete block.")) }
                try output.write(contentsOf: block.dropFirst(8)); offset += count
            }
            try output.synchronize(); return destination
        } catch { try? FileManager.default.removeItem(at: destination); throw error }
    }
    func cancel() throws { _ = try current().call(12) }
    #if DEBUG
    /// UI-test seam (`-videosUITestFixture YES`): a fresh 1280x720 at 24 fps project with a 6 s
    /// color matte under a 2 s title, replacing the previous fixture.
    func createFixture() throws -> VideoJSON {
        try close()
        let name = "Transport fixture" // l10n-ok: a DEBUG test fixture
        // Also the fixtures a rename test left behind ("Transport fixture 2").
        for project in try list() where project.title.hasPrefix(name) { try? FileManager.default.removeItem(at: project.root) }
        let root = try Self.directory().appendingPathComponent(UUID().uuidString)
        session = try VideoSession(root: root, create: VideoJSON.object(["name": .string(name), "width": .integer(1280), "height": .integer(720), "fps": .integer(24), "video": .integer(2), "audio": .integer(1)]).data())
        self.root = root
        let matte = try execute("file.newColorMatte", ["color": .string("#c03020"), "seconds": .integer(6)])["output"]["item"]
        _ = try execute("timeline.place", ["item": matte, "track": .string("V1"), "audio": .bool(false)])
        _ = try execute("playhead.set", ["frame": .integer(0)])
        _ = try execute("graphics.newText", ["text": .string("Senko"), // l10n-ok: the fixture's title
                          "size": .integer(72), "seconds": .integer(2), "position": .array([.integer(640), .integer(360)])])
        _ = try execute("playhead.set", ["frame": .integer(12)])
        return try inspect()
    }
    #endif
    func close() throws {
        if let session, let root { Self.writeThumbnail(session, root: root) }
        try session?.close(); session = nil; root = nil
    }
    /// The library's picture of the project at its playhead, named after the saved version; earlier ones go.
    private static func writeThumbnail(_ session: VideoSession, root: URL) {
        if let latest = try? JSONDecoder().decode(VideoJSON.self, from: session.call(3).bytes) {
            let rate = latest["sequence"]["settings"]["frame_rate"]
            let ticks = 254_016_000_000 * max(1, rate["den"].int) / max(1, rate["num"].int)
            let frame = max(0, min(latest["sequence"]["playhead"].int / max(1, ticks), latest["sequence"]["durationFrames"].int - 1))
            if let image = try? session.call(6, VideoJSON.object(["frame": .integer(frame), "size": .integer(160)]).data()).bytes {
                try? image.write(to: root.appendingPathComponent("thumbnail-\(latest["version"].text).png"), options: .atomic)
                for url in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where url.lastPathComponent.hasPrefix("thumbnail-") && url.lastPathComponent != "thumbnail-\(latest["version"].text).png" { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    // MARK: Copy

    /// What a copy takes of a project's folder: its file and its media (not the files made for the share sheet).
    private static func contents(of root: URL) -> [URL] {
        ["project.fcproj", "assets"].map { root.appendingPathComponent($0) } // l10n-ok: the project's own file names
    }
    /// The project's size on disk with its media, in bytes.
    static func size(of root: URL) -> Int64 {
        let files = contents(of: root).flatMap { url in
            (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? [url]
        }
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    /// Saves the open project and puts a copy of it, media included, in the library as `name`; the open project as saved.
    /// The library sees only a whole copy: it is made in a temporary folder and moved in, so a failure (a save that failed,
    /// no room) leaves nothing behind. `available`: the volume's free bytes (tests give theirs).
    func duplicateOpen(name: String, available: Int64? = nil) throws -> VideoJSON {
        guard let root else { throw VideoSession.Failure(message: AppLocalized("Open a video project first.")) }
        let saved = try JSONDecoder().decode(VideoJSON.self, from: current().call(13).bytes)
        let files = FileManager.default
        let noRoom = VideoSession.Failure(message: AppLocalized("This device is out of space or refused the write. Nothing was kept."))
        let free = available ?? (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil }
        if let free, free < Self.size(of: root) { throw noRoom }
        let temporary = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: root, create: true)
        defer { try? files.removeItem(at: temporary) }
        do {
            for item in Self.contents(of: root) { try files.copyItem(at: item, to: temporary.appendingPathComponent(item.lastPathComponent)) }
        } catch CocoaError.fileWriteOutOfSpace { throw noRoom }
        let copy = try VideoSession(root: temporary)
        _ = try copy.call(17, VideoJSON.object(["op": .string("rename"), "name": .string(name)]).data())
        Self.writeThumbnail(copy, root: temporary)
        try copy.close()
        try files.moveItem(at: temporary, to: Self.directory().appendingPathComponent(UUID().uuidString))
        return saved
    }
}
