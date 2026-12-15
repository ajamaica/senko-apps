import Foundation

/// Extras that travel with a turn into its stored row.
struct TurnRecordOptions {
    var tokenUsage: TokenUsage?
    /// Display snapshots by tool-use id.
    var snapshots: [String: (toolName: String, snapshot: ToolSnapshot)] = [:]
    /// Gemini thought signatures by tool-use id.
    var thoughtSignatures: [String: String] = [:]
    /// Overrides the message's own reasoning content when set.
    var reasoningContent: String?
    var streamInterruptCount = 0
    /// Explicit result statuses (`"cancelled"` …) by tool-use id; results
    /// without one store `"failed"` / `"success"` from their error flag.
    var toolStatuses: [String: String] = [:]
    /// The entry that actually served the turn, from the send loop's
    /// `activeEntryId` (failover reassigns it). Never resolve it from the
    /// session: by persist time the session may point elsewhere, and a guess
    /// is worse than an unattributed row [T-token-attribution-snapshot].
    var modelEntryId: String?
}

/// The model that produced a row, as stored on it. A snapshot: history
/// keeps it even after the provider is edited or deleted.
struct TurnAttribution: Equatable {
    let modelId: String
    let displayName: String
    /// `ProviderType` raw value, never a localized name.
    let providerType: String?
    let providerInstanceId: String

    @MainActor
    static func lookUp(entryId: String, in store: ProviderConfigStore) -> TurnAttribution? {
        guard let entry = store.entry(for: entryId) else { return nil }
        return TurnAttribution(modelId: entry.model.id, displayName: entry.model.displayName,
                               providerType: store.instance(for: entry.providerInstanceId)?.providerType.rawValue,
                               providerInstanceId: entry.providerInstanceId)
    }
}

/// Turns an in-memory `AgentMessage` into the `RawMessage` row that stores
/// it. Writing the row, and the baseline bookkeeping around that, stay on
/// the view model (`persistAgentMessage`).
@MainActor
struct TurnRecordBuilder {
    let sessionId: String
    /// Saves inline image bytes as session media: (bytes, MIME type, guest path). Nil when nothing was saved.
    let saveImage: (Data, String, String?) async -> MediaRef?
    /// Attribution for a model entry id; nil leaves the row unattributed.
    let attribution: (String) -> TurnAttribution?
    var newRowId: () -> String = { UUID().uuidString }
    var now: () -> Date = { Date() }

    func record(for message: AgentMessage, options: TurnRecordOptions = TurnRecordOptions()) async -> RawMessage {
        var parts: [ContentPart] = []
        parts.reserveCapacity(message.parts.count)
        var unsaved = 0
        for part in message.parts {
            // A picture that could not be saved is left out rather than stored pointing at no file.
            if let stored = await storedPart(part, options: options) { parts.append(stored) } else { unsaved += 1 }
        }
        // Said in its place, so the stored message is never empty and a reload shows why the picture is gone.
        if unsaved > 0 { parts.append(.text(Self.unsavedPictureNote)) }
        var row = RawMessage(
            id: newRowId(), sessionId: sessionId,
            role: message.role == .user ? .user : .assistant,
            parts: parts, createdAt: now(),
            tokenUsage: options.tokenUsage.map(Self.stored),
            reasoningContent: options.reasoningContent ?? message.reasoningContent,
            streamInterruptCount: options.streamInterruptCount)
        if let entryId = options.modelEntryId, let source = attribution(entryId) {
            row.modelId = source.modelId
            row.modelDisplayName = source.displayName
            row.providerType = source.providerType
            row.providerInstanceId = source.providerInstanceId
        }
        return row
    }

    private func storedPart(_ part: AgentContentPart, options: TurnRecordOptions) async -> ContentPart? {
        switch part {
        case .text(let text):
            return .text(text)
        case .toolUse(let id, let name, let input):
            return .toolUse(ToolUse(toolUseId: id, name: name, input: Self.json(input),
                                    description: input["tool_title"] as? String,
                                    thoughtSignature: options.thoughtSignatures[id]))
        case .toolResult(let id, _, let content, let isError, let imageData, _, let pageURL, _):
            // The tool name lives on the call only.
            let snapshot = options.snapshots[id]?.snapshot
            return .toolResult(ToolResult(
                toolUseId: id, output: content, success: !isError,
                // Only a result that sent image bytes to the model replays its
                // media on reload; a snapshot's picture is display-only.
                mediaRef: imageData == nil ? nil : snapshot?.mediaRef,
                snapshot: snapshot,
                pageURL: pageURL.map { ToolResult.truncateURL($0) },
                status: options.toolStatuses[id] ?? (isError ? "failed" : "success")))
        case .imageData(let data, let mimeType, let linuxPath):
            return await saveImage(data, mimeType, linuxPath).map { .mediaRef($0) }
        }
    }

    /// Stored where a picture could not be saved (the disk was full, or the chat's folder could not be made).
    static let unsavedPictureNote = "(A picture in this message could not be saved on this device.)"

    /// Tool arguments as a JSON object string; `{}` if they don't serialise.
    static func json(_ input: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: input),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    static func stored(_ usage: TokenUsage) -> StoredTokenUsage {
        StoredTokenUsage(inputTokens: usage.inputTokens, outputTokens: usage.outputTokens,
                         cacheCreationTokens: usage.cacheCreationTokens, cacheReadTokens: usage.cacheReadTokens,
                         latestContextTokens: usage.latestContextTokens)
    }
}

/// Where a turn's device-local error goes [T-error-persist-ios].
enum TurnErrorTarget: Equatable {
    /// `error_info` on this stored assistant row.
    case row(String)
    /// Nothing to do: clearing an error nobody stored, or a draft.
    case none
    /// No assistant row is stored yet (the request failed before any
    /// content), so write an empty assistant row to carry the error
    /// [T-ios-error-banner-lost].
    case carrierRow

    /// The latest assistant entry in `history` that has a row wins.
    static func choose(error: String?, history: [AgentMessage], hasSession: Bool) -> TurnErrorTarget {
        if let rowId = history.last(where: { $0.role == .assistant && $0.dbMessageId != nil })?.dbMessageId {
            return .row(rowId)
        }
        guard error != nil, hasSession else { return .none }
        return .carrierRow
    }
}
