import Foundation

// Adjust's inline dials and looks: pure rules (no engine, no UI). Pending values are sent to the staged preview as
// `ImagesAdjustRules.steps` and committed as one "Adjust" History step by the editor model (ImagesEditorModel+Adjust).
// Android twin: ImagesAdjust.kt (the same rules and tests, ImagesAdjustTests).

/// One dial: one parameter of one existing command (spec §4's table, in this order).
enum ImagesAdjustDial: String, CaseIterable, Sendable {
    case exposure, brightness, contrast, saturation, vibrance, sharpen

    /// The dial's range. Exposure and Sharpen are narrower than their commands' (±20, unbounded amount); the rest are
    /// the commands' own.
    var range: ClosedRange<Double> {
        switch self {
        case .exposure: -3...3
        case .brightness: -150...150
        case .contrast: -50...100
        case .saturation, .vibrance: -100...100
        case .sharpen: 0...200
        }
    }
    /// What one notch moves (values are rounded to it).
    var step: Double { self == .exposure ? 0.05 : 1 }
    /// A centre mark at the neutral 0 (Sharpen starts at 0, its left end).
    var twoSided: Bool { self != .sharpen }
    /// Notches per unit, so rounding works in whole numbers (`step` is 1 / this).
    fileprivate var perUnit: Double { self == .exposure ? 20 : 1 }
}

/// One look: a fixed recipe of existing commands. One at a time; `none` clears it.
enum ImagesAdjustLook: String, CaseIterable, Sendable {
    case none, warm, cool, mono
}

/// The pending dial values and look. Neutral is 0 for every dial and `.none` for the look.
struct ImagesAdjustValues: Equatable, Sendable {
    private var dials: [ImagesAdjustDial: Double] = [:]
    var look: ImagesAdjustLook = .none

    init() {}

    /// The setter clamps to the dial's `range` and rounds to its `step` (never a negative zero).
    subscript(dial: ImagesAdjustDial) -> Double {
        get { dials[dial] ?? 0 }
        set {
            guard newValue.isFinite else { return }
            let clamped = min(max(newValue, dial.range.lowerBound), dial.range.upperBound)
            let rounded = (clamped * dial.perUnit).rounded() / dial.perUnit + 0
            dials[dial] = rounded == 0 ? nil : rounded
        }
    }
    var isNeutral: Bool { look == .none && dials.isEmpty }
}

/// Why the dials and looks are off for the selection (the panel's line says to select a photo or pixel layer).
enum ImagesAdjustBlock: Equatable, Sendable {
    /// No layer is selected.
    case noLayer
    /// Text, shape, group, adjustment, fill or Smart Object: the commands fail on them.
    case notPixels
    /// Lock All or Lock Pixels.
    case locked
}

enum ImagesAdjustRules {
    /// The History label of the one commit (a key of ImagesHistoryLabels).
    static let historyLabel = "Adjust"

    static func lookSteps(_ look: ImagesAdjustLook) -> [ImagesCommandRequest] {
        switch look {
        case .none: []
        case .warm: [.init(id: "image.adjustments.photoFilter", params: ["filter": .string("warming85"), "density": .number(25)])]
        case .cool: [.init(id: "image.adjustments.photoFilter", params: ["filter": .string("cooling80"), "density": .number(25)])]
        case .mono: [.init(id: "image.adjustments.blackWhite")]
        }
    }

    /// The look first, then the dials in table order, skipping neutral ones. Brightness and Contrast share one step
    /// (both values sent when either is set); Sharpen 0 is no step. No other parameters are sent.
    static func steps(_ values: ImagesAdjustValues) -> [ImagesCommandRequest] {
        var steps = lookSteps(values.look)
        if values[.exposure] != 0 {
            steps.append(.init(id: "image.adjustments.exposure", params: ["exposure": .number(values[.exposure])]))
        }
        if values[.brightness] != 0 || values[.contrast] != 0 {
            steps.append(.init(id: "image.adjustments.brightnessContrast",
                               params: ["brightness": .number(values[.brightness]), "contrast": .number(values[.contrast])]))
        }
        if values[.saturation] != 0 {
            steps.append(.init(id: "image.adjustments.hueSaturation", params: ["saturation": .number(values[.saturation])]))
        }
        if values[.vibrance] != 0 {
            steps.append(.init(id: "image.adjustments.vibrance", params: ["vibrance": .number(values[.vibrance])]))
        }
        if values[.sharpen] != 0 {
            steps.append(.init(id: "filter.sharpen.unsharpMask", params: ["amount": .number(values[.sharpen])]))
        }
        return steps
    }

    /// Nil when the dials can act on the layer (an unlocked pixel layer); otherwise why not. A group's lock is not
    /// looked at (`locks` is the layer's own).
    static func blocked(kind: String?, locks: ImagesDocument.Layer.Locks?) -> ImagesAdjustBlock? {
        guard let kind else { return .noLayer }
        guard kind == "Pixel" else { return .notPixels }
        if locks?.all == true || locks?.pixels == true { return .locked }
        return nil
    }

    static func eligible(kind: String?, locks: ImagesDocument.Layer.Locks?) -> Bool { blocked(kind: kind, locks: locks) == nil }
}

/// Adjust's pending state: the values, the dial the phone's big slider drives, and the rules for Undo, Redo and the
/// commit. `take()` hands the steps over exactly once; `restore` puts them back after a failed commit.
struct ImagesAdjustSession: Equatable, Sendable {
    private(set) var values = ImagesAdjustValues()
    var active: ImagesAdjustDial = .exposure

    var isPending: Bool { !values.isNeutral }

    mutating func set(_ dial: ImagesAdjustDial, to value: Double) { values[dial] = value }
    mutating func setLook(_ look: ImagesAdjustLook) { values.look = look }
    /// Back to neutral (the active dial stays).
    mutating func reset() { values = ImagesAdjustValues() }
    /// Undo with values pending acts as Reset and leaves History alone (true). False: nothing pending, the engine undoes.
    mutating func undo() -> Bool {
        guard isPending else { return false }
        reset()
        return true
    }
    /// Redo waits until nothing is pending.
    func redoEnabled(canRedo: Bool) -> Bool { canRedo && !isPending }
    /// The steps to commit, and the session back to neutral; nil when nothing is pending.
    mutating func take() -> [ImagesCommandRequest]? {
        guard isPending else { return nil }
        let steps = ImagesAdjustRules.steps(values)
        reset()
        return steps
    }
    /// A failed commit's values come back, unless new ones were set meanwhile (those win).
    mutating func restore(_ values: ImagesAdjustValues) {
        guard !isPending else { return }
        self.values = values
    }
}

extension ImagesCommandRequest {
    /// The step as the staged preview takes it (`{id, params}`).
    var stagedStep: [String: ImagesJSON] { ["id": .string(id), "params": .object(params)] }
}
