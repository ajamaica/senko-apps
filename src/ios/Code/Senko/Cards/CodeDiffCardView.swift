import SwiftUI

/// A file Senko changed: its path, `+added −removed`, the changes (the first 3 open, the rest folded) and Open in Code,
/// Keep, Undo and Edit; a suggestion waiting for the person shows "Waiting for you" with Accept and Reject instead.
/// Every line is plain text (`Text(verbatim:)`): file names and code are never read as markup or links. Android twin:
/// code/senko/cards/CodeDiffCard.kt.
struct CodeDiffCardView: View {
    let card: CodeDiffCard
    let cardID: String
    let actions: CodeDiffCardActions
    /// Undo can do something: the card has changes to find, or its edit is still exactly as Senko left it.
    var undoOffered = true
    /// The row's tool-use id, which a height change is announced under (the row compares it).
    var rowID: String?
    @State private var showsAll = false

    static let openHunks = 3
    /// Lines drawn per change; the rest are counted.
    static let linesPerHunk = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let status { statusLine(status) }
            if !card.hunks.isEmpty, card.state != .undone, card.state != .rejected {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(shownHunks.enumerated()), id: \.offset) { _, hunk in CodeHunkView(hunk: hunk) }
                }
                if card.hunks.count > Self.openHunks, !showsAll {
                    CodeCardButton(action: .diffMore) { showsAll = true }
                }
            }
            buttons
        }
        .codeCardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.diff")
        .codeCardResizes(rowID ?? cardID, on: showsAll)
    }

    private var shownHunks: [CodeHunk] { showsAll ? card.hunks : Array(card.hunks.prefix(Self.openHunks)) }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "doc.text").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            Text(verbatim: CodeVisibleText.plain(card.path))
                .senkoType(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ink)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("code.card.diff.path")
            if !card.truncated || card.added + card.removed > 0 {
                CodeDiffCounts(added: card.added, removed: card.removed)
            }
        }
    }

    /// The line under the path for every state but a plain applied edit.
    private var status: (symbol: String?, text: String)? {
        if card.detailsDropped == true, card.state == .applied || card.state == .kept || card.state == .accepted {
            return ("text.badge.xmark", AppLocalized("Details of this change are no longer kept."))
        }
        switch card.state {
        case .applied: return card.truncated ? ("text.badge.xmark", AppLocalized("Too many changes to show.")) : nil
        case .kept: return ("checkmark.circle", AppLocalized("Reviewed"))
        case .undone: return ("arrow.uturn.backward.circle", AppLocalized("Undone (Senko change)"))
        case .undoRefused:
            switch card.refusal {
            case .unavailable: return ("exclamationmark.triangle", AppLocalized("The file is gone, or the project isn’t open."))
            case .failed: return ("exclamationmark.triangle", AppLocalized("The editor couldn’t make this change."))
            case .changed, nil: return ("exclamationmark.triangle", AppLocalized("The file changed where Senko edited it."))
            }
        case .pending: return (nil, AppLocalized("Waiting for you"))
        case .accepted: return ("checkmark.circle", AppLocalized("Accepted (Senko suggestion)"))
        case .rejected: return ("xmark.circle", AppLocalized("Rejected (Senko suggestion)"))
        case .outOfDate: return ("exclamationmark.triangle", AppLocalized("Out of date: the file changed where this applied."))
        }
    }

    private func statusLine(_ status: (symbol: String?, text: String)) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let symbol = status.symbol {
                Image(systemName: symbol).foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
            } else {
                SenkoMark.image(size: .small).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
            }
            Text(verbatim: status.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .senkoType(.footnote, emphasis: card.state == .pending)
        .foregroundStyle(card.state == .pending ? SenkoColor.ink : SenkoColor.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.card.diff.state")
    }

    @ViewBuilder private var buttons: some View {
        switch card.state {
        case .pending:
            CodeCardFlow {
                CodeCardButton(action: .diffAccept, primary: true) { actions.accept() }
                CodeCardButton(action: .diffReject) { actions.reject() }
                CodeCardButton(action: .diffOpen) { actions.open(false) }
            }
        case .applied, .kept, .accepted:
            CodeCardFlow {
                CodeCardButton(action: .diffOpen) { actions.open(false) }
                if card.state == .applied { CodeCardButton(action: .diffKeep) { actions.keep() } }
                if undoOffered { CodeCardButton(action: .diffUndo) { actions.undo() } }
                CodeCardButton(action: .diffEdit) { actions.open(true) }
            }
        case .undone, .undoRefused, .rejected, .outOfDate:
            CodeCardFlow {
                CodeCardButton(action: .diffOpen) { actions.open(false) }
            }
        }
    }
}

/// A diff's `+added −removed`, `+` first in every language.
struct CodeDiffCounts: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: "+\(added)").foregroundStyle(CodeDiffColors.addedText)
            Text(verbatim: "−\(removed)").foregroundStyle(CodeDiffColors.removedText)
        }
        .senkoMono(.footnote, emphasis: true)
        .codeVisibleLTR()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: AppLocalized("Lines added: \(added), removed: \(removed)")))
        .accessibilityIdentifier("code.card.diff.counts")
    }
}

/// One change: its context lines, the removed lines (−, warm) and the added ones (+, sage), each cut to one line.
struct CodeHunkView: View {
    let hunk: CodeHunk

    private struct Row: Hashable {
        enum Kind { case context, removed, added }
        let kind: Kind
        let text: String
    }

    private var rows: [Row] {
        hunk.before.map { Row(kind: .context, text: $0) } + hunk.old.map { Row(kind: .removed, text: $0) }
            + hunk.new.map { Row(kind: .added, text: $0) } + hunk.after.map { Row(kind: .context, text: $0) }
    }

    var body: some View {
        let all = rows
        let shown = all.prefix(CodeDiffCardView.linesPerHunk)
        VStack(alignment: .leading, spacing: 0) {
            // The first row shown: the context above the change.
            Text(verbatim: AppLocalized("Line \(max(0, hunk.newStart - hunk.before.count) + 1)"))
                .senkoType(.caption)
                .foregroundStyle(SenkoColor.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
            ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    Text(verbatim: row.kind == .removed ? "−" : row.kind == .added ? "+" : " ")
                        .foregroundStyle(row.kind == .removed ? CodeDiffColors.removedText
                            : row.kind == .added ? CodeDiffColors.addedText : SenkoColor.secondary)
                        .accessibilityHidden(true)
                    // Hidden characters (a word joiner, a bidi mark) show as escapes: what is reviewed is what was written.
                    Text(row.text.isEmpty ? AttributedString(" ") : CodeVisibleText.attributed(row.text))
                        .foregroundStyle(row.kind == .context ? SenkoColor.secondary : SenkoColor.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                // style: exception (Markdown and code: diff rows are file text, in a fixed-width face)
                .font(.system(.caption, design: .monospaced))
                .padding(.horizontal, 8).padding(.vertical, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(row.kind == .removed ? CodeDiffColors.removed : row.kind == .added ? CodeDiffColors.added : .clear)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: spoken(row)))
            }
            if all.count > shown.count {
                Text(verbatim: AppLocalized("More lines: \(all.count - shown.count)"))
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
            }
        }
        .padding(.bottom, 4)
        // Code reads left to right as in the editor, whatever the app's language.
        .codeVisibleLTR()
        .background(SenkoColor.paper, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.card.diff.hunk")
    }

    private func spoken(_ row: Row) -> String {
        switch row.kind {
        case .context: return row.text
        case .removed: return AppLocalized("Removed: \(row.text)")
        case .added: return AppLocalized("Added: \(row.text)")
        }
    }
}

/// The diff's colours: the suite's sage for added lines and its warm error tint for removed ones, with the marks
/// themselves (+ and −) carrying the meaning too.
enum CodeDiffColors {
    static let added = SenkoColor.sage.opacity(0.7)
    static let removed = SenkoColor.error.opacity(0.09)
    static let addedText = SenkoColor.success
    // style: exception (Markdown and code: diff colour: removed lines' marks)
    static let removedText = SenkoColor.dynamic(0xA1301F, 0xF2B8B5)
}
