import Combine
import Foundation

/// The chip above the panel's composer: what the next message is about ("Slide 3", "Cells B2:D9").
struct EditorPanelChip: Equatable {
    var label: String
}

/// One empty-state row of the panel (an icon and a label): a tap sends `prompt` as the user's message, or, when
/// `sends` is false (it needs more from the user, as Find's search term), puts it in the composer to finish. Both are in
/// the app's language; the editor offers only the ones that fit what is on screen.
struct EditorPanelSuggestion: Identifiable, Equatable {
    let id: String
    let label: LocalizedStringResource
    let symbol: String
    let prompt: String
    var sends = true
}

/// The "Updated by Senko" row's Undo.
enum EditorPanelUndo: Equatable {
    /// No Senko change to show: the row is hidden.
    case none
    /// The latest Senko change can be undone.
    case available
    /// The row shows, Undo is off, and this is why.
    case unavailable(String)
}

/// What the editor tells the Ask Senko chat panel, next to its `ChatEditorHost`. The editor owns it and the panel reads
/// it; the scripted host and the debug playground drive it too. Phase 3 editors set `senkoEditing` at their first change,
/// which is also where the editing lock starts. Android twin: EditorPanelState.kt.
@MainActor
final class EditorPanelState: ObservableObject {
    /// "Editing Slide 3 of Q3 review": the line under the panel's title.
    @Published var contextLine: String
    @Published var chip: EditorPanelChip?
    /// Senko is changing the document now: the panel collapses (once per message).
    @Published var senkoEditing: Bool
    @Published var undo: EditorPanelUndo
    /// A line under "Updated by Senko" while it shows (Code: "Changes made by commands stay"). Nil, the default: none.
    @Published var updatedNote: String?
    /// Shown while the chat has no messages yet (spec 2026-11-25 §4.5).
    @Published var suggestions: [EditorPanelSuggestion] = []
    /// The chip's ✕ was tapped.
    var onRemoveChip: () -> Void
    /// "Undo" was tapped.
    var onUndo: () -> Void

    init(
        contextLine: String = "",
        chip: EditorPanelChip? = nil,
        senkoEditing: Bool = false,
        undo: EditorPanelUndo = .none,
        onRemoveChip: @escaping () -> Void = {},
        onUndo: @escaping () -> Void = {}
    ) {
        self.contextLine = contextLine
        self.chip = chip
        self.senkoEditing = senkoEditing
        self.undo = undo
        self.onRemoveChip = onRemoveChip
        self.onUndo = onUndo
    }
}
