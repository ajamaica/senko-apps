import SwiftUI

/// History's step labels: FilmCraft's undo label ("Add Edit", "Apply Cross Dissolve") → the text the row shows, in the
/// editor's words and the app's language. A literal label is looked up in `VideoHistoryLabelTable` (mirroring
/// src/shared/videos/ui/history-labels.json); a formatted one by its prefix, whose format takes the rest of the label;
/// anything else shows verbatim.
enum VideoHistoryLabels {
    /// A formatted label: `prefix` and the argument after it. `effect`: the argument is an effect id or name, shown as
    /// the app names that effect (`videoEffectText`) when it is one; otherwise (a file, a generator) it shows as is.
    struct Pattern: Equatable, Sendable {
        let prefix: String
        let format: String
        let effect: Bool
    }

    /// The row text for `engineLabel`. `effects`: the project's effect ids → names (an id resolves to its name first).
    /// `bundle`: a test seam.
    static func display(_ engineLabel: String, effects: [String: String] = [:], bundle: Bundle = AppBundle.current) -> String {
        if let english = VideoHistoryLabelTable.labels[engineLabel] {
            return bundle.localizedString(forKey: videoHistoryContextKeys[english] ?? videoContextKeys[english] ?? english,
                                          value: english, table: nil)
        }
        for pattern in VideoHistoryLabelTable.patterns where engineLabel.hasPrefix(pattern.prefix) {
            let argument = String(engineLabel.dropFirst(pattern.prefix.count))
            guard !argument.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let shown = pattern.effect ? effectName(argument, effects: effects, bundle: bundle) ?? argument : argument
            let format = bundle.localizedString(forKey: pattern.format, value: pattern.format, table: nil)
            return String(format: format, shown)
        }
        return engineLabel
    }

    /// `argument` as the app shows that effect, or nil when it is no effect: an id of the project's effect list (the
    /// engine's catalog), one of its names, or a name the effect catalog translates. Any other snake_case word ("my_preset")
    /// is no effect and shows as is.
    private static func effectName(_ argument: String, effects: [String: String], bundle: Bundle) -> String? {
        if let name = effects[argument], !name.isEmpty { return videoEffectText(name, .name, bundle: bundle) }
        if effects.values.contains(argument) { return videoEffectText(argument, .name, bundle: bundle) }
        let key = videoEffectKey(videoTitle(argument), .name)
        let missing = "\u{1}"
        guard !key.isEmpty, bundle.localizedString(forKey: key, value: missing, table: nil) != missing else { return nil }
        return videoEffectText(argument, .name, bundle: bundle)
    }
}

/// History rows are edits: a display string whose app-wide word means something else takes its own key ("Link" is a web
/// link, "Group" a noun, "Slide" the transition folder, "Extract" an effect), looked up before `videoContextKeys`.
/// Mirrored by office_strings.py's VIDEOS_HISTORY_CONTEXT_KEYS (test_office_strings.py compares them).
let videoHistoryContextKeys: [String: String] = [
    "Slide": "Slide (edit)",
    "Extract": "Extract (edit)",
    "Link": "Link (clips)",
    "Group": "Group (clips)",
]

/// The phone's History sheet (Project menu › History, compact, landscape and tabletop): the shared list over a medium/large sheet
/// (tabletop: the flat half's one height), the editor live behind it. Ids `videos.history`, rows `videos.history.row.<n>`, Done `videos.history.done`.
struct VideoHistorySheet: View {
    let model: VideosModel
    /// Tabletop: the flat half's height (`VideosLayout.tabletopSheetHeight`), so the sheet never covers the preview.
    var cap: CGFloat?

    var body: some View {
        EditorHistorySheet(rows: model.historyRows, idPrefix: "videos.history", baseSymbol: "film", enabled: !model.historyLocked, cap: cap) { index in
            model.jumpHistory(to: index)
        }
        #if DEBUG
        // `-videosUITestTimelineProbe YES`: the sheet's frame, for the tabletop test (its top against the crease).
        .background {
            if VideoTimelineStateProbe.enabled {
                SenkoColor.ink.opacity(0.01).ignoresSafeArea().accessibilityElement()
                    .accessibilityLabel(Text(verbatim: "History sheet")).accessibilityIdentifier("videos.debug.historySheet")
            }
        }
        #endif
    }
}
