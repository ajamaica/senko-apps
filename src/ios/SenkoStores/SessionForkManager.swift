import Foundation

/// Duplicates a chat: a new session with copies of every message and
/// compaction marker. Locks, per-session overrides and session files are not
/// copied (see the session-stores spec, risk R10).
@MainActor
final class SessionForkManager {
    static let shared = SessionForkManager()

    private init() {}

    /// The new session, or nil when the source doesn't exist.
    func duplicateSession(sessionId: String) async -> ChatSession? {
        let store = ChatStore.shared
        guard let source = await store.getSession(sessionId) else { return nil }
        let baseTitle = source.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = (baseTitle.isEmpty ? AppLocalized("New Chat") : baseTitle) + " (Copy)"
        let copy = await store.createSession(modelId: source.modelId, title: title)
        if let category = source.category {
            await store.updateSessionTitle(copy.id, title: title, category: category)
        }

        let originals = await store.loadMessages(sessionId: sessionId)
        var newIds: [String: String] = [:]
        var copies: [RawMessage] = []
        for message in originals {
            let id = UUID().uuidString
            newIds[message.id] = id
            copies.append(RawMessage(id: id, sessionId: copy.id, role: message.role, parts: message.parts,
                                     createdAt: message.createdAt, tokenUsage: message.tokenUsage,
                                     reasoningContent: message.reasoningContent,
                                     streamInterruptCount: message.streamInterruptCount))
        }
        if !copies.isEmpty { await store.appendMessages(copies) }

        // Sort orders come from the copies as stored.
        let stored = await store.loadMessages(sessionId: copy.id)
        let copiedOrder = Dictionary(stored.map { ($0.id, $0.sortOrder) }, uniquingKeysWith: { first, _ in first })
        var orderBySource: [Int: Int] = [:]
        for message in originals {
            if let newId = newIds[message.id], let order = copiedOrder[newId] { orderBySource[message.sortOrder] = order }
        }

        for marker in await store.compactMarkers(sessionId: sessionId) {
            func remap(_ id: String?) -> (ok: Bool, value: String?) {
                guard let id else { return (true, nil) }
                guard let mapped = newIds[id] else { return (false, nil) }
                return (true, mapped)
            }
            let firstKept = remap(marker.firstKeptMessageId)
            let lastCompacted = remap(marker.lastCompactedMessageId)
            let boundary = remap(marker.boundaryMessageId)
            guard firstKept.ok, lastCompacted.ok, boundary.ok else { continue }
            let firstKeptOrder = firstKept.value.flatMap { copiedOrder[$0] }
                ?? orderBySource[marker.firstKeptSortOrder] ?? marker.firstKeptSortOrder
            let boundaryOrder = boundary.value.flatMap { copiedOrder[$0] }
                ?? marker.uiBoundarySortOrder.map { orderBySource[$0] ?? $0 }
            await store.insertCompactMarker(CompactMarker(
                id: UUID().uuidString, sessionId: copy.id, summary: marker.summary,
                firstKeptSortOrder: firstKeptOrder, compactedCount: marker.compactedCount,
                createdAt: marker.createdAt, uiBoundarySortOrder: boundaryOrder,
                boundaryMessageId: boundary.value, firstKeptMessageId: firstKept.value,
                lastCompactedMessageId: lastCompacted.value, version: marker.version))
        }

        NotificationCenter.default.post(name: .sessionDidCreate, object: copy.id)
        return await store.getSession(copy.id) ?? copy
    }
}
