import SwiftUI

/// The curated, photographer-facing names for the Adjust and Effects commands, and the ranges their
/// sliders cover. The table (`ImagesCommandLabelTable`) mirrors src/shared/images/ui/command-labels.json,
/// which Android reads the same way; ImagesChromeTests keeps both equal to the JSON. Titles and labels are
/// English source strings: the views look them up in Localizable.xcstrings. A command that is not in the
/// table (the More list) keeps the engine's label and generated parameter names.
struct ImagesCommandLabels: Sendable {
    struct Param: Equatable, Sendable {
        let label: String
        var min: Double?
        var max: Double?
        var step: Double?
        var unit: String?
        init(label: String, min: Double? = nil, max: Double? = nil, step: Double? = nil, unit: String? = nil) {
            self.label = label; self.min = min; self.max = max; self.step = step; self.unit = unit
        }
    }
    struct Entry: Equatable, Sendable {
        let title: String
        var params: [String: Param] = [:]
    }

    let commands: [String: Entry]
    static let shared = ImagesCommandLabels(commands: ImagesCommandLabelTable.all)

    func isCurated(_ command: String) -> Bool { commands[command] != nil }

    /// The curated title, or the engine's label without its trailing ellipsis.
    func title(for command: ImagesRegisteredCommand) -> String { commands[command.id]?.title ?? command.title }

    /// Whether the search text finds a command: the title as displayed (localized), the English title, the
    /// engine's label or its id, ignoring case. `localize` is injectable so tests need no catalog.
    func matches(_ command: ImagesRegisteredCommand, query: String,
                 localize: (String) -> String = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }) -> Bool {
        guard !query.isEmpty else { return true }
        var haystack = [command.label, command.id]
        if let curated = commands[command.id]?.title { haystack += [curated, localize(curated)] }
        return haystack.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    /// Parameter labels whose plain word means something else in the app-wide catalog ("Light" is the theme,
    /// "Highlight" a verb, "Temperature" the weather): the views look these up under a context key whose
    /// English value is the word itself. The JSON and the table keep the plain label.
    static let contextKeys = ["Light": "Light (light source)", "Temperature": "Temperature (color)",
                              "Highlight": "Highlight (tonal range)", "Fit": "Fit (zoom to fit)"]
    static func catalogKey(_ label: String) -> String { contextKeys[label] ?? label }

    func hasLabel(command: String, param: String) -> Bool { commands[command]?.params[param] != nil }

    /// The curated parameter label, or the generated one ("maxSize" reads "Max Size").
    func label(command: String, param: String) -> String {
        commands[command]?.params[param]?.label ?? ImagesParameter.generatedLabel(param)
    }

    /// The slider range and step for a parameter, only where the table gives one.
    func range(command: String, param: String) -> (ClosedRange<Double>, Double)? {
        guard let spec = commands[command]?.params[param], let min = spec.min, let max = spec.max, min < max else { return nil }
        return (min...max, spec.step ?? (max - min) / 100)
    }

    func unit(command: String, param: String) -> String? { commands[command]?.params[param]?.unit }

    /// A title for display: localized when curated, the engine's own text otherwise.
    func titleText(for command: ImagesRegisteredCommand) -> Text { Text(titleKey(for: command)) }

    /// `titleText`'s key, for a panel's header. The engine's own text is an argument, so it is shown as written.
    func titleKey(for command: ImagesRegisteredCommand) -> LocalizedStringKey {
        isCurated(command.id) ? LocalizedStringKey(title(for: command)) : "\(command.title)"
    }
}

enum ImagesParameterControl: Equatable {
    case slider(ClosedRange<Double>, step: Double, unit: String)
    case toggle
    case choice([String])
    case number
    case text
    /// Structured values (curves, arrays, objects) live in a collapsed Advanced section.
    case advanced
}

extension ImagesParameter {
    static func generatedLabel(_ id: String) -> String {
        id.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).capitalized
    }

    /// The engine's default for a ranged number ("0..10=2" is 2); nil when the signature has none.
    var defaultNumber: Double? {
        guard let equals = descriptor.firstIndex(of: "="), descriptor.contains(".."),
              descriptor[..<equals].range(of: #"^-?\d+(\.\d+)?\.\.-?\d+(\.\d+)?$"#, options: .regularExpression) != nil
        else { return nil }
        return Double(descriptor[descriptor.index(after: equals)...].trimmingCharacters(in: .whitespaces))
    }

    /// A boolean's engine default ("bool=true"); false when the signature gives none.
    var defaultBool: Bool { descriptor.hasPrefix("bool") && descriptor.hasSuffix("=true") }

    /// The control a parameter gets: a slider only where the curated table gives it a range.
    static func control(for field: ImagesParameter, command: String, labels: ImagesCommandLabels = .shared) -> ImagesParameterControl {
        if field.structured { return .advanced }
        if field.boolean { return .toggle }
        if !field.options.isEmpty { return .choice(field.options) }
        if field.numeric {
            if let (range, step) = labels.range(command: command, param: field.id) {
                return .slider(range, step: step, unit: labels.unit(command: command, param: field.id) ?? "")
            }
            return .number
        }
        return .text
    }

    /// The slider's start: the stored value, else the engine default, else the range's nearest point to zero.
    static func sliderStart(stored: String?, field: ImagesParameter, range: ClosedRange<Double>) -> Double {
        if let stored, let value = Double(stored.trimmingCharacters(in: .whitespaces)) { return min(max(value, range.lowerBound), range.upperBound) }
        return min(max(field.defaultNumber ?? 0, range.lowerBound), range.upperBound)
    }

    /// A slider value as the text the parameter parser reads ("12", "0.25").
    static func sliderText(_ value: Double) -> String {
        let rounded = (value * 10_000).rounded() / 10_000
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    static func sliderValueText(_ value: Double, unit: String) -> String {
        let text = sliderText(value)
        return unit.isEmpty ? text : unit == "px" ? "\(text) px" : text + unit
    }
}
