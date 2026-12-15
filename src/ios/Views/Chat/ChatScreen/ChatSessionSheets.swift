import SwiftUI
import UIKit

// Sheets the chat screen presents that are its own: moving a draft to
// another chat, token usage, the compact summary, the provider-import prompt
// and the attachment source picker.

// MARK: - Move draft to another chat

struct MoveToSessionSheet: View {
    let currentSessionId: String?
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sessions: [ChatSession] = []
    @State private var query = ""
    /// Ids matching the search; nil while not searching.
    @State private var matches: Set<String>?
    @State private var searchTask: Task<Void, Never>?

    /// ContentView's prefix for a chat that doesn't exist yet.
    private static let newSessionPrefix = "__new__"

    private var searching: Bool { !query.isEmpty }

    private var listed: [ChatSession] {
        let others = sessions.filter { $0.id != currentSessionId }
        guard let matches else { return others }
        return others.filter { matches.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !searching {
                    Button {
                        let id = "\(Self.newSessionPrefix)\(UUID().uuidString)"
                        dismiss()
                        onSelect(id)
                    } label: {
                        Label(AppLocalized("New Chat"), systemImage: "plus.bubble")
                    }
                }
                Section(searching ? AppLocalized("Results") : AppLocalized("Recent")) {
                    ForEach(listed) { session in
                        Button {
                            dismiss()
                            onSelect(session.id)
                        } label: {
                            row(session)
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: AppLocalized("Search chats..."))
            .onChange(of: query) { _ in scheduleSearch() }
            .navigationTitle(AppLocalized("Move to…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalized("Cancel")) { dismiss() }
                }
            }
        }
        .task { sessions = ChatStore.shared.listSessions() }
    }

    private func row(_ session: ChatSession) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                highlighted(session.title ?? AppLocalized("New Chat"), font: SenkoType.headline.font(),
                            color: SenkoColor.ink)
                    .lineLimit(1)
                highlighted(session.lastMessage ?? AppLocalized("No messages yet"), font: SenkoType.body.font(),
                            color: SenkoColor.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 1)
            Text(SessionAge.label(for: session.updatedAt, now: Date(), calendar: .current))
                .senkoType(.footnote)
                .foregroundStyle(SenkoColor.secondary)
        }
    }

    /// Searches 300 ms after the last keystroke; an empty query shows all.
    private func scheduleSearch() {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            matches = nil
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await ChatStore.shared.searchSessions(query: trimmed)
            if !Task.isCancelled { matches = Set(found.map(\.session.id)) }
        }
    }

    @ViewBuilder
    private func highlighted(_ text: String, font: Font, color: Color) -> some View {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        Group {
            if searching, !trimmed.isEmpty, text.range(of: trimmed, options: .caseInsensitive) != nil {
                SearchHighlight.text(text, query: trimmed, font: font, color: color)
            } else {
                Text(text).font(font).foregroundStyle(color)
            }
        }
        // A chat's title and last message sit on their own text's start edge.
        .frame(maxWidth: .infinity, alignment: .leading)
        .readsInOwnDirection(text)
    }
}

/// Bold, ember matches of a search in a line of text.
enum SearchHighlight {
    /// The (case-insensitive) occurrences of `query` in `text`, in order.
    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        let folded = text.lowercased()
        let needle = query.lowercased()
        var found: [Range<String.Index>] = []
        var from = text.startIndex
        while from < text.endIndex, let hit = folded.range(of: needle, range: from..<folded.endIndex) {
            found.append(hit)
            from = hit.upperBound
        }
        return found
    }

    static func text(_ text: String, query: String, font: Font, color: Color) -> Text {
        var result = Text("")
        var cursor = text.startIndex
        for hit in ranges(of: query, in: text) {
            if cursor < hit.lowerBound {
                result = result + Text(text[cursor..<hit.lowerBound]).font(font).foregroundColor(color)
            }
            // Bold, as before: a match inside running text must outweigh its line, and the titles are already medium
            // (a role's emphasis form would not set the match apart there).
            result = result + Text(text[hit]).font(font).foregroundColor(SenkoColor.ember).bold()
            cursor = hit.upperBound
        }
        if cursor < text.endIndex {
            result = result + Text(text[cursor..<text.endIndex]).font(font).foregroundColor(color)
        }
        return result
    }
}

/// "Just now", "5 min ago", "2 hr ago", "Yesterday", a weekday within the
/// week, else month/day.
enum SessionAge {
    static func label(for date: Date, now: Date, calendar: Calendar) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        // isDateInToday / isDateInYesterday, relative to `now`.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        if calendar.isDate(date, inSameDayAs: now) {
            switch seconds {
            case ..<60: return AppLocalized("Just now")
            case ..<3600: return "\(seconds / 60) min ago"
            default: return "\(seconds / 3600) hr ago"
            }
        }
        if calendar.isDate(date, inSameDayAs: yesterday) { return AppLocalized("Yesterday") }
        let formatter = DateFormatter()
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            formatter.dateFormat = "EEEE"
        } else {
            formatter.dateFormat = "M/d"
        }
        return formatter.string(from: date)
    }
}

// MARK: - Token usage

struct TokenUsageSheet: View {
    @ObservedObject var vm: AIChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                let stats = vm.sessionTokenStats
                let allInput = stats.input + stats.cacheRead + stats.cacheWrite
                Section("Context") {
                    StatRow(label: "Context Used", value: TokenCount.short(stats.context), icon: "text.alignleft")
                    if let window = vm.currentModelContextWindow {
                        StatRow(label: "Context Window", value: TokenCount.short(window), icon: "arrow.left.and.right")
                    }
                    if let maxOutput = vm.currentModelMaxOutputTokens {
                        StatRow(label: "Max Output", value: TokenCount.short(maxOutput), icon: "arrow.up.to.line")
                    }
                }
                if let thinking = vm.currentModelThinkingInfo {
                    Section("Thinking") {
                        StatRow(label: "Thinking", value: thinking.enabled ? "On" : "Off", icon: "lightbulb", customIcon: Image("ThinkingIcon"))
                        if thinking.enabled {
                            StatRow(label: "Level", value: thinking.level, icon: "slider.horizontal.3")
                        }
                        StatRow(label: "Supported", value: thinking.supported ? "Yes" : "No", icon: "checkmark.circle")
                    }
                }
                Section("Tokens (Session Total)") {
                    StatRow(label: "Input (incl. cache)", value: TokenCount.short(allInput), icon: "arrow.down.circle")
                    StatRow(label: "Output", value: TokenCount.short(stats.output), icon: "arrow.up.circle")
                }
                Section("Cache (Session Total)") {
                    StatRow(label: "Cache Read", value: TokenCount.short(stats.cacheRead), icon: "arrow.triangle.2.circlepath")
                    StatRow(label: "Cache Write", value: TokenCount.short(stats.cacheWrite), icon: "square.and.arrow.down")
                    // Share of this session's input (cache included) read from cache.
                    if let rate = TokenCount.cacheHitRate(read: stats.cacheRead, totalInput: allInput) {
                        StatRow(label: "Cache Hit Rate", value: rate, icon: "percent")
                    }
                }
                Section("Speed") {
                    StatRow(label: "Output Speed", value: TokenCount.speed(vm.sessionOutputTokensPerSecond), icon: "speedometer")
                }
                Section("Agent Loop") {
                    StatRow(label: "Total Loops", value: "\(stats.loopCount)", icon: "repeat")
                }
            }
            .navigationTitle("Session Token Usage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Token figures as the usage sheet prints them.
enum TokenCount {
    /// "950", "12.3K", "1.5M".
    static func short(_ n: Int) -> String {
        let thousand = 1_000, million = 1_000_000
        let size = n.magnitude, sign = n < 0 ? "-" : ""
        // 999,950 and up would print as "1000.0K": from there it is a million.
        if size >= UInt(million) - 50 { return sign + String(format: "%.1fM", Double(size) / Double(million)) }
        if size >= UInt(thousand) { return sign + String(format: "%.1fK", Double(size) / Double(thousand)) }
        return String(n)
    }

    static func cacheHitRate(read: Int, totalInput: Int) -> String? {
        guard totalInput > 0, read > 0 else { return nil }
        return String(format: "%.1f%%", Double(read) / Double(totalInput) * 100)
    }

    static func speed(_ tokensPerSecond: Double) -> String {
        tokensPerSecond > 0 ? String(format: "%.1f tok/s", tokensPerSecond) : "—"
    }
}

private struct StatRow: View {
    let label: LocalizedStringKey
    let value: String
    let icon: String
    var customIcon: Image?

    var body: some View {
        HStack {
            if let customIcon {
                Label {
                    Text(label)
                } icon: {
                    customIcon
                        .resizable()
                        .frame(width: 14, height: 14)
                }
            } else {
                Label(label, systemImage: icon)
            }
            Spacer()
            Text(value)
                .foregroundStyle(SenkoColor.secondary)
                .monospacedDigit()
        }
    }
}

// MARK: - Compact summary

/// A compaction's summary, copyable, with an optional "Revert Compact".
struct CompactSummarySheet: View {
    let summary: String
    /// When set, a revert button is offered; it dismisses the sheet first.
    var onRevert: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    /// Counts the copy taps, so only the latest tap's timer takes the check mark away.
    @State private var copyTaps = 0
    @State private var confirmingRevert = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SelectableTextView(text: summary)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                if onRevert != nil {
                    Divider()
                    Button(role: .destructive) { confirmingRevert = true } label: {
                        Label("Revert Compact", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.senko(.destructive))
                    .padding(.horizontal, SenkoSpace.s16)
                    .padding(.vertical, SenkoSpace.s8)
                }
            }
            .navigationTitle("Compact Summary")
            .navigationBarTitleDisplayMode(.inline)
            .senkoSheetClose { dismiss() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        UIPasteboard.general.string = summary
                        copied = true
                        copyTaps += 1
                        let tap = copyTaps
                        // 1.5 s after the latest tap; an earlier tap's timer leaves a later check mark alone.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { if copyTaps == tap { copied = false } }
                    } label: {
                        // Plain colours, so a tint leaves the glyph as it is.
                        Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                            .foregroundStyle(copied ? SenkoColor.success : SenkoColor.secondary)
                    }
                }
            }
            .alert("Revert this compact?", isPresented: $confirmingRevert) {
                Button("Cancel", role: .cancel) {}
                Button("Revert", role: .destructive) {
                    let revert = onRevert
                    dismiss()
                    revert?()
                }
            } message: {
                Text("The summary will be discarded and the messages it covered will become active again. This may push the conversation past the model's context window — if that happens, long-press a message to re-compact from that point.")
            }
        }
        .presentationDetents([.large])
    }
}

/// Long selectable text, laid out by UITextView rather than SwiftUI.
private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        // style: exception (Chat content: the compaction summary is the conversation's own text)
        view.font = .systemFont(ofSize: 14)
        // style: exception (Chat content: the compaction summary is the conversation's own text)
        view.textColor = .label
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.showsVerticalScrollIndicator = true
        view.alwaysBounceVertical = true
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

// MARK: - Provider import

/// A shared or opened JSON file that looks like an exported provider, held
/// while the user chooses between importing it and attaching it.
struct ProviderImportCandidate: Identifiable {
    let id = UUID()
    /// The JSON, for `importInstanceJSON`.
    let json: String
    /// A temporary copy for the attach branch (the shared original is
    /// cleaned up right after ingestion).
    let fileURL: URL
}

/// The import-or-attach choice for a provider export, and the import result.
/// A bottom sheet (not a confirmation dialog, which iPad turns into a
/// floating, anchorless popover).
struct ProviderImportPromptModifier: ViewModifier {
    @Binding var pending: ProviderImportCandidate?
    @Binding var result: String?
    /// Imports the provider; the new instance's label on success.
    let onImport: (String) -> String?
    let onAttach: (URL) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(item: $pending) { item in
                ProviderImportSheet(
                    onImport: {
                        pending = nil
                        if let label = onImport(item.json) {
                            result = AppLocalized("Imported provider \"\(label)\".")
                        } else {
                            result = AppLocalized("Could not import this provider configuration.")
                        }
                        // The temporary copy goes either way.
                        try? FileManager.default.removeItem(at: item.fileURL)
                    },
                    onAttach: {
                        pending = nil
                        onAttach(item.fileURL)
                    },
                    onCancel: {
                        try? FileManager.default.removeItem(at: item.fileURL)
                        pending = nil
                    }
                )
            }
            .alert(AppLocalized("Provider Import"),
                   isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
                Button(AppLocalized("OK"), role: .cancel) { result = nil }
            } message: {
                Text(result ?? "")
            }
    }
}

private struct ProviderImportSheet: View {
    let onImport: () -> Void
    let onAttach: () -> Void
    let onCancel: () -> Void

    /// A button was used; otherwise disappearing (a swipe down) cancels.
    @State private var decided = false

    private func decide(_ action: @escaping () -> Void) -> () -> Void {
        { decided = true; action() }
    }

    /// What was found, and the question.
    private var heading: some View {
        VStack(spacing: 8) {
            Image(systemName: "doc.badge.gearshape")
                .senkoIcon(SenkoIconSize.display)
                .foregroundStyle(SenkoColor.ember)
                .padding(.top, SenkoSpace.s8)
            Text(AppLocalized("Provider Configuration Detected"))
                .multilineTextAlignment(.center)
                .senkoType(.headline)
            Text(AppLocalized("This JSON file looks like an exported provider configuration. Import it as a new provider, or add it to the chat as a file attachment?"))
                .multilineTextAlignment(.center)
                .foregroundStyle(SenkoColor.secondary)
                .senkoType(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            heading
            VStack(spacing: 10) {
                Button(action: decide(onImport)) {
                    Label(AppLocalized("Import as Provider"), systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                Button(action: decide(onAttach)) {
                    Label(AppLocalized("Add as Chat Attachment"), systemImage: "paperclip")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.secondary))
                Button(role: .cancel, action: decide(onCancel)) {
                    Text(AppLocalized("Cancel"))
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
        }
        .padding(24)
        .presentationDetents([.height(360), .medium])
        .presentationDragIndicator(.visible)
        .onDisappear { if !decided { onCancel() } }
    }
}

// MARK: - Attachment source

enum SenkoAttachmentSource: CaseIterable {
    case camera, photos, files

    var title: String {
        switch self {
        case .camera: return "Take photo"
        case .photos: return "Photos & videos"
        case .files: return "Choose file"
        }
    }

    var symbol: String {
        switch self {
        case .camera: return "camera"
        case .photos: return "photo.on.rectangle"
        case .files: return "doc"
        }
    }
}

/// Camera, photo library or files, chosen outside the composer's gestures.
struct SenkoAttachmentSourceSheet: View {
    let select: (SenkoAttachmentSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add attachment").senkoType(.headline).padding(.bottom, SenkoSpace.s4)
            ForEach(SenkoAttachmentSource.allCases, id: \.self) { source in
                Button { select(source) } label: {
                    Label(source.title, systemImage: source.symbol)
                        .senkoType(.headline, plain: true).frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                        .padding(.horizontal, 16)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
            }
            Spacer(minLength: 0)
        }.padding(24).padding(.top, 12)
            .foregroundStyle(SenkoColor.ink).tint(SenkoColor.ember)
            .presentationBackground(SenkoColor.paper)
            .presentationDragIndicator(.visible)
            .presentationDetents([.height(320), .large])
    }
}
