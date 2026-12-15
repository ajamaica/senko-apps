import SwiftUI

/// The gate in front of a language server's edit (a rename, a code action's edit): Apply acts only on a preview the
/// person has had in front of them — the list's end on screen, nothing left unlisted, at least one second since the
/// content last changed — and only once (single shot, single flight). It passes only the preview's handle; every
/// refusal comes back as `CodeEditRefusal` and is said plainly. A new preview (after Try again) is a new version: read
/// again, re-armed, with a "this changed" notice. Android twin: code/ui/CodeEditPreview.kt `CodeEditPreviewGate`.
@MainActor @Observable
final class CodeEditPreviewGate {
    enum Phase: Equatable {
        case empty
        case ready(CodeEditPreview)
        case applying
        case applied
        case refused(CodeEditRefusal)
    }

    private(set) var phase: Phase = .empty
    /// Bumped each time what the sheet shows changes.
    private(set) var version = 0
    /// The list's end has been on screen for this version.
    private(set) var seenEnd = false
    /// The content changed since an earlier version was shown ("review it again").
    private(set) var changed = false
    /// A preview was shown before (a new one is a change).
    @ObservationIgnored private var shownBefore = false

    @ObservationIgnored private var laid: (version: Int, at: Duration)?
    /// The handle this gate already applied (or tried to): never twice.
    @ObservationIgnored private var used: Set<String> = []
    @ObservationIgnored private var endVisible = false
    @ObservationIgnored private(set) var monotonic: () -> Duration = { ContinuousClock.now - CodeEditPreviewGate.base }
    @ObservationIgnored private(set) var armDelay: Duration = CodeActionCards.armDelay
    private static let base = ContinuousClock.now

    #if DEBUG
    func useClockForTests(_ clock: @escaping () -> Duration, armDelay: Duration? = nil) {
        monotonic = clock
        if let armDelay { self.armDelay = armDelay }
    }
    #endif

    var preview: CodeEditPreview? {
        if case .ready(let preview) = phase { return preview }
        return nil
    }

    /// What the sheet draws for the shown preview: prepared once, off the main thread (`CodeEditPreviewDisplay`).
    private(set) var display: CodeEditPreviewDisplay?

    /// A preview to show: its display text prepared off the main thread first, then shown as a new version. False when
    /// the gate moved on meanwhile (cleared, refused, another preview): nothing is shown.
    @discardableResult
    func show(_ preview: CodeEditPreview) async -> Bool {
        let before = version
        guard case .success(let display) = await CodeLanguageService.offMain({ CodeEditPreviewDisplay(preview) }),
              version == before else { return false }
        show(preview, display: display)
        return true
    }

    /// A preview with its prepared display (a new version: read again, re-armed).
    func show(_ preview: CodeEditPreview, display: CodeEditPreviewDisplay) {
        self.display = display
        changed = shownBefore
        shownBefore = true
        version += 1
        // Only what is on screen from here on counts: the end marker is made anew for each version and reports itself.
        seenEnd = false
        endVisible = false
        laid = nil
        phase = .ready(preview)
    }

    /// The sheet showed something else in the gate's place (a refusal): the next preview is a change.
    func shownOther() { shownBefore = true }

    /// A refusal (from the preview or the apply).
    func refuse(_ refusal: CodeEditRefusal) {
        display = nil
        version += 1
        seenEnd = false
        laid = nil
        phase = .refused(refusal)
    }

    /// The preview went away (a new request is being made).
    func clear() {
        display = nil
        version += 1
        seenEnd = false
        laid = nil
        phase = .empty
    }

    /// The sheet laid `version` out (its first report starts the one-second wait).
    func laidOut(version: Int) {
        if laid?.version == version { return }
        laid = (version, monotonic())
    }

    func armed(version: Int) -> Bool {
        guard let laid, laid.version == version else { return false }
        return monotonic() - laid.at >= armDelay
    }

    /// The marker after the last change came on screen (or went): seen once on screen while `version` shows.
    func endVisibility(_ visible: Bool, version: Int) {
        endVisible = visible
        guard visible, version == self.version, case .ready = phase, !seenEnd else { return }
        seenEnd = true
    }

    /// Why Apply is off, if it is (shown under the list).
    enum Hold: Equatable { case unlisted(Int), readToEnd, wait, none }

    func hold(version: Int) -> Hold {
        guard let preview, version == self.version else { return .none }
        if !preview.listedWhole { return .unlisted(max(preview.unlisted, 1)) }
        if !seenEnd { return .readToEnd }
        if !armed(version: version) { return .wait }
        return .none
    }

    /// Apply would act for `version` now.
    func canApply(version: Int) -> Bool {
        guard let preview, version == self.version else { return false }
        return preview.listedWhole && seenEnd && armed(version: version) && !used.contains(preview.preview)
    }

    /// The person's tap on Apply: once, by the preview's handle only. True when the edit was applied.
    @discardableResult
    func apply(version: Int, using apply: (String) async -> Result<CodeApplyAnswer, CodeEditRefusal>) async -> Bool {
        guard canApply(version: version), let preview else { return false }
        used.insert(preview.preview)
        phase = .applying
        switch await apply(preview.preview) {
        case .success:
            phase = .applied
            return true
        case .failure(let refusal):
            if refusal == .closed { phase = .empty } else { refuse(refusal) }
            return false
        }
    }
}

/// A preview's display, prepared once off the main thread: one row per line of the sheet (each file's header, each
/// change's place, each side's title and its text in pieces of `chunkLines` lines, already escaped with
/// `CodeVisibleText.plain`). Joined, a side's pieces are exactly its escaped text: never cut. Android twin:
/// code/ui/CodeEditPreview.kt `CodeEditPreviewDisplay`.
struct CodeEditPreviewDisplay: Equatable, Sendable {
    enum Row: Equatable, Sendable {
        case file(index: Int, op: CodeEditPreview.File.Op, path: String, newPath: String?, open: Bool, edits: Int)
        case place(file: Int, change: Int, line: Int, col: Int)
        case side(file: Int, change: Int, removed: Bool, empty: Bool)
        case text(file: Int, change: Int, removed: Bool, piece: Int, shown: String)
        case more(file: Int)
        case gap
    }

    struct Item: Identifiable, Equatable, Sendable {
        let id: Int
        let row: Row
    }

    /// Lines per drawn piece of a side.
    static let chunkLines = 40
    /// Characters per drawn piece at most (a very long line is cut too; it is drawn wrapped anyway).
    static let chunkCharacters = 2_000

    let items: [Item]

    init(_ preview: CodeEditPreview) {
        var rows: [Row] = []
        for (index, file) in preview.files.enumerated() {
            rows.append(.file(index: index, op: file.op, path: CodeVisibleText.plain(file.path),
                              newPath: file.newPath.map(CodeVisibleText.plain), open: file.open, edits: file.edits))
            for (number, change) in file.changes.enumerated() {
                rows.append(.place(file: index, change: number, line: Int(change.start.line) + 1, col: Int(change.start.col) + 1))
                for (removed, text) in [(true, change.old), (false, change.new)] {
                    rows.append(.side(file: index, change: number, removed: removed, empty: text.isEmpty))
                    for (piece, part) in Self.pieces(text).enumerated() where !text.isEmpty {
                        rows.append(.text(file: index, change: number, removed: removed, piece: piece, shown: CodeVisibleText.plain(part)))
                    }
                }
            }
            if file.more { rows.append(.more(file: index)) }
            rows.append(.gap)
        }
        items = rows.enumerated().map { Item(id: $0.offset, row: $0.element) }
    }

    /// `text` in pieces of at most `chunkLines` lines and `chunkCharacters` characters; joined back they are `text`
    /// exactly (a piece ends at a line break, or mid-line where a very long line is cut; never inside a character).
    static func pieces(_ text: String) -> [String] {
        var out: [String] = [], current = "", lines = 0, characters = 0
        for character in text {
            current.append(character)
            characters += 1
            if character.isNewline { lines += 1 }
            if lines == chunkLines || characters == chunkCharacters {
                out.append(current)
                current = ""
                lines = 0
                characters = 0
            }
        }
        if !current.isEmpty || out.isEmpty { out.append(current) }
        return out
    }
}

/// A preview as the person reads it: the totals, every file (a create and a rename named with both paths), every
/// listed change's old and new text whole in the exact-text view (hidden and bidi characters shown, never interpreted,
/// long ones in pieces that scroll with the sheet), the end marker the gate waits for, and why Apply is off. The rows are
/// drawn lazily from the gate's prepared display, so a 2,000-change preview opens at once; the end marker is the
/// list's last row, so it reports only once the person has scrolled to it. `code.edit`.
struct CodeEditPreviewView: View {
    let gate: CodeEditPreviewGate
    let preview: CodeEditPreview
    /// Bumped when the wait after layout ends, so the hold line is drawn again.
    @State private var armTick = 0

    var body: some View {
        let version = gate.version
        VStack(alignment: .leading, spacing: 12) {
            if gate.changed {
                Label { Text("This changed — review it again.").fixedSize(horizontal: false, vertical: true) }
                    icon: { Image(systemName: "exclamationmark.arrow.triangle.2.circlepath") }
                    .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(SenkoColor.ember.opacity(0.12), in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                    .accessibilityIdentifier("code.edit.changed")
            }
            totals
            if !preview.listedWhole {
                Label {
                    Text(verbatim: AppLocalized("This change is too large to review here: \(max(preview.unlisted, 1)) changes aren’t listed. Code applies only what you can see in full, so do it in smaller parts."))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(SenkoColor.ember) }
                    .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                    .accessibilityIdentifier("code.edit.unlisted")
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(gate.display?.items ?? []) { item in
                    CodeEditPreviewRow(row: item.row)
                }
                // The list's last row: on screen only once the person has scrolled to it.
                CodeEditEndMarker { gate.endVisibility($0, version: version) }
                    .id(version)
                    .accessibilityIdentifier("code.edit.end")
            }
            holdLine(version: version)
        }
        .task(id: version) {
            guard gate.preview != nil else { return }
            gate.laidOut(version: version)
            try? await Task.sleep(for: gate.armDelay + .milliseconds(50))
            armTick += 1
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.edit")
    }

    private var totals: some View {
        HStack(spacing: 14) {
            Label(AppLocalized("Files: \(preview.fileCount)"), systemImage: "doc.on.doc")
            Label(AppLocalized("Changes: \(preview.editCount)"), systemImage: "pencil.line")
        }
        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.edit.totals")
    }

    @ViewBuilder private func holdLine(version: Int) -> some View {
        let _ = armTick
        switch gate.hold(version: version) {
        case .readToEnd:
            Label(AppLocalized("Scroll to read all of it."), systemImage: "arrow.down")
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                .accessibilityIdentifier("code.edit.more")
        case .unlisted, .wait, .none:
            EmptyView()
        }
    }
}

/// One row of a preview: a file's header (what happens to it, where, its count), a change's place, a side's title or a
/// piece of its text (already escaped: drawn as is).
struct CodeEditPreviewRow: View {
    let row: CodeEditPreviewDisplay.Row

    var body: some View {
        switch row {
        case .file(let index, let op, let path, let newPath, let open, let edits):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: Self.symbol(op)).mirroredInRightToLeft(op == .rename).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(verbatim: Self.title(op)).senkoType(.footnote, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                    Spacer(minLength: 4)
                    Text(verbatim: AppLocalized("Changes: \(edits)")).senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary)
                }
                CodeExactText(shown: path, textStyle: .footnote, accessibilityID: "code.edit.file.\(index).path")
                if op == .rename, let newPath {
                    Label(AppLocalized("New name"), systemImage: "arrow.down").senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary)
                    CodeExactText(shown: newPath, textStyle: .footnote, accessibilityID: "code.edit.file.\(index).newPath")
                }
                Text(verbatim: open ? AppLocalized("Open in Code: changed in the editor, unsaved, one undo step.")
                     : AppLocalized("Not open: written to the file."))
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
            .padding(.top, index == 0 ? 0 : 4)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("code.edit.file.\(index)")
        case .place(_, _, let line, let col):
            Text(verbatim: AppLocalized("Ln \(line), Col \(col)"))
                .senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
                .padding(.horizontal, 18).padding(.top, 8)
        case .side(let file, let change, let removed, let empty):
            VStack(alignment: .leading, spacing: 2) {
                Label(removed ? AppLocalized("Removed") : AppLocalized("Added"), systemImage: removed ? "minus" : "plus")
                    .senkoType(.micro).foregroundStyle(SenkoColor.secondary)
                if empty {
                    Text(verbatim: AppLocalized("(nothing)")).senkoType(.caption).italic()
                        .foregroundStyle(SenkoColor.secondary)
                        .accessibilityIdentifier("code.edit.file.\(file).change.\(change).\(removed ? "old" : "new")")
                }
            }
            .padding(.horizontal, 18).padding(.top, 4)
        case .text(let file, let change, let removed, let piece, let shown):
            let side = "code.edit.file.\(file).change.\(change).\(removed ? "old" : "new")"
            CodeExactText(shown: shown, textStyle: .footnote, accessibilityID: piece == 0 ? side : "\(side).\(piece)")
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .codeVisibleLTR()
        case .more:
            Text(verbatim: AppLocalized("More changes than shown."))
                .senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ember)
                .padding(.horizontal, 18).padding(.top, 6)
        case .gap:
            Color.clear.frame(height: 10)
        }
    }

    static func symbol(_ op: CodeEditPreview.File.Op) -> String {
        switch op {
        case .edit: "doc.text"
        case .create: "doc.badge.plus"
        case .rename: "arrow.right.doc.on.clipboard" // direction: absolute (mirrored by mirroredInRightToLeft at the file row)
        }
    }

    static func title(_ op: CodeEditPreview.File.Op) -> String {
        switch op {
        case .edit: AppLocalized("Edited")
        case .create: AppLocalized("New file")
        case .rename: AppLocalized("Renamed")
        }
    }
}

/// A button of the edit sheets: icon and label always (no text-only button), the compact Style action as the cards'.
// style: exception (Style composition: one SenkoActionButtonStyle action; draws no control look of its own)
struct CodeEditButton: View {
    let title: String
    let symbol: String
    let id: String
    var primary = false
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Label { Text(verbatim: title).lineLimit(1) } icon: { Image(systemName: symbol) }
        }
        .buttonStyle(.senko(primary ? .primary : .secondary, size: .compact, fullWidth: false))
        .accessibilityIdentifier(id)
    }
}

/// A refusal said plainly, with its code in the test id (`code.edit.refused.<code>`).
struct CodeEditRefusalView: View {
    let message: String
    let code: String

    var body: some View {
        Label {
            Text(verbatim: message).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: code == "applyIncomplete" ? "exclamationmark.octagon" : "exclamationmark.triangle")
                .foregroundStyle(SenkoColor.ember)
        }
        .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(SenkoColor.ember.opacity(SenkoOpacity.bannerTint), in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("code.edit.refused.\(code)")
    }
}

/// The preview list's end marker: reports when it comes on or goes off the screen (`CodeServerSeenMarker`).
struct CodeEditEndMarker: View {
    let visible: (Bool) -> Void

    var body: some View {
        CodeServerSeenMarker(visible: visible)
    }
}
