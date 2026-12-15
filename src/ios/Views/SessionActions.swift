import SwiftUI

/// What a conversation action does, decided from the action and the chats
/// on screen. ContentView carries it out (`apply`).
enum SessionMenuEffect: Equatable {
    case togglePin(String)
    case export(Set<String>, SessionExport.Format)
    case edit(ChatSession)
    case regenerateTitle(String)
    case lock(String)
    case unlock(String)
    case duplicate(String)
    /// One chat from its menu; nil is the selection.
    case forceSync(single: String?)
    case forcePull(String)
    case select(String)
    case pickFolder(Set<String>, anyFiled: Bool, fromMultiSelect: Bool)
    case confirmDelete(ChatSession)

    /// Nil when the action names a chat that is no longer listed (rename, delete).
    static func of(_ action: SessionMenuAction, in sessions: [ChatSession]) -> SessionMenuEffect? {
        let chat = { (id: String) in sessions.first { $0.id == id } }
        switch action {
        case .togglePin(let id): return .togglePin(id)
        case .exportJSON(let id): return .export([id], .json)
        case .exportText(let id): return .export([id], .plainText)
        case .editTitle(let id): return chat(id).map(SessionMenuEffect.edit)
        case .regenerateTitle(let id): return .regenerateTitle(id)
        case .lockSession(let id): return .lock(id)
        case .unlockSession(let id): return .unlock(id)
        case .duplicate(let id): return .duplicate(id)
        case .forceSync(let id): return .forceSync(single: id)
        case .forcePull(let id): return .forcePull(id)
        case .select(let id): return .select(id)
        case .moveToFolder(let id): return .pickFolder([id], anyFiled: chat(id)?.isFiled ?? false, fromMultiSelect: false)
        case .delete(let id): return chat(id).map(SessionMenuEffect.confirmDelete)
        }
    }

    /// Move-to-group for the selection: "Change Group" when any of it is filed.
    static func pickFolder(for ids: Set<String>, in sessions: [ChatSession]) -> SessionMenuEffect {
        .pickFolder(ids, anyFiled: sessions.contains { ids.contains($0.id) && $0.isFiled }, fromMultiSelect: true)
    }
}

/// The banner text for iCloud force sync and restore.
enum SyncToastText {
    static func marked(sessions: Int, records: Int) -> String {
        AppLocalized("Marked \(sessions) sessions (\(records) records) for sync. iCloud is syncing now.")
    }

    static var pulling: String { AppLocalized("Pulling from iCloud…") }

    static func pulled(_ outcome: ChatStore.ForcePullOutcome) -> String {
        switch outcome {
        case .applied(let pulled, let deleted): return AppLocalized("Pulled \(pulled) records · removed \(deleted) local")
        case .cloudEmpty: return AppLocalized("iCloud has no records for this chat — local messages preserved")
        case .failed(let message): return AppLocalized("Force Pull failed: \(message) — local messages preserved")
        }
    }
}

/// The bar shown while chats are selected: export, move, force sync (iOS 17+
/// with iCloud sync on) and delete. Each action runs through `perform`, which
/// lets the history close its own UI first.
struct SessionSelectionToolbar: View {
    let hasSelection: Bool
    let syncEnabled: Bool
    let syncing: Bool
    let perform: (@escaping () -> Void) -> Void
    let onExport: (SessionExport.Format) -> Void
    let onMove: () -> Void
    let onSync: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                Button { perform { onExport(.json) } } label: { Label("JSON", systemImage: "doc.text") }
                Button { perform { onExport(.plainText) } } label: { Label("Plain Text", systemImage: "text.alignleft") }
            } label: {
                item("Export", icon: "square.and.arrow.up")
            }
            .disabled(!hasSelection)

            Button { perform(onMove) } label: { item("Move", icon: "folder") }
                .disabled(!hasSelection)

            // The sync engine needs iOS 17; without it, or with sync off, there is no button.
            if #available(iOS 17.0, *), syncEnabled {
                Button { perform(onSync) } label: {
                    item("Force Sync", icon: syncing ? "arrow.triangle.2.circlepath" : "icloud.and.arrow.up")
                }
                .disabled(!hasSelection || syncing)
            }

            Button(role: .destructive) { perform(onDelete) } label: {
                item("Delete", icon: "trash").foregroundStyle(hasSelection ? SenkoColor.error : SenkoColor.secondary)
            }
            .disabled(!hasSelection)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .tint(SenkoColor.ink)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.lg).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
    }

    private func item(_ title: LocalizedStringKey, icon: String) -> some View {
        VStack(spacing: SenkoSpace.s4) {
            Image(systemName: icon).senkoIcon(SenkoIconSize.control)
            Text(title).senkoType(.micro)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
    }
}
