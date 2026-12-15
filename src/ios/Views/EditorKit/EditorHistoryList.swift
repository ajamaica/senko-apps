import SwiftUI

/// One History row. `index` is what the editor's jump takes: 0 is the base (the opened image or project), k is the state
/// after `past[k - 1]`, and `past.count + j` the state after redo step j.
struct EditorHistoryRow: Identifiable, Equatable {
    enum State: Sendable { case past, current, redo }
    let index: Int
    /// The text the row shows (already localised by the caller).
    let label: String
    let state: State
    /// A step Senko took (an agent batch): the row carries the Senko mark.
    let senko: Bool
    let isBase: Bool
    var id: Int { index }

    /// The rows for a history: `past` oldest first (its last is the current step), `redo` next-redo first. `label` maps an
    /// engine label to the shown text, `senko` marks Senko's own steps; the base row shows `base` as is.
    static func rows(past: [String], redo: [String], base: String, label: (String) -> String,
                     senko: (String) -> Bool = { _ in false }) -> [EditorHistoryRow] {
        let current = past.count
        var rows = [EditorHistoryRow(index: 0, label: base, state: current == 0 ? .current : .past, senko: false, isBase: true)]
        for (offset, step) in past.enumerated() {
            let index = offset + 1
            rows.append(.init(index: index, label: label(step), state: index == current ? .current : .past, senko: senko(step), isBase: false))
        }
        for (offset, step) in redo.enumerated() {
            rows.append(.init(index: current + 1 + offset, label: label(step), state: .redo, senko: senko(step), isBase: false))
        }
        return rows
    }
}

/// History: every step, newest at the bottom. The current step takes the ember fill and outline, the undone steps below it
/// are greyed (a tap redoes up to one), a tap on an earlier step undoes back to it. The list is a plain stack: put it in a
/// ScrollView. Ids: the list is `idPrefix`, a row `idPrefix.row.<n>`.
struct EditorHistoryList: View {
    let rows: [EditorHistoryRow]
    let idPrefix: String
    let baseSymbol: String
    var enabled = true
    let onJump: (Int) -> Void

    init(rows: [EditorHistoryRow], idPrefix: String, baseSymbol: String, enabled: Bool = true, onJump: @escaping (Int) -> Void) {
        self.rows = rows
        self.idPrefix = idPrefix
        self.baseSymbol = baseSymbol
        self.enabled = enabled
        self.onJump = onJump
    }

    var body: some View {
        ScrollViewReader { proxy in
            LazyVStack(spacing: 2) {
                ForEach(rows) { row in
                    EditorHistoryRowView(row: row, id: "\(idPrefix).row.\(row.index)", baseSymbol: baseSymbol, enabled: enabled) { onJump(row.index) }
                        .id(row.index)
                }
            }
            .onAppear { scrollToCurrent(proxy) }
            .onChange(of: rows) { _, _ in scrollToCurrent(proxy) }
        }
        .accessibilityIdentifier(idPrefix)
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        guard let current = rows.first(where: { $0.state == .current }) else { return }
        proxy.scrollTo(current.index, anchor: .center)
    }
}

private struct EditorHistoryRowView: View {
    let row: EditorHistoryRow
    let id: String
    let baseSymbol: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        let current = row.state == .current
        Button(action: action) {
            HStack(spacing: SenkoSpace.s12) {
                SenkoRowGlyph(width: .large, square: true) { icon }
                Text(verbatim: row.label).senkoType(.headline, plain: !current).lineLimit(2)
                Spacer(minLength: 0)
            }
            .foregroundStyle(row.state == .redo ? SenkoColor.secondary : current ? SenkoColor.ember : SenkoColor.ink)
            .padding(.horizontal, SenkoSpace.s12)
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
            .background(current ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear,
                        in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay { if current { RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.regular) } }
            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        // The current row is where the document already is: a tap would only cost a revision, so it is a selected row, not
        // a button. Neither it nor a busy list uses `.disabled`, which would dim the rows.
        .allowsHitTesting(enabled && !current)
        .accessibilityRespondsToUserInteraction(enabled && !current)
        .accessibilityRemoveTraits(current ? .isButton : [])
        .accessibilityIdentifier(id)
        .accessibilityValue(current ? Text("Current step") : row.state == .redo ? Text("Undone") : Text(verbatim: ""))
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        if row.senko {
            SenkoMark.image(size: .control).foregroundStyle(row.state == .redo ? SenkoColor.secondary : SenkoColor.ember)
                .accessibilityHidden(true)
        } else {
            if row.isBase {
                Image(systemName: baseSymbol).senkoIcon(SenkoIconSize.control).accessibilityHidden(true)
            } else {
                // A step: a 6 pt dot.
                Circle().frame(width: SenkoSpace.s6, height: SenkoSpace.s6).accessibilityHidden(true)
            }
        }
    }
}

/// The phone's History sheet: the list over a medium/large sheet, the canvas live behind it up through medium; the list
/// keeps the bottom safe inset, so its last row scrolls clear of the home indicator. `cap`: one height instead (an
/// editor's tabletop flat half), the canvas live behind it. The Done button is `<idPrefix>.done`. Android twin:
/// EditorHistorySheet.
struct EditorHistorySheet: View {
    let rows: [EditorHistoryRow]
    let idPrefix: String
    let baseSymbol: String
    var enabled = true
    var cap: CGFloat?
    let onJump: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    init(rows: [EditorHistoryRow], idPrefix: String, baseSymbol: String, enabled: Bool = true, cap: CGFloat? = nil,
         onJump: @escaping (Int) -> Void) {
        self.rows = rows
        self.idPrefix = idPrefix
        self.baseSymbol = baseSymbol
        self.enabled = enabled
        self.cap = cap
        self.onJump = onJump
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                EditorHistoryList(rows: rows, idPrefix: idPrefix, baseSymbol: baseSymbol, enabled: enabled, onJump: onJump)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .background(SenkoColor.paper)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Label("Done", systemImage: "checkmark") }
                        .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("\(idPrefix).done")
                }
            }
        }
        .presentationDetents(cap.map { [.height($0)] } ?? [.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: cap.map { .height($0) } ?? .medium))
        .tint(SenkoColor.ember)
    }
}
