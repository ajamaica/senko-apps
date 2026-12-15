import Foundation

extension AIChatViewModel {
    func mountSenko(for session: String) {
        Task { await ExecutionCoordinator.shared.mountForSession(session) }
    }

    func migrateOffloadsIfNeeded(for session: String) {
        let old = Self.senkoPersistentBase.deletingLastPathComponent()
            .appendingPathComponent("offloads", isDirectory: true).appendingPathComponent(session, isDirectory: true)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) else { return }
        let destination = Self.senkoOffloadsPersistentDir(for: session)
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            for entry in entries { try fm.moveItem(at: entry, to: destination.appendingPathComponent(entry.lastPathComponent)) }
            try fm.removeItem(at: old)
        } catch {
            AppLogger(category: "ConversationArchives").error("Legacy archive migration incomplete: \(error.localizedDescription)")
        }
    }

    func estimateContextTokens(_ caller: String = #function) -> Int {
        let history = effectiveAgentHistory()
        let estimate = ContextTokenEstimate.of(history) { BPETokenizer.shared.countImageTokens($0) }
        // An on-device model is not sent the cards in its tool results. Counting
        // them (5,000 characters for one weather card) put a chat that fits an
        // 8K window over its compact line, and each compaction dropped the
        // result the model then asked for again.
        let unread = AppleAI.runsOnDevice(resolveCurrentEntry()?.model.id ?? selectedModel.id) ? LocalModelRuntime.cardTokens(in: history) : 0
        return max(0, estimate.tokens - unread) + requestOverheadTokens
    }

    func measuredContextTokens(_ caller: String = #function) -> Int {
        ContextTokenEstimate.measured(estimate: estimateContextTokens(caller), reading: contextReading)
    }

    var compactionLeadBudget: AgentHistorySanitizer.LeadBudget {
        let window = effectiveContextWindow(for: resolveCurrentEntry()?.model ?? selectedModel)
        return AgentHistorySanitizer.LeadBudget(tokens: Self.leadTokenBudget(window)) { message in
            ContextTokenEstimate.of([message]) { BPETokenizer.shared.countImageTokens($0) }.tokens
        }
    }

    func trimOldImagesFromHistory() {
        var failed = false
        let result = HistoryImageTrim.apply(to: agentHistory, keep: Self.kImageContextKeepCount,
            attachmentId: { "img\($0)_\($1)" }, snapshot: { bytes, id, mime in
                do { return try archiveConversationBytes(bytes, name: "image_" + String(id.suffix(12)) + "." + conversationImageExtension(mime)) }
                catch { failed = true; return "" }
            })
        // The helper constructs a proposed history. Publish it only once every
        // required snapshot exists; failed storage must never erase the originals.
        if !failed, let result { agentHistory = result.history }
    }

    static func imagePlaceholderText(data: Data, originalPath: String?, snapshotPath: String?) -> String {
        HistoryImageTrim.placeholder(data: data, original: originalPath, snapshot: snapshotPath)
    }

    func offloadContextIfNeeded(model: LLMModel, lastContextTokens: Int, force: Bool = false) {
        let policy = ContextPolicy(contextWindow: effectiveContextWindow(for: model), outputCap: onDeviceOutputCap(model))
        var usage = max(lastContextTokens, estimateContextTokens())
        guard force || policy.shouldOffload(estimatedTokens: usage) else { return }
        let target = force ? 0 : policy.offloadTarget
        let sent = AgentHistorySanitizer.sentParts(of: agentHistory, marker: cachedLatestMarker,
            keepRecentUserTurns: rescueLeadUserTurns ?? CompactionMath.keepRecentUserTurns, leadBudget: compactionLeadBudget)
        // Rank and count by what the model is sent. An on-device model is not
        // sent a result's card, so moving a weather result to disk frees what
        // is left of it, not the card's 5,000 characters.
        let onDevice = AppleAI.runsOnDevice(model.id)
        let candidates = ContextOffload.candidates(in: agentHistory, sent: sent?.indices, leftOut: sent?.leftOut ?? []) { part in
            var part = part
            if onDevice, case .toolResult(let id, let name, let content, let isError, let image, let mime, let page, let path) = part,
               content.contains("_block\"") {
                part = .toolResult(id: id, name: name, content: LocalModelRuntime.withoutCards(content), isError: isError,
                                   imageData: image, imageMimeType: mime, pageURL: page, imageLinuxPath: path)
            }
            return ContextTokenEstimate.partTokens(part) { BPETokenizer.shared.countImageTokens($0) }
        }
        for candidate in candidates.list {
            if usage <= target { break }
            let part = agentHistory[candidate.message].parts[candidate.part]
            let suffix = String(candidate.toolId.suffix(12))
            let textName = candidate.toolName.replacingOccurrences(of: "/", with: "_") + "_" + suffix + ".txt"
            let archived: AgentContentPart
            do {
                switch part {
                case .toolResult(let id, let name, let content, let isError, let image, let mime, _, _):
                    let path = try archiveConversationBytes(Data(content.utf8), name: textName)
                    if let image, image.count > 1024 {
                        _ = try archiveConversationBytes(image, name: "image_" + suffix + "." + conversationImageExtension(mime ?? "image/jpeg"))
                    }
                    archived = .toolResult(id: id, name: name, content: ContextOffload.stub("Content", candidate, path: path), isError: isError)
                case .toolUse(let id, let name, var input):
                    guard let content = input["content"] as? String else { continue }
                    let path = try archiveConversationBytes(Data(content.utf8), name: textName)
                    input["content"] = ContextOffload.stub("Content", candidate, path: path)
                    archived = .toolUse(id: id, name: name, input: input)
                case .imageData(let bytes, let mime, _):
                    let path = try archiveConversationBytes(bytes, name: "image_" + suffix + "." + conversationImageExtension(mime))
                    archived = .text(ContextOffload.stub("Image", candidate, path: path))
                case .text: continue
                }
            } catch {
                // Keep this part intact and try other candidates that may be writable.
                continue
            }
            agentHistory[candidate.message].parts[candidate.part] = archived
            usage -= max(0, candidate.tokens - ContextTokenEstimate.partTokens(archived) { BPETokenizer.shared.countImageTokens($0) })
        }
    }

    private func archiveConversationBytes(_ bytes: Data, name: String) throws -> String {
        let folder = Self.senkoOffloadsPersistentDir(for: sessionId ?? "unknown").appendingPathComponent("tools", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try bytes.write(to: folder.appendingPathComponent(name), options: .atomic)
        return Self.senkoOffloadsLinuxDir + "/tools/" + name
    }

    private func conversationImageExtension(_ mime: String) -> String {
        switch mime.lowercased() {
        case "image/png": return "png"
        case "image/jpeg", "image/jpg": return "jpg"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        default: return "bin"
        }
    }
}
