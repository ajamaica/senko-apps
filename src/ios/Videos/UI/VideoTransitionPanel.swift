import SwiftUI

/// A transition type's icon: one per FilmCraft catalog id (`Video Transitions` folders), different from every other id
/// in its folder; the folder's for an id FilmCraft adds later, then the fallback. The table is
/// src/shared/videos/ui/transition-icons.json (Android reads the same), listed in docs/design/videos-ios/icons.md.
/// Shared by the timeline chips and the panel's type grid.
enum VideoTransitionStyle {
    static let byID: [String: String] = [
        "block_motion": "square.grid.2x2",
        "flip_motion": "arrow.left.and.right.righttriangle.left.righttriangle.right",
        "fold_motion": "book",
        "pop_motion": "arrow.up.left.and.arrow.down.right",
        // direction: absolute (video transition motion on the frame)
        "pull_motion": "arrow.left.to.line",
        "spin_motion": "arrow.clockwise",
        "spring_motion": "arrow.up.arrow.down",
        "travel_motion": "airplane",
        "additive_dissolve": "plus.circle",
        "blur_dissolve": "drop.halffull",
        "burn_alpha": "flame",
        "cross_dissolve": "circle.lefthalf.striped.horizontal",
        "dip_to_black": "circle.fill",
        "dip_to_color": "paintpalette",
        "dip_to_white": "circle",
        "film_dissolve": "film",
        "luma_fade": "sun.min",
        "morph_cut": "person.crop.circle",
        "mosaic_transition": "square.grid.3x3",
        "chaos": "tornado",
        "earthquake": "waveform.path",
        "flicker": "lightbulb",
        "glass": "diamond",
        "glitch": "bolt.horizontal",
        "grunge": "scribble",
        "kaleidoscope": "hexagon",
        "liquid_distortion": "drop",
        "tv_power": "tv",
        "vhs_damage": "recordingtape",
        "vr_chroma_leaks": "drop.triangle",
        "vr_gradient_wipe": "rectangle.lefthalf.inset.filled",
        "vr_iris_wipe": "camera.aperture",
        "vr_light_leaks": "sun.haze",
        "vr_light_rays": "sun.max",
        "vr_mobius_zoom": "infinity",
        "vr_random_blocks": "square.grid.3x3",
        "vr_spherical_blur": "globe",
        "burn_chroma": "flame",
        "chroma_leak": "drop",
        "cross_zoom": "arrow.up.left.and.down.right.magnifyingglass",
        "directional_blur_transition": "wind",
        "flare": "sun.max",
        "flash": "bolt",
        "glow": "light.max",
        "lens_blur": "camera.aperture",
        "light_leak": "sun.haze",
        "light_sweep": "rays",
        "phosphor": "circle.hexagongrid",
        "radial_blur": "circle.dotted",
        "ray": "light.beacon.max",
        "solarize": "sun.min",
        "stripe": "line.3.horizontal",
        "zoom_blur": "plus.magnifyingglass",
        "roll_3d": "rotate.3d",
        "film_roll": "film.stack",
        "push": "arrow.forward.square",
        "roll": "scroll",
        "slide": "rectangle.on.rectangle",
        "split": "rectangle.split.2x1",
        "stretch": "arrow.left.and.right",
        "whip": "wind",
        "motion_camera": "video",
        "motion_tween": "point.topleft.down.to.point.bottomright.curvepath",
        "shape_dissolve": "circle.square",
        "shape_flow": "water.waves",
        "text_animator": "textformat.abc",
        "typewriter": "keyboard",
        "spin_3d": "rotate.3d",
        "spinback_3d": "arrow.counterclockwise",
        "frame": "square.dashed",
        "louver": "blinds.horizontal.closed",
        "mirror_transition": "arrow.left.and.right.righttriangle.left.righttriangle.right",
        "page_peel": "doc.text",
        "slice": "scissors",
        "wave": "water.waves",
        "clock_wipe": "clock",
        "linear_wipe": "rectangle.lefthalf.inset.filled",
        "neon_wipe": "lightbulb",
        "panel_wipe": "rectangle.split.3x1",
        "plateau_wipe": "chart.bar",
        "radial_wipe": "circle.bottomhalf.filled",
        "soft_wipe": "cloud",
        "star_wipe": "star",
        "stretch_wipe": "arrow.left.and.right",
    ]
    static let byFolder: [String: String] = [
        "Animation": "rectangle.2.swap", // l10n-ok: a FilmCraft folder id
        "Dissolve": "circle.lefthalf.filled", // l10n-ok: a FilmCraft folder id
        "Grunge & Distort": "waveform.path.ecg.rectangle", // l10n-ok: a FilmCraft folder id
        "Immersive Video": "view.3d", // l10n-ok: a FilmCraft folder id
        "Lights & Blurs": "light.max", // l10n-ok: a FilmCraft folder id
        // direction: absolute (video transition motion on the frame)
        "Slide": "rectangle.portrait.and.arrow.right", // l10n-ok: a FilmCraft folder id
        "Smart Tools": "person.crop.rectangle", // l10n-ok: a FilmCraft folder id
        "Text": "textformat", // l10n-ok: a FilmCraft folder id
        "Transformers": "cube.transparent", // l10n-ok: a FilmCraft folder id
        "Wipe": "rectangle.righthalf.inset.filled", // l10n-ok: a FilmCraft folder id
    ]
    /// Any other (a legacy transition, one FilmCraft adds later).
    static let fallback = "rectangle.on.rectangle.angled"

    static func symbol(id: String, folder: String) -> String { byID[id] ?? byFolder[folder] ?? fallback }
}

/// The Transition panel (in the form host): the selected transition's length, Remove, and its type. Each control writes
/// one command (one undo step): the duration slider `sequence.setTransition {frames}` on release; Remove
/// `sequence.removeTransition`; a type re-applies the cut with that type at the same length
/// (`VideosModel.setTransitionType`). The panel follows its cut, so it stays on the transition a type change replaced.
struct VideoTransitionPanel: View {
    let model: VideosModel
    @Environment(\.videoFormClose) private var dismiss
    @State private var frames = 24.0

    private var target: VideoTransitionTarget? { model.transitionPanelTarget }
    private var current: VideoJSON? { target.flatMap(model.transition) }

    /// The types the Effects panel lists (the `Video Transitions` folders, not the legacy ones), grouped by folder in the
    /// engine's order, by name within each.
    private var groups: [(folder: String, types: [VideoJSON])] {
        var order: [String] = []
        var types: [String: [VideoJSON]] = [:]
        for effect in model.snapshot["effects"].array
        where effect["kind"].text == "VideoTransition" && effect["category"].array.first?.text == "Video Transitions" { // l10n-ok: engine ids
            let folder = effect["folder"].text
            if types[folder] == nil { order.append(folder) }
            types[folder, default: []].append(effect)
        }
        return order.map { folder in (folder, (types[folder] ?? []).sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }) }
    }
    private func name(_ effect: VideoJSON) -> String { videoEffectText(effect["name"].text.isEmpty ? effect["id"].text : effect["name"].text, .name) }

    var body: some View {
        VideoFormScaffold {
            if let target, let current {
                let top = model.transitionMaxFrames(target)
                let id = current["id"].int
                Section {
                    VideoSliderControl(title: "Duration (clip)", value: $frames, range: 2...Double(max(3, top)), step: 1,
                                       format: { AppLocalized("\(Int64($0.rounded())) frames") }, limit: 2...Double(max(3, top)),
                                       id: "videos.panel.transition.duration",
                                       onCommit: { model.setTransitionFrames(id, frames: min(top, Int64($0.rounded()))) })
                        .environment(\.videoFormOwner, "\(id)")
                        // Room for two frames or less: nothing to choose (the track would offer a third).
                        .disabled(top < 3)
                    Button(role: .destructive) { model.removeTransition(id) } label: {
                        Label("Remove transition", systemImage: "trash").foregroundStyle(SenkoColor.error)
                    }.accessibilityIdentifier("videos.panel.transition.remove")
                }
                ForEach(groups, id: \.folder) { group in
                    Section {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                            ForEach(group.types, id: \.["id"].text) { type in typeButton(type, target: target, selected: type["id"].text == current["effect"].text) }
                        }.padding(.vertical, 4)
                    } header: { Text(verbatim: videoTransitionFolderTitle(group.folder)) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.panel.transition")
        .onAppear(perform: load)
        .onChange(of: model.snapshot["revision"]) { _, _ in load() }
        .onChange(of: model.transitionPanelTarget) { _, _ in load() }
    }

    private func typeButton(_ type: VideoJSON, target: VideoTransitionTarget, selected: Bool) -> some View {
        let id = type["id"].text
        let shape = RoundedRectangle(cornerRadius: SenkoRadius.md)
        return Button { model.setTransitionType(target, effect: id) } label: {
            VStack(spacing: SenkoSpace.s4) {
                Image(systemName: VideoTransitionStyle.symbol(id: id, folder: type["folder"].text)).senkoIcon(SenkoIconSize.control).frame(height: 28)
                Text(verbatim: name(type)).senkoType(.caption).lineLimit(2).multilineTextAlignment(.center).senkoFit(.moderate)
            }.frame(maxWidth: .infinity, minHeight: 68).padding(SenkoSpace.s4)
                .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised, in: shape)
                .overlay { shape.strokeBorder(selected ? SenkoColor.ember : SenkoColor.line, lineWidth: selected ? SenkoBorder.strong : SenkoBorder.hairline) }
                .contentShape(shape)
        }.buttonStyle(.plain).foregroundStyle(selected ? SenkoColor.ember : SenkoColor.ink)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("videos.panel.transition.type.\(id)")
    }

    /// Reads the length after any edit (here or elsewhere); a transition that went away (Remove, an undo) closes the panel.
    private func load() {
        guard let current else {
            if model.transitionPanelOpen, model.snapshot["sequence"] != .null { dismiss() }
            return
        }
        frames = Double(current["duration"].int / max(1, model.ticksPerFrame))
    }
}

/// A transition folder's header ("Dissolve") under its own context key, "Dissolve (transition folder)" (office_strings.py
/// VIDEOS_FOLDER_SUFFIX), so it never takes an effect name's or a blend mode's word. A folder FilmCraft adds later
/// shows its English name, never another key.
func videoTransitionFolderTitle(_ folder: String) -> String {
    folder.isEmpty ? folder : AppBundle.current.localizedString(forKey: folder + " (transition folder)", value: folder, table: nil) // l10n-ok: the key suffix
}
