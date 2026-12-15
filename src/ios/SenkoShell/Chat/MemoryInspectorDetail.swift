import SwiftUI

/// Editing and revoking for one detail page. A write finishes even when the
/// page has gone, but then nothing lands on it.
@MainActor
final class MemoryDetailModel: ObservableObject {
    @Published private(set) var editor: MemoryInspector.Editor
    @Published private(set) var isWorking = false
    @Published private(set) var savedGeneration = 0
    @Published private(set) var showsSaved = false
    @Published private(set) var removed = false
    /// The saved file is now empty, so its row goes: the page closes after the toast.
    @Published private(set) var leavesAfterToast = false
    @Published var notice: String?

    /// Receives the text the edit started from, then the new text.
    let save: ((_ base: String, _ text: String) async throws -> Void)?
    let revoke: (() async throws -> String)?
    private let leavesWhenEmpty: Bool
    private var gone = false

    init(text: String?, save: ((_ base: String, _ text: String) async throws -> Void)?,
         revoke: (() async throws -> String)?, leavesWhenEmpty: Bool = false) {
        editor = MemoryInspector.Editor(text ?? "")
        self.save = save
        self.revoke = revoke
        self.leavesWhenEmpty = leavesWhenEmpty
    }

    var draft: String { editor.draft ?? "" }
    var isEditing: Bool { editor.draft != nil }

    func arrive() { gone = false }
    func leave() { gone = true }

    /// Editing again keeps the page open, even if a save had emptied it.
    func beginEditing() {
        leavesAfterToast = false
        editor.begin()
    }
    func cancelEditing() { editor.cancel() }
    func updateDraft(_ text: String) {
        guard !isWorking else { return }
        editor.draft = text
    }

    /// The reload after a write lands here. A draft in progress stays untouched.
    func show(_ text: String?) {
        guard !isEditing, !isWorking else { return }
        editor = MemoryInspector.Editor(text ?? "")
    }

    func commit() async {
        guard !isWorking, let save, let text = editor.draft else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            try await save(editor.saved, text)
            guard !gone else { return }
            editor.commit()
            leavesAfterToast = leavesWhenEmpty && text.isEmpty
            showsSaved = true
            savedGeneration += 1
        } catch let conflict as MemoryConflict {
            guard !gone else { return }
            // The file moved on: show the newest text instead of overwriting it.
            editor = MemoryInspector.Editor(conflict.latest)
            notice = conflict.localizedDescription
        } catch {
            if !gone { notice = error.localizedDescription }
        }
    }

    func confirmRevoke() async {
        guard !isWorking, let revoke else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let message = try await revoke()
            guard !gone else { return }
            removed = true
            notice = message
        } catch {
            if !gone { notice = error.localizedDescription }
        }
    }

    /// True when the page should close with the alert.
    func acknowledgeNotice() -> Bool {
        notice = nil
        return removed
    }

    /// True when the toast ran its course and the page should now close.
    @discardableResult
    func holdSavedToast(for duration: Duration = .milliseconds(1500)) async -> Bool {
        guard showsSaved else { return false }
        do {
            try await Task.sleep(for: duration)
            showsSaved = false
            // Close only if nothing started since: no new edit, no save in flight.
            return leavesAfterToast && !isEditing && !isWorking
        } catch {
            return false
        }
    }
}

/// One native detail surface for a file, a write receipt, or a read receipt.
struct MemoryInspectorDetail: View {
    let title: String
    let text: String?
    let output: String?
    let keywords: String?
    let onLeave: (() -> Void)?
    @StateObject private var model: MemoryDetailModel
    @State private var asksToRevoke = false
    @Environment(\.dismiss) private var dismiss

    init(title: String, body: String?, output: String?, keywords: String?,
         save: ((_ base: String, _ text: String) async throws -> Void)?, revoke: (() async throws -> String)?,
         leavesWhenEmpty: Bool = false, onLeave: (() -> Void)? = nil) {
        self.title = title
        text = body
        self.output = output
        self.keywords = keywords
        self.onLeave = onLeave
        _model = StateObject(wrappedValue: MemoryDetailModel(text: body, save: save, revoke: revoke,
                                                             leavesWhenEmpty: leavesWhenEmpty))
    }

    private var noticeShown: Binding<Bool> {
        Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })
    }

    var body: some View {
        content
            .background(SenkoColor.paper)
            .tint(SenkoColor.ember)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItemGroup(placement: .topBarTrailing) { actions } }
            .onChange(of: model.showsSaved) { _, shown in
                if shown { SenkoPassingNote.show(AppLocalized("Saved"), systemImage: "checkmark.circle.fill", duration: .milliseconds(1500)) }
            }
            .onAppear { model.arrive() }
            .onDisappear {
                model.leave()
                onLeave?()
            }
            .onChange(of: text) { _, latest in model.show(latest) }
            .task(id: model.savedGeneration) {
                if await model.holdSavedToast() { dismiss() }
            }
            .alert("Revoke Memory", isPresented: $asksToRevoke) {
                Button("Cancel", role: .cancel) {}
                Button("Revoke", role: .destructive) { Task { await model.confirmRevoke() } }
            } message: {
                Text("Remove this memory entry from the daily log? This cannot be undone.")
            }
            .alert(model.notice ?? "", isPresented: noticeShown) {
                Button("OK") { if model.acknowledgeNotice() { dismiss() } }
            }
    }

    @ViewBuilder private var content: some View {
        if model.isEditing {
            TextEditor(text: Binding(get: { model.draft }, set: { model.updateDraft($0) }))
                // style: exception (Document and canvas content: the memory file's text being edited, its Markdown source as written, not rendered)
                .font(.system(.caption, design: .monospaced)).padding(.horizontal, 8)
                .scrollContentBackground(.hidden)
                .disabled(model.isWorking)
                .accessibilityIdentifier("memory.editor")
        } else {
            ScrollView { receipt }
        }
    }

    private var receipt: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let keywords, !keywords.isEmpty {
                Label(keywords, systemImage: "magnifyingglass").senkoType(.body, emphasis: true)
            }
            if text != nil {
                if output != nil { heading("Written content") }
                Text(model.editor.saved.isEmpty && output == nil ? AppLocalized("(empty)") : model.editor.saved)
                    .accessibilityIdentifier("memory.body")
            }
            if let output {
                if text != nil { heading("Tool result") }
                Text(output).accessibilityIdentifier("memory.output")
            }
        }
        // style: exception (Document and canvas content: the memory entry's stored text and tool output, shown as written)
        .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading).padding()
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
    }

    @ViewBuilder private var actions: some View {
        if model.save != nil {
            if model.isEditing {
                Button("Cancel", systemImage: "xmark") { model.cancelEditing() }
                    .disabled(model.isWorking).accessibilityIdentifier("memory.cancel")
                Button("Save", systemImage: "checkmark") { Task { await model.commit() } }
                    .disabled(model.isWorking).accessibilityIdentifier("memory.save")
            } else {
                Button("Edit", systemImage: "pencil") { model.beginEditing() }
                    .disabled(model.isWorking).accessibilityIdentifier("memory.edit")
            }
        }
        if model.revoke != nil && !model.isEditing {
            Button("Revoke", systemImage: "arrow.uturn.backward") { asksToRevoke = true }
                .disabled(model.isWorking).accessibilityIdentifier("memory.revoke")
        }
    }
}
