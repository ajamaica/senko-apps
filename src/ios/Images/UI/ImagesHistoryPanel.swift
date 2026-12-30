import SwiftUI

/// The History panel's step labels: the engine's label (Photoshop's words, "Brightness/Contrast") → the title the row
/// shows ("Brightness and contrast", a catalog key) and whether the step is Senko's (an agent batch, "Senko Edit").
/// The table is `all` (ImagesHistoryLabelTable.swift, mirroring src/shared/images/ui/history-labels.json).
enum ImagesHistoryLabels {
    struct Entry: Equatable, Sendable {
        let title: String
        var senko = false
    }
    /// The rows for a document's `history` (oldest first, the current step last) and `redoHistory` (next redo first).
    static func rows(history: [String], redo: [String]) -> [ImagesHistoryRow] {
        let current = history.count - 1
        return history.enumerated().map { .init(index: $0.offset, label: $0.element, state: $0.offset == current ? .current : .past) }
            + redo.enumerated().map { .init(index: history.count + $0.offset, label: $0.element, state: .redo) }
    }
}

/// One History row: `index` is what `senko.history.jump` takes (0 is the opened image).
struct ImagesHistoryRow: Identifiable, Equatable, Sendable {
    enum State: Sendable { case past, current, redo }
    let index: Int
    /// The engine's label, shown verbatim when the table has no title for it.
    let label: String
    let state: State
    var id: String { "images.history.row.\(index)" }
    /// The catalog key of the row's title; nil for a label the table does not know.
    var title: String? { ImagesHistoryLabels.all[label]?.title }
    var senko: Bool { ImagesHistoryLabels.all[label]?.senko ?? false }
}

/// History: every step of the image, newest at the bottom: the shared EditorHistoryList over Photos' rows (ids
/// `images.history`, `images.history.row.<n>`). The phone shows it as a sheet (Project menu › History); wide layouts as a tab.
struct ImagesHistoryPanel: View {
    let model: ImagesEditorModel

    var body: some View {
        EditorHistoryList(rows: model.historyRows.map(\.editorRow), idPrefix: "images.history", baseSymbol: "photo",
                          enabled: !model.busy && !model.formChangeWaits) { index in
            Task { await model.jumpHistory(to: index) }
        }
    }
}

extension ImagesHistoryRow {
    /// The kit's row: the title localised (a label the table does not know shows verbatim); row 0 is the opened image.
    var editorRow: EditorHistoryRow {
        .init(index: index, label: title.map { String(localized: String.LocalizationValue($0)) } ?? label, state: editorState,
              senko: senko, isBase: index == 0)
    }
    private var editorState: EditorHistoryRow.State {
        switch state { case .past: .past; case .current: .current; case .redo: .redo }
    }
}

/// The phone's History sheet (Project menu › History): the panel over a half-height sheet, the canvas live behind it.
struct ImagesHistorySheet: View {
    let model: ImagesEditorModel

    var body: some View {
        EditorHistorySheet(rows: model.historyRows.map(\.editorRow), idPrefix: "images.history", baseSymbol: "photo",
                           enabled: !model.busy && !model.formChangeWaits) { index in
            Task { await model.jumpHistory(to: index) }
        }
    }
}
