import SwiftUI

// Mirrors src/shared/videos/ui/command-labels.json (VideoCommandLabelsTests.testTableMatchesSharedJSON keeps them equal).
// Titles, labels and choices are English source strings; the views look them up in Localizable.xcstrings.

/// How a curated command's parameter is edited.
enum VideoParamControl: String, Sendable {
    /// A slider row: label · ember track · value and unit.
    case slider
    /// Office swatches, Custom… and the eyedropper (samples the paused preview).
    case swatch
    case toggle
    /// One menu style for every choice.
    case menu
    /// An exact frame or time: a timecode field with frame steppers.
    case timecode
    case text
    /// Filled by the form (the selection, the playhead, a default) or left out.
    case hidden
}

/// One parameter's label and control.
struct VideoParamLabel: Sendable {
    /// The English label (the catalog key).
    let labelText: String
    let control: VideoParamControl
    let min: Double?
    let max: Double?
    let step: Double?
    let unit: String?
    /// The menu's fixed choices in order: engine value, English label.
    let choiceList: [(value: String, label: String)]
    /// Where the rest of a menu's choices come from (`mixer.strips`, `mixer.submixes`, `effects`, `fonts`, `fonts.styles`).
    let choicesFrom: String?
    /// `frame` / `source`: a slider whose maximum is the sequence frame's or the clip source's width (x, w) or height (y, h).
    let bound: String?

    var label: LocalizedStringKey { videoKey(labelText) }
    /// Engine value → localized label.
    var choices: [String: LocalizedStringKey] {
        Dictionary(uniqueKeysWithValues: choiceList.map { ($0.value, videoKey($0.label)) })
    }
}

/// One curated command: its title, glyph and parameters.
struct VideoCommandLabel: Sendable {
    /// The English title (the catalog key).
    let titleText: String
    /// SF Symbol for the panel header and the Advanced list.
    let symbol: String
    /// The Android twin's Material icon name (kept so the table matches the shared JSON in full).
    let icon: String
    /// Parameters in the table's order.
    let order: [String]
    let params: [String: VideoParamLabel]

    var title: LocalizedStringKey { videoKey(titleText) }
}

enum VideoCommandLabels {
    private static func c(_ id: String, _ title: String, symbol: String, icon: String, _ params: [(String, VideoParamLabel)]) -> (String, VideoCommandLabel) {
        (id, VideoCommandLabel(titleText: title, symbol: symbol, icon: icon, order: params.map(\.0), params: Dictionary(uniqueKeysWithValues: params)))
    }
    private static func p(_ name: String, _ label: String, _ control: VideoParamControl, min: Double? = nil, max: Double? = nil,
                          step: Double? = nil, unit: String? = nil, choices: [(String, String)] = [], choicesFrom: String? = nil,
                          bound: String? = nil) -> (String, VideoParamLabel) {
        (name, VideoParamLabel(labelText: label, control: control, min: min, max: max, step: step, unit: unit,
                               choiceList: choices.map { (value: $0.0, label: $0.1) }, choicesFrom: choicesFrom, bound: bound))
    }

    /// Every curated command by id.
    static let table: [String: VideoCommandLabel] = Dictionary(uniqueKeysWithValues: [
        c("file.newColorMatte", "Color clip", symbol: "paintpalette", icon: "Palette", [
                p("color", "Color", .swatch),
                p("seconds", "Duration", .slider, min: 0.5, max: 60.0, step: 0.5, unit: "s")
            ]),
        c("clip.audioGain", "Audio gain", symbol: "speaker.wave.2", icon: "VolumeUp", [
                p("clips", "Clips", .hidden),
                p("mode", "Mode", .menu, choices: [("set", "Set"), ("adjust", "Adjust"), ("normalizeMax", "Normalize peak"), ("normalizeAll", "Normalize all")]),
                p("db", "Gain", .slider, min: -96.0, max: 15.0, step: 0.5, unit: "dB"),
                p("relative", "Relative", .hidden)
            ]),
        c("effects.apply", "Add effect", symbol: "camera.filters", icon: "Filter", [
                p("clips", "Clips", .hidden),
                p("effect", "Effect", .menu, choicesFrom: "effects")
            ]),
        c("clip.scaleToFrameSize", "Fit to frame", symbol: "arrow.up.left.and.arrow.down.right", icon: "FitScreen", []),
        c("sequence.addEdit", "Split at playhead", symbol: "scissors", icon: "ContentCut", [
                p("time", "Time", .hidden)
            ]),
        c("edit.clear", "Delete clip", symbol: "trash", icon: "Delete", [
                p("clips", "Clips", .hidden)
            ]),
        c("masks.add", "Create mask", symbol: "circle.dashed", icon: "PanoramaFishEye", [
                p("clip", "Clip", .hidden),
                p("effect", "Effect", .hidden),
                p("shape", "Shape", .menu, choices: [("ellipse", "Ellipse"), ("polygon", "Polygon"), ("rectangle", "Rectangle"), ("bezier", "Bézier")]),
                p("path", "Path", .hidden),
                p("center", "Center", .slider, min: 0.0, step: 1.0, unit: "px", bound: "source"),
                p("size", "Size", .slider, min: 0.0, step: 1.0, unit: "px", bound: "source"),
                p("cornerRadius", "Corner radius", .hidden)
            ]),
        c("masks.set", "Mask controls", symbol: "circle.lefthalf.filled", icon: "Tonality", [
                p("clip", "Clip", .hidden),
                p("effect", "Effect", .hidden),
                p("mask", "Mask", .hidden),
                p("name", "Name", .text),
                p("inverted", "Inverted", .toggle),
                p("mode", "Mode", .menu, choices: [("none", "None"), ("add", "Add"), ("subtract", "Subtract"), ("intersect", "Intersect"), ("lighten", "Lighten"), ("darken", "Darken"), ("difference", "Difference")]),
                p("trackMethod", "Tracking", .menu, choices: [("position", "Position"), ("positionRotation", "Position and rotation"), ("positionScaleRotation", "Position, scale and rotation")]),
                p("feather", "Feather", .slider, min: 0.0, max: 500.0, step: 1.0, unit: "px"),
                p("opacity", "Opacity", .slider, min: 0.0, max: 100.0, step: 1.0, unit: "%"),
                p("expansion", "Expansion", .slider, min: -500.0, max: 500.0, step: 1.0, unit: "px"),
                p("path", "Path", .hidden),
                p("time", "Time", .hidden),
                p("merge", "Merge", .hidden)
            ]),
        c("mixer.setStrip", "Audio mixer", symbol: "slider.vertical.3", icon: "GraphicEq", [
                p("strip", "Track", .menu, choicesFrom: "mixer.strips"),
                p("name", "Name", .hidden),
                p("volumeDb", "Volume", .slider, min: -96.0, max: 15.0, step: 0.5, unit: "dB"),
                p("pan", "Pan", .slider, min: -100.0, max: 100.0, step: 1.0),
                p("muted", "Mute", .toggle),
                p("solo", "Solo", .toggle),
                p("recordArm", "Record", .hidden),
                p("soloSafe", "Solo safe", .hidden),
                p("mode", "Automation", .menu, choices: [("Off", "Off"), ("Read", "Read"), ("Latch", "Latch"), ("Touch", "Touch"), ("Write", "Write")]),
                p("output", "Output", .menu, choices: [("Mix", "Mix")], choicesFrom: "mixer.submixes"),
                p("inputMap", "Input", .hidden),
                p("channels", "Channels", .hidden)
            ]),
        c("timeline.trim", "Trim", symbol: "timeline.selection", icon: "Straighten", [
                p("clip", "Clip", .hidden),
                p("edge", "Edge", .menu, choices: [("in", "Start"), ("out", "End")]),
                p("mode", "Mode", .menu, choices: [("regular", "Trim"), ("ripple", "Ripple trim")]),
                p("delta", "Trim by", .timecode)
            ]),
        c("timeline.move", "Move", symbol: "arrow.left.arrow.right", icon: "SwapHoriz", [
                p("moves", "Start", .timecode),
                p("insert", "Insert and shift clips", .toggle),
                p("linked", "Move linked clips", .toggle),
                p("copy", "Copy", .hidden)
            ]),
        c("sequence.settings", "Project settings", symbol: "gearshape", icon: "Settings", [
                p("width", "Width", .hidden),
                p("height", "Height", .hidden),
                p("fps", "Frame rate", .hidden),
                p("name", "Name", .hidden),
                p("sampleRate", "Sample rate", .hidden),
                p("mix", "Audio channels", .hidden),
                p("dropFrame", "Drop frame", .hidden),
                p("maxRenderQuality", "Maximum render quality", .hidden),
                p("workingSpace", "Working space", .menu, choices: [("rec709", "Rec. 709 (SDR)"), ("rec2100-pq", "Rec. 2100 PQ (HDR)"), ("rec2100-hlg", "Rec. 2100 HLG (HDR)")]),
                p("wideGamut", "Wide gamut", .hidden),
                p("autoToneMap", "Auto tone map", .hidden),
                p("scaleMotion", "Scale motion", .hidden)
            ])

    ])

    /// The parameter's label and control, when `command` is curated and lists it.
    static func param(_ command: String, _ name: String) -> VideoParamLabel? { table[command]?.params[name] }
}
