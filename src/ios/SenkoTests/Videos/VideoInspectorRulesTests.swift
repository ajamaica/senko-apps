import XCTest
@testable import Senko

/// The wide inspector's rules (Videos pro polish, task 5): a new
/// project opens on Media, the clip header's place line, and the Clip list's inline Volume and Speed.
@MainActor
final class VideoInspectorRulesTests: XCTestCase {
    typealias R = VideoInspectorRules
    /// 24 fps: one frame is 10 584 000 000 ticks.
    private let frame: Int64 = 10_584_000_000
    private var steps: [(id: String, params: [String: VideoJSON])] = []

    /// Add effect offers a clip the effects its track takes: sound effects for a sound clip, picture effects for a
    /// picture clip. The engine adds the other kind to nothing.
    func testAddEffectOffersTheClipsKind() {
        func effect(_ id: String, _ kind: String) -> VideoJSON { .object(["id": .string(id), "kind": .string(kind)]) }
        let effects = [effect("brightness", "Video"), effect("blur", "Video"), effect("reverb", "Audio"), effect("wipe", "VideoTransition")]
        let picture = VideoJSON.object(["clip": .integer(1)]), sound = VideoJSON.object(["clip": .integer(2)])
        let sequence = VideoJSON.object(["video": .array([.object(["items": .array([picture])])]), "audio": .array([.object(["items": .array([sound])])])])
        let allowed = ["brightness", "blur", "reverb"]
        func ids(_ clip: VideoJSON, _ allowed: [String] = allowed) -> [String] {
            VideosModel.addableEffects(effects, allowed: allowed, clip: clip, sequence: sequence).map { $0["id"].text }
        }
        XCTAssertEqual(ids(picture), ["brightness", "blur"])
        XCTAssertEqual(ids(sound), ["reverb"])
        XCTAssertEqual(ids(.null), allowed, "no clip: every allowed effect")
        XCTAssertEqual(ids(.object(["clip": .integer(9)])), allowed, "a clip on no track is not narrowed")
        XCTAssertEqual(ids(picture, []), ["brightness", "blur"], "no list of choices: every effect of the kind")
    }

    /// Ripple delete closes the gap on the tracks that held the clip: later clips there come earlier, with their linked
    /// partners; a title or music on another track stays.
    func testRippleDeleteClosesItsOwnTracks() {
        func clip(_ id: Int64, _ start: Int64, _ end: Int64, link: Int64? = nil) -> VideoJSON {
            .object(["clip": .integer(id), "start": .integer(start * frame), "end": .integer(end * frame), "link": link.map { .integer($0) } ?? .null])
        }
        func lane(_ id: Int64, _ items: [VideoJSON], locked: Bool = false) -> VideoJSON { .object(["id": .integer(id), "locked": .bool(locked), "items": .array(items)]) }
        func moves(_ steps: [(id: String, params: [String: VideoJSON])]?) -> [[Int64]] {
            (steps?.first { $0.id == "timeline.move" }?.params["moves"]?.array ?? []).map { [$0["clip"].int, $0["track"].int, $0["time"].int / frame] }
        }
        // V1: A (0–120), B (120–194); V2: a title across the cut; A1: their sound; A2: music under everything.
        let sequence = VideoJSON.object([
            "video": .array([lane(1, [clip(10, 0, 120, link: 1), clip(14, 120, 194, link: 2)]), lane(2, [clip(22, 19, 169)])]),
            "audio": .array([lane(4, [clip(11, 0, 120, link: 1), clip(15, 120, 194, link: 2)]), lane(5, [clip(26, 0, 194)])])
        ])
        let steps = VideosModel.rippleDeleteSteps(removing: [10, 11], sequence: sequence)
        XCTAssertEqual(steps?.map(\.id), ["edit.clear", "timeline.move"])
        XCTAssertEqual(steps?.first?.params["clips"], .array([.integer(10), .integer(11)]))
        XCTAssertEqual(moves(steps), [[14, 1, 0], [15, 4, 0]], "the title and the music stay")
        XCTAssertEqual(steps?.last?.params["linked"], .bool(false), "every clip that moves is listed")
        // Nothing after the clip: only the delete.
        XCTAssertEqual(VideosModel.rippleDeleteSteps(removing: [14, 15], sequence: sequence)?.map(\.id), ["edit.clear"])
        // The picture alone: its track closes, and B's sound follows B onto A's sound, which stays: not done this way.
        XCTAssertNil(VideosModel.rippleDeleteSteps(removing: [10], sequence: sequence))
        // A partner on a track that lost nothing follows its clip when the way is free.
        let apart = VideoJSON.object([
            "video": .array([lane(1, [clip(10, 0, 48), clip(14, 48, 96, link: 2), clip(16, 100, 120)])]),
            "audio": .array([lane(4, [clip(15, 48, 96, link: 2)])])
        ])
        XCTAssertEqual(moves(VideosModel.rippleDeleteSteps(removing: [10], sequence: apart)), [[14, 1, 0], [16, 1, 52], [15, 4, 0]])
        // A locked track that would have to move, or the clip's own track locked: not done this way.
        let locked = VideoJSON.object(["video": .array([lane(1, [clip(10, 0, 48), clip(14, 48, 96, link: 2)])]), "audio": .array([lane(4, [clip(15, 48, 96, link: 2)], locked: true)])])
        XCTAssertNil(VideosModel.rippleDeleteSteps(removing: [10], sequence: locked))
        XCTAssertNil(VideosModel.rippleDeleteSteps(removing: [15], sequence: locked))
    }

    /// A project with no clips, and nothing saved for it, opens on Media; one with clips on Properties.
    func testInitialTabIsMediaForEmptyProject() {
        XCTAssertEqual(R.initialTab(hasClips: false, saved: nil), .media)
        XCTAssertEqual(R.initialTab(hasClips: true, saved: nil), .properties)
    }

    /// A tab saved for the open project wins, clips or not.
    func testInitialTabKeepsSavedTab() {
        for tab in VideoInspectorTab.allCases {
            XCTAssertEqual(R.initialTab(hasClips: false, saved: tab), tab)
            XCTAssertEqual(R.initialTab(hasClips: true, saved: tab), tab)
        }
    }

    /// Entering wide still follows what is up (History, a form, a panel), else keeps the tab, whatever the open chose.
    func testTabEnteringWideUnchangedByInitialTabRule() {
        let opened = R.initialTab(hasClips: false, saved: nil)
        XCTAssertEqual(R.tabEnteringWide(current: opened, history: true, form: false, panel: nil), .history)
        XCTAssertEqual(R.tabEnteringWide(current: opened, history: false, form: true, panel: nil), .properties)
        XCTAssertEqual(R.tabEnteringWide(current: opened, history: false, form: false, panel: .clip), .properties)
        XCTAssertEqual(R.tabEnteringWide(current: .properties, history: false, form: false, panel: .media), .media)
        XCTAssertEqual(R.tabEnteringWide(current: opened, history: false, form: false, panel: nil), .media)
        XCTAssertEqual(R.tabEnteringWide(current: .history, history: false, form: false, panel: nil), .history)
    }

    /// The model applies the rule once per open: a layout change or a later refresh never moves the tab, and the tab a
    /// person picked is remembered for that project.
    func testModelAppliesInitialTabOncePerOpen() {
        let model = VideosModel()
        let empty = UUID(), full = UUID()
        open(model, id: empty, clips: false)
        XCTAssertEqual(model.inspectorTab, .media, "an empty project opens on Media")
        model.inspectorTab = .history
        model.layoutMode = .compact; model.layoutMode = .wide
        model.applyInitialInspectorTab()
        XCTAssertEqual(model.inspectorTab, .history, "applied once: nothing moves it afterwards")

        model.open = false
        open(model, id: full, clips: true)
        XCTAssertEqual(model.inspectorTab, .properties, "a project with clips opens on Properties")

        model.open = false
        open(model, id: empty, clips: false)
        XCTAssertEqual(model.inspectorTab, .history, "the tab picked for that project comes back")
    }

    /// The header's place line: track, then the clip's in and out on the sequence (left to right in every language).
    func testClipHeaderPlace() {
        let sequence = Self.sequence(clips: [Self.clip(1, start: 168, duration: 228)], audio: [])
        let clip = sequence["video"].array[0]["items"].array[0]
        XCTAssertEqual(VideoClipHeader.place(clip: clip, sequence: sequence), "V1 · 00:07:00 – 00:16:12")
        let audio = Self.sequence(clips: [], audio: [Self.clip(2, start: 0, duration: 48)])
        XCTAssertEqual(VideoClipHeader.place(clip: audio["audio"].array[0]["items"].array[0], sequence: audio), "A1 · 00:00:00 – 00:02:00")
    }

    /// Volume: the clip's own gain (an audio clip) or its linked audio's; none for a clip without sound. A release
    /// writes one `clip.audioGain` set (one History step) naming the clip's sound itself: the engine follows a link only
    /// while Linked Selection is on, and sets gain on audio-track clips only.
    func testClipVolumeReadsAndWritesOneGain() {
        let model = makeModel(linkedAudio: true)
        XCTAssertEqual(model.clipVolume, -6)
        model.setClipVolume(-3, clip: .integer(1))
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps.first?.id, "clip.audioGain")
        XCTAssertEqual(steps.first?.params, ["clips": .array([.integer(2)]), "mode": .string("set"), "db": .number(-3)], "the video's linked sound")
        XCTAssertNil(makeModel(linkedAudio: false).clipVolume, "a clip with no sound has no volume")
    }

    /// The clips a volume write names, from the clip the drag started on: a selected audio clip itself; a video clip's
    /// every linked audio clip, in one write (one History step); nothing for a clip with no sound or one gone mid-drag,
    /// and then the slider still re-reads the project (work settles).
    func testClipVolumeWritesTheSoundOfTheDragsClip() {
        var model = makeModel(linkedAudio: true)
        select(model, 2)
        model.setClipVolume(-9, clip: .integer(2))
        XCTAssertEqual(steps.map(\.id), ["clip.audioGain"])
        XCTAssertEqual(steps[0].params["clips"], .array([.integer(2)]), "a selected audio clip: its own id")

        model = makeModel(linkedAudio: true, secondAudio: true)
        model.setClipVolume(-9, clip: .integer(1))
        XCTAssertEqual(steps.map(\.id), ["clip.audioGain"], "one write")
        XCTAssertEqual(steps[0].params["clips"], .array([.integer(2), .integer(4)]), "both linked audio clips")

        model = makeModel(linkedAudio: false)
        var settled = model.workSettled
        model.setClipVolume(-9, clip: .integer(1))
        XCTAssertTrue(steps.isEmpty, "a clip with no sound takes no write")
        XCTAssertEqual(model.workSettled, settled + 1, "the slider shows the project's value again")

        model = makeModel(linkedAudio: true)
        settled = model.workSettled
        model.setClipVolume(-9, clip: .integer(42))
        XCTAssertTrue(steps.isEmpty, "a clip gone mid-drag takes no write")
        XCTAssertEqual(model.workSettled, settled + 1)
    }

    /// The Audio gain form with exactly one clip selected targets that clip's sound, as the Volume slider writes it (a
    /// video clip's linked audio, an audio clip itself); several selected, or a clip with no sound, keep the selected
    /// clip as before, and other forms are unchanged.
    func testAudioGainFormTargetsTheLinkedSound() {
        func field(_ name: String) -> VideoField { VideoField(name: name, kind: "clipList", optional: true, choices: [], children: [], defaultValue: .null) }
        let gain = VideoCommand(id: "clip.audioGain", label: "Audio Gain", supported: true, enabled: true, reason: nil, fields: [field("clips")])
        let effect = VideoCommand(id: "effects.apply", label: "Effects", supported: true, enabled: true, reason: nil, fields: [field("clips")])
        var model = makeModel(linkedAudio: true)
        XCTAssertEqual(VideoCommandForm.initialParams(gain, model: model)["clips"], .array([.integer(2)]), "the video's linked sound")
        XCTAssertEqual(VideoCommandForm.initialParams(effect, model: model)["clips"], .array([.integer(1)]), "other forms: the selected clip")
        select(model, 2)
        XCTAssertEqual(VideoCommandForm.initialParams(gain, model: model)["clips"], .array([.integer(2)]), "an audio clip itself")
        model = makeModel(linkedAudio: true, secondAudio: true)
        XCTAssertEqual(VideoCommandForm.initialParams(gain, model: model)["clips"], .array([.integer(2), .integer(4)]))
        model = makeModel(linkedAudio: false)
        XCTAssertEqual(VideoCommandForm.initialParams(gain, model: model)["clips"], .array([.integer(1)]), "no sound: as before")
        model = makeModel(linkedAudio: true, second: true)
        guard case .object(var root) = model.snapshot, case .object(var sequence) = root["sequence"] else { return XCTFail() }
        sequence["selection"] = .array([.integer(1), .integer(3)]); root["sequence"] = .object(sequence); model.snapshot = .object(root)
        XCTAssertNil(model.audioGainFormClips)
        XCTAssertEqual(VideoCommandForm.initialParams(gain, model: model)["clips"], .array([.integer(1)]), "several selected: as before")
    }

    /// The real engine, a 6 s matte on V1 with a 440 Hz tone on A1 linked to it: the Volume slider's write on the VIDEO
    /// clip sets the tone's gain with Linked Selection on and off, as one History step that one Undo takes back.
    func testClipVolumeSetsTheLinkedSoundWithLinkedSelectionOnAndOff() async throws {
        let (project, video, audio) = try Self.makeLinkedToneProject()
        defer { try? FileManager.default.removeItem(at: project.root) }
        let model = VideosModel()
        model.open(project)
        let opened = await VideoPlaybackFixture.wait(10) { model.open && !model.busy }
        XCTAssertTrue(opened, model.error ?? "open timed out")
        func gain() -> Double? { model.snapshot["sequence"]["audio"].array.flatMap { $0["items"].array }.first { $0["clip"] == audio }?["gainDb"].double }
        func past() -> Int { model.snapshot["history"]["past"].array.count }
        for (linked, db) in [(true, -12.0), (false, -18.0)] {
            await model.run("sequence.linkedSelection", ["on": .bool(linked)])?.value
            await model.run("timeline.select", ["clips": .array([video])])?.value
            XCTAssertEqual(model.selectedClip["clip"], video, "linked selection \(linked)")
            XCTAssertEqual(model.snapshot["sequence"]["selection"].array.count, linked ? 2 : 1, "linked selection \(linked)")
            XCTAssertEqual(gain(), 0)
            let before = past()
            model.setClipVolume(db, clip: video)
            let landed = await VideoPlaybackFixture.wait(10) { !model.busy && gain() == db }
            XCTAssertTrue(landed, "linked selection \(linked): the sound's gain is \(String(describing: gain())), \(model.error ?? "")")
            XCTAssertEqual(model.clipVolume, db, "the slider reads the value")
            XCTAssertEqual(past(), before + 1, "one History step")
            model.undo()
            let undone = await VideoPlaybackFixture.wait(10) { !model.busy && gain() == 0 && past() == before }
            XCTAssertTrue(undone, "one Undo: \(String(describing: gain()))")
        }
        // The Audio gain form, Linked Selection still off and only the video selected: its Apply sets the sound too.
        let form = try XCTUnwrap(model.commands.first { $0.id == "clip.audioGain" })
        var params = VideoCommandForm.initialParams(form, model: model)
        XCTAssertEqual(params["clips"], .array([audio]))
        params["mode"] = .string("set"); params["db"] = .number(-7)
        let before = past()
        model.runEdit(form.id, params)
        let applied = await VideoPlaybackFixture.wait(10) { !model.busy && gain() == -7 }
        XCTAssertTrue(applied, "the form sets the sound: \(String(describing: gain())), \(model.error ?? "")")
        XCTAssertEqual(past(), before + 1, "one History step")
        model.close()
        _ = await VideoPlaybackFixture.wait(10) { !model.open && !model.busy }
    }

    /// A saved 320x180 24 fps project: a 6 s matte on V1 and a 6 s 440 Hz tone (a WAV imported as the app imports media)
    /// on A1, linked to it, as a video with sound is; nothing selected. Returns the project, the matte's and the tone's ids.
    static func makeLinkedToneProject() throws -> (VideoProject, VideoJSON, VideoJSON) {
        let id = UUID()
        let root = try VideosWorker.directory().appendingPathComponent(id.uuidString)
        let session = try VideoSession(root: root, create: VideoJSON.object(["name": .string("Sound fixture"), "width": .integer(320), "height": .integer(180), "fps": .integer(24), "video": .integer(2), "audio": .integer(1)]).data())
        func call(_ action: UInt32, _ input: VideoJSON) throws -> VideoJSON { try JSONDecoder().decode(VideoJSON.self, from: session.call(action, input.data()).bytes) }
        func edit(_ command: String, _ params: [String: VideoJSON]) throws -> VideoJSON { try call(5, .object(["id": .string(command), "params": .object(params)])) }
        let matte = try edit("file.newColorMatte", ["color": .string("#c03020"), "seconds": .integer(6)])["output"]["item"]
        _ = try edit("timeline.place", ["item": matte, "track": .string("V1"), "audio": .bool(false)])
        var wav = Data()
        let rate = 16000, count = rate * 6
        func u16(_ value: UInt16) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var little = value.littleEndian; withUnsafeBytes(of: &little) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: "RIFF".utf8); u32(UInt32(36 + count * 2)); wav.append(contentsOf: "WAVEfmt ".utf8)
        u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate * 2)); u16(2); u16(16); wav.append(contentsOf: "data".utf8); u32(UInt32(count * 2))
        for sample in 0..<count { u16(UInt16(bitPattern: Int16(sin(Double(sample) * 2 * .pi * 440 / Double(rate)) * 12000))) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try wav.write(to: root.appendingPathComponent("assets/tone.wav"))
        let tone = try call(7, .object(["name": .string("tone.wav")]))["output"]["items"].array[0]
        _ = try edit("timeline.place", ["item": tone, "track": .string("A1"), "time": .integer(0), "video": .bool(false), "audio": .bool(true)])
        let sequence = try JSONDecoder().decode(VideoJSON.self, from: session.call(3).bytes)["sequence"]
        let video = sequence["video"].array[0]["items"].array[0]["clip"], audio = sequence["audio"].array[0]["items"].array[0]["clip"]
        _ = try edit("timeline.select", ["clips": .array([video, audio])])
        _ = try edit("clip.link", ["clips": .array([video, audio])])
        _ = try edit("timeline.select", ["clips": .array([])])
        _ = try edit("playhead.set", ["frame": .integer(0)])
        try session.close()
        let project = VideoProject(id: id, title: "Sound fixture", modified: Date(), root: root, duration: 6, thumbnail: root.appendingPathComponent("thumbnail.png"))
        return (project, video, audio)
    }

    /// Speed: the clip's speed in percent (a reversed clip's too); a release writes one `clip.speedDuration` that keeps
    /// the clip's direction.
    func testClipSpeedReadsAndWritesOneSpeed() {
        let model = makeModel(linkedAudio: false, speed: 0.5, reverse: true)
        XCTAssertEqual(model.clipSpeedPercent, 50)
        model.setClipSpeed(150, clip: .integer(1))
        XCTAssertEqual(steps.count, 1)
        XCTAssertEqual(steps.first?.id, "clip.speedDuration")
        XCTAssertEqual(steps.first?.params, ["clips": .array([.integer(1)]), "speed": .number(150), "reverse": .bool(true)])
    }

    /// A release writes to the clip its drag started on, with that clip's direction, even when the selection moved to
    /// another clip mid-drag; a clip that is gone by then takes no write.
    func testSliderReleaseWritesToTheDragsClip() {
        let model = makeModel(linkedAudio: true, speed: 0.5, reverse: true, second: true)
        select(model, 3)
        XCTAssertEqual(model.selectedClip["clip"], .integer(3), "the selection moved mid-drag")
        model.setClipSpeed(150, clip: .integer(1))
        model.setClipVolume(-3, clip: .integer(1))
        XCTAssertEqual(steps.map(\.id), ["clip.speedDuration", "clip.audioGain"])
        XCTAssertEqual(steps[0].params, ["clips": .array([.integer(1)]), "speed": .number(150), "reverse": .bool(true)], "clip 1's speed, clip 1's direction")
        XCTAssertEqual(steps[1].params["clips"], .array([.integer(2)]), "clip 1's sound")
        steps = []
        model.setClipSpeed(150, clip: .integer(42))
        model.setClipVolume(-3, clip: .integer(42))
        XCTAssertTrue(steps.isEmpty, "a clip that is gone takes no write")
    }

    /// The sliders are off exactly while the editor refuses an edit (work running, Ask Senko holding it, a recording),
    /// and a refused edit still counts as settled work, so a slider shows the project's value again.
    func testEditsRefusedRuleAndRefusedWorkSettles() {
        XCTAssertFalse(VideosModel.refusesEdits(busy: false, recording: false))
        XCTAssertTrue(VideosModel.refusesEdits(busy: true, recording: false))
        XCTAssertTrue(VideosModel.refusesEdits(busy: false, recording: true))
        let model = VideosModel()
        XCTAssertFalse(model.editsRefused)
        model.busy = true
        XCTAssertTrue(model.editsRefused)
        let before = model.workSettled
        XCTAssertNil(model.perform { XCTFail("a refused edit never runs") }, "refused")
        XCTAssertEqual(model.workSettled, before + 1, "the refusal settles, so the slider re-reads the project")
        model.busy = false; model.recordingSince = Date()
        XCTAssertTrue(model.editsRefused)
    }

    /// The project's summary rows: size, frame rate and length, as the title row writes them.
    func testProjectSummaryRows() {
        let sequence = Self.sequence(clips: [Self.clip(1, start: 0, duration: 144)], audio: [])
        XCTAssertEqual(VideoProjectSummary.size(sequence), "1280 × 720")
        XCTAssertEqual(VideoProjectSummary.frameRate(sequence), "24 fps")
        XCTAssertEqual(VideoProjectSummary.length(sequence), "0:06")
    }

    /// The wide tool column is 60 wide; the monitor's has what it and the inspector leave.
    func testWideToolRailWidth() {
        XCTAssertEqual(VideosLayout.wideToolColumn, 60)
        XCTAssertEqual(VideosLayout.wideMonitorColumn(width: 1180), 1180 - 60 - 320)
    }

    // MARK: Helpers

    private func open(_ model: VideosModel, id: UUID, clips: Bool) {
        model.snapshot = .object(["sequence": Self.sequence(clips: clips ? [Self.clip(1, start: 0, duration: 144)] : [], audio: [])])
        model.open = true
        model.setProjectIDForTesting(id)
        model.applyInitialInspectorTab()
    }

    private func select(_ model: VideosModel, _ id: Int64) {
        guard case .object(var root) = model.snapshot, case .object(var sequence) = root["sequence"] else { return }
        sequence["selection"] = .array([.integer(id)]); root["sequence"] = .object(sequence); model.snapshot = .object(root)
    }

    /// Clip 1 on V1 (linked to audio clip 2 on A1 when `linkedAudio`, gain −6; and to audio clip 4 on A2 too when
    /// `secondAudio`), clip 3 after it when `second`; clip 1 selected.
    private func makeModel(linkedAudio: Bool, speed: Double = 1, reverse: Bool = false, second: Bool = false, secondAudio: Bool = false) -> VideosModel {
        steps = []
        let model = VideosModel()
        model.previewCalls = VideoPreviewCalls(overlays: { _ in .object(["items": .array([])]) }, run: { [weak self] in self?.steps += $0 })
        var video = Self.clip(1, start: 0, duration: 144)
        var audio = Self.clip(2, start: 0, duration: 144)
        if case .object(var fields) = video {
            fields["link"] = linkedAudio ? .integer(9) : .null; fields["speed"] = .number(speed); fields["reverse"] = .bool(reverse)
            video = .object(fields)
        }
        if case .object(var fields) = audio { fields["link"] = .integer(9); fields["gainDb"] = .number(-6); audio = .object(fields) }
        var sequence = Self.sequence(clips: [video] + (second ? [Self.clip(3, start: 144, duration: 48)] : []), audio: linkedAudio ? [audio] : [])
        if case .object(var fields) = sequence {
            fields["selection"] = .array([.integer(1)])
            if secondAudio, case .object(var other) = Self.clip(4, start: 0, duration: 144) {
                other["link"] = .integer(9)
                fields["audio"] = .array(fields["audio"]!.array + [.object(["id": .integer(7), "name": .string("Audio 2"), "transitions": .array([]),
                                                                            "items": .array([.object(other)])])])
            }
            sequence = .object(fields)
        }
        model.snapshot = .object(["revision": .integer(1), "sequence": sequence])
        model.open = true
        return model
    }

    private static func clip(_ id: Int64, start: Int64, duration: Int64) -> VideoJSON {
        let frame: Int64 = 10_584_000_000
        return .object(["clip": .integer(id), "name": .string("Clip \(id)"), "start": .integer(start * frame), "end": .integer((start + duration) * frame),
                        "startFrame": .integer(start), "durationFrames": .integer(duration), "endFrame": .integer(start + duration),
                        "gainDb": .number(0), "speed": .number(1), "reverse": .bool(false)])
    }

    private static func sequence(clips: [VideoJSON], audio: [VideoJSON]) -> VideoJSON {
        let end = (clips + audio).map { $0["endFrame"].int }.max() ?? 0
        return .object([
            "playhead": .integer(0), "durationFrames": .integer(max(end, 144)), "selection": .array([]),
            "settings": .object(["width": .integer(1280), "height": .integer(720), "frame_rate": .object(["num": .integer(24), "den": .integer(1)])]),
            "video": .array([.object(["id": .integer(5), "name": .string("Video 1"), "transitions": .array([]), "items": .array(clips)])]),
            "audio": .array([.object(["id": .integer(6), "name": .string("Audio 1"), "transitions": .array([]), "items": .array(audio)])]),
        ])
    }
}
