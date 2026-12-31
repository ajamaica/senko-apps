import SwiftUI

/// The Clip list's first row (the wide inspector's Properties and the phone's Clip sheet): a small picture of the clip
/// (its first filmstrip tile, else its timeline colour), its name, and where it sits: `V1 · 00:07:00 – 00:16:12`.
/// The place line reads left to right in every language; the row itself mirrors.
struct VideoClipHeader: View {
    let model: VideosModel
    let clip: VideoJSON

    var body: some View {
        let sequence = model.snapshot["sequence"]
        HStack(spacing: SenkoSpace.s12) {
            thumbnail
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(verbatim: clip.mediaName).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .lineLimit(2).truncationMode(.middle)
                // Wraps (after the dot or the dash) rather than cut: the largest text sizes still show the end timecode.
                Text(verbatim: Self.place(clip: clip, sequence: sequence))
                    .senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .keepsLeftToRight()
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("videos.clip.header")
    }

    /// The clip's first tile from the timeline's filmstrip store; a flat fill in its timeline colour until there is one
    /// (titles, sounds, a clip whose frames were never read).
    private var thumbnail: some View {
        // Read so a clear (another project, a relink) redraws this with no earlier picture.
        _ = model.filmstrips.generation
        let first = model.filmstrips.last(clip: clip["clip"].int).min { $0.span.from < $1.span.from }?.images.first
        return ZStack {
            Rectangle().fill(VideoClipColors.fill(content))
            if let first { Image(uiImage: first).resizable().scaledToFill() }
            else { Image(systemName: content.symbol).senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.ink.opacity(0.7)) }
        }
        .frame(width: 48, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .accessibilityHidden(true)
    }

    private var content: VideoClipContent {
        let audio = model.snapshot["sequence"]["audio"].array.contains { $0["items"].array.contains { $0["clip"] == clip["clip"] } }
        let type = model.media.first { $0["item"] == clip["item"] }?["type"].text
        return VideoClipContent.of(clip, audioTrack: audio, itemType: type)
    }

    /// `V1 · 00:07:00 – 00:16:12`: the clip's track (V1… then A1…, as the timeline's headers) and its in and out on the
    /// sequence, as the timeline's timecodes.
    static func place(clip: VideoJSON, sequence: VideoJSON) -> String {
        let track = trackCode(clip: clip, sequence: sequence)
        let fps = VideoTimeline.fps(sequence), total = max(1, sequence["durationFrames"].int)
        let start = clip["startFrame"].int, end = clip["endFrame"] == .null ? start + clip["durationFrames"].int : clip["endFrame"].int
        let span = "\(VideoTimeline.timecode(start, fps: fps, duration: total)) – \(VideoTimeline.timecode(end, fps: fps, duration: total))"
        return track.map { "\($0) · \(span)" } ?? span
    }
    /// `V1`, `A2`: the clip's track as the timeline's headers name it (nil when no track holds the clip).
    static func trackCode(clip: VideoJSON, sequence: VideoJSON) -> String? {
        let owns = { (track: VideoJSON) in track["items"].array.contains { $0["clip"] == clip["clip"] } }
        return sequence["video"].array.firstIndex(where: owns).map { "V\($0 + 1)" } ?? sequence["audio"].array.firstIndex(where: owns).map { "A\($0 + 1)" }
    }
}

/// The Clip list's Sound, Timing and Effects groups, under the header: Volume and Speed as sliders that write once on
/// release (one History step each), then Trim, the clip's effects and Add effect. Each keeps a row to its full form
/// (Audio gain's modes, Speed's reverse and ripple, Effect controls).
struct VideoClipQuickSections: View {
    let model: VideosModel
    /// Opens a command's form (the editor's `choose`).
    let choose: (String) -> Void

    var body: some View {
        let clip = model.selectedClip["clip"]
        Section {
            if let volume = model.clipVolume {
                VideoClipValueSlider(model: model, title: "Volume", current: volume, clip: clip, range: -60...15, limit: -96...96,
                                     step: 0.5, unit: "dB", id: "videos.clip.volume") { model.setClipVolume($0, clip: $1) }
            }
            Button("Audio gain", systemImage: "speaker.wave.2") { choose("clip.audioGain") }
                .accessibilityIdentifier("videos.clip.audioGain")
        } header: { Text("Sound") }
        .listRowBackground(SenkoColor.surface)
        Section {
            if let speed = model.clipSpeedPercent {
                VideoClipValueSlider(model: model, title: "Speed", current: speed, clip: clip, range: 25...400, limit: 1...10_000,
                                     step: 5, unit: "%", id: "videos.clip.speed") { model.setClipSpeed($0, clip: $1) }
            }
            Button("Speed options", systemImage: VideoContextAction.speed.symbol) { choose("clip.speedDuration") }
                .accessibilityIdentifier("videos.clip.speedOptions")
            Button("Trim", systemImage: "crop") { choose("timeline.trim") }
                .accessibilityIdentifier("videos.clip.trim")
        } header: { Text("Timing (clip)") } // the app's "Timing" is a slide animation's
        .listRowBackground(SenkoColor.surface)
        Section {
            ForEach(Array(model.appliedClipEffects.enumerated()), id: \.offset) { offset, effect in
                Button { choose("effects.setParam") } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "camera.filters").foregroundStyle(SenkoColor.ember)
                        Text(verbatim: effect.name).foregroundStyle(SenkoColor.ink).lineLimit(1)
                        Spacer(minLength: SenkoSpace.s8)
                        Text(effect.enabled ? "On" : "Off").senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .listRowBackground(SenkoColor.raised)
                .accessibilityElement(children: .combine)
                .accessibilityHint(Text("Effect controls"))
                .accessibilityIdentifier("videos.clip.effect.\(offset)")
            }
            Button("Effect controls", systemImage: "slider.horizontal.3") { choose("effects.setParam") }
                .listRowBackground(SenkoColor.surface)
            Button { choose("effects.apply") } label: { Label("Add effect", systemImage: "plus") }
                .foregroundStyle(SenkoColor.ember)
                .listRowBackground(SenkoColor.surface)
                .accessibilityIdentifier("videos.clip.addEffect")
        } header: { Text("Effects") }
    }
}

extension VideosModel {
    /// The selected clip's volume (clip gain, dB): its own on an audio track, else its linked audio's; nil for a clip
    /// with no sound (`clip.audioGain` changes audio-track clips only, the selection's links included).
    var clipVolume: Double? {
        let clip = selectedClip
        guard clip != .null else { return nil }
        let audio = snapshot["sequence"]["audio"].array.flatMap { $0["items"].array }
        if audio.contains(where: { $0["clip"] == clip["clip"] }) { return clip["gainDb"].double }
        guard clip["link"] != .null, let partner = audio.first(where: { $0["link"] == clip["link"] }) else { return nil }
        return partner["gainDb"].double
    }
    /// The timeline item of clip `id`, nil once it is gone (deleted, or undone away).
    func clipItem(_ id: VideoJSON) -> VideoJSON? {
        guard id != .null else { return nil }
        return tracks.lazy.flatMap { $0["items"].array }.first { $0["clip"] == id }
    }
    /// The audio-track clips that carry clip `id`'s sound: itself on an audio track, else every audio clip linked to it;
    /// empty for a clip with no sound or one that is gone. Android twin: `VideoClipQuick.soundClips`.
    func soundClips(_ id: VideoJSON) -> [VideoJSON] {
        guard let item = clipItem(id) else { return [] }
        let audio = snapshot["sequence"]["audio"].array.flatMap { $0["items"].array }
        if audio.contains(where: { $0["clip"] == id }) { return [id] }
        guard item["link"] != .null else { return [] }
        return audio.filter { $0["link"] == item["link"] }.map { $0["clip"] }
    }
    /// Ripple delete's steps for the clips `removed` (ids): one `edit.clear`, then one `timeline.move` that brings the later
    /// clips of the tracks that held them earlier by what was removed before each, with the linked partners those clips
    /// have on other tracks. Only those tracks close up: a title or music beside the clip stays where it is (the engine's
    /// own ripple delete moves every track and refuses when a clip on another one spans the cut). Nil when that cannot be
    /// done cleanly (a locked track is involved, a clip and its partner would move by different amounts, or a moved clip
    /// would land on one that stays): the caller falls back to the engine's `edit.rippleDelete`.
    static func rippleDeleteSteps(removing removed: [Int64], sequence: VideoJSON) -> [(id: String, params: [String: VideoJSON])]? {
        let lanes = sequence["video"].array + sequence["audio"].array
        let gone = Set(removed)
        var shifts: [Int64: Int64] = [:], linkShifts: [Int64: Int64] = [:]
        for lane in lanes {
            let cut = lane["items"].array.filter { gone.contains($0["clip"].int) }
            guard !cut.isEmpty else { continue }
            guard !lane["locked"].flag else { return nil }
            for item in lane["items"].array where !gone.contains(item["clip"].int) {
                let shift = cut.filter { $0["end"].int <= item["start"].int }.reduce(Int64(0)) { $0 + ($1["end"].int - $1["start"].int) }
                guard shift > 0 else { continue }
                shifts[item["clip"].int] = shift
                guard item["link"] != .null else { continue }
                if let other = linkShifts[item["link"].int], other != shift { return nil }
                linkShifts[item["link"].int] = shift
            }
        }
        // Partners on tracks that lost nothing follow their clip; one on a track that did must move as its clip does.
        for lane in lanes {
            for item in lane["items"].array where !gone.contains(item["clip"].int) && item["link"] != .null {
                guard let shift = linkShifts[item["link"].int] else { continue }
                if let own = shifts[item["clip"].int] { if own != shift { return nil } } else if lane["locked"].flag { return nil } else { shifts[item["clip"].int] = shift }
            }
        }
        var moves: [VideoJSON] = []
        for lane in lanes {
            var end = Int64.min
            let kept = lane["items"].array.filter { !gone.contains($0["clip"].int) }
                .map { (item: $0, start: $0["start"].int - (shifts[$0["clip"].int] ?? 0)) }.sorted { $0.start < $1.start }
            for (item, start) in kept {
                guard start >= 0, start >= end else { return nil }
                end = start + (item["end"].int - item["start"].int)
                if shifts[item["clip"].int] != nil { moves.append(.object(["clip": item["clip"], "track": lane["id"], "time": .integer(start)])) }
            }
        }
        var steps: [(id: String, params: [String: VideoJSON])] = [("edit.clear", ["clips": .array(removed.map { .integer($0) })])]
        if !moves.isEmpty { steps.append(("timeline.move", ["moves": .array(moves), "insert": .bool(false), "copy": .bool(false), "linked": .bool(false)])) }
        return steps
    }
    /// The effects Add effect offers for `clip`: the command's `allowed` ones (all when empty) of the kind its track takes,
    /// picture effects for a clip on a video track and sound effects for one on an audio track. The engine adds an effect
    /// only to tracks of its kind, so the other kind would change nothing and say nothing. No clip: every allowed effect.
    static func addableEffects(_ effects: [VideoJSON], allowed: [String], clip: VideoJSON, sequence: VideoJSON) -> [VideoJSON] {
        let holds = { (lanes: VideoJSON) in clip != .null && lanes.array.contains { $0["items"].array.contains { $0["clip"] == clip["clip"] } } }
        let kind: String? = holds(sequence["audio"]) ? "Audio" : holds(sequence["video"]) ? "Video" : nil // l10n-ok: engine effect kinds
        return effects.filter { (allowed.isEmpty || allowed.contains($0["id"].text)) && (kind == nil || $0["kind"].text == kind) }
    }
    /// The Audio gain form's `clips` with exactly one clip selected: that clip's sound (`soundClips`), the clips the
    /// Volume slider writes, so the form changes the sound with Linked Selection off too. Nil (the form keeps its usual
    /// selected clip) with no clip or several selected, or a clip with no sound.
    var audioGainFormClips: [VideoJSON]? {
        let selection = snapshot["sequence"]["selection"].array
        guard selection.count == 1 else { return nil }
        let sound = soundClips(selection[0])
        return sound.isEmpty ? nil : sound
    }
    /// Sets clip `id`'s volume (the clip a slider's drag started on): one `clip.audioGain` set naming its sound clips
    /// (`soundClips`) itself, one History step. The engine follows a link only while Linked Selection is on, and sets gain
    /// on audio-track clips only, so the video clip's own id would change nothing with it off. Nothing is sent once the
    /// clip is gone or has no sound (the slider still re-reads the project).
    func setClipVolume(_ db: Double, clip id: VideoJSON) {
        let sound = soundClips(id)
        guard !sound.isEmpty else { settleUnsentWrite(); return }
        writeSetting("clip.audioGain", ["clips": .array(sound), "mode": .string("set"), "db": .number(db)])
    }
    /// The selected clip's speed in percent (100: normal), whichever way it plays; nil with nothing selected.
    var clipSpeedPercent: Double? {
        let clip = selectedClip
        guard clip != .null else { return nil }
        return abs(clip["speed"] == .null ? 1 : clip["speed"].double) * 100
    }
    /// Sets clip `id`'s speed: one `clip.speedDuration` that keeps that clip's direction (the engine's `reverse` defaults
    /// to forward), one History step; nothing once the clip is gone.
    func setClipSpeed(_ percent: Double, clip id: VideoJSON) {
        guard let item = clipItem(id) else { settleUnsentWrite(); return }
        writeSetting("clip.speedDuration", ["clips": .array([id]), "speed": .number(percent), "reverse": .bool(item["reverse"].flag)])
    }
    /// The effects added to the selected clip (Effects › Add effect's choices; not built-ins such as Motion), with their
    /// display names and whether each is on.
    var appliedClipEffects: [(name: String, enabled: Bool)] {
        let addable = Set(commands.first { $0.id == "effects.apply" }?.fields.first { $0.name == "effect" }?.choices ?? [])
        return selectedClip["effects"].array.filter { addable.contains($0["effect"].text) }.map { instance in
            let id = instance["effect"].text, name = effectDefinition(id)["name"].text
            return (name: videoEffectText(name.isEmpty ? id : name, .name), enabled: instance["enabled"] == .null || instance["enabled"].flag)
        }
    }
}
