import Foundation

extension AIChatViewModel {
    static var titleProvider: (ModelEntry) async -> any AgentProvider = { await makeAgentProvider(for: $0) }

    func generateSessionTitleIfNeeded(toolEntries: [(name: String, args: [String: Any])]) {
        guard let id = sessionId, titleGenAttempts < 3, !isTitleGenerating else { return }
        let userIndices = messages.indices.filter { messages[$0].role == .user }
        guard let first = userIndices.first else { return }
        func text(_ message: ChatMessage) -> String {
            message.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n")
        }
        let firstUser = messages[first].content
        let firstReply = messages.lazy.filter { $0.role == .assistant }.map(text).first(where: TitleExcerpt.hasText)
            ?? (toolEntries.isEmpty ? "" : TitleExcerpt.toolCalls(toolEntries))
        guard TitleExcerpt.hasText(firstReply) else { return }
        var lastUser: String?
        var lastReply: String?
        if userIndices.count > 1, let last = userIndices.last {
            lastUser = messages[last].content
            if let reply = messages.dropFirst(last + 1).last(where: { $0.role == .assistant }) {
                let body = text(reply)
                if TitleExcerpt.hasText(body) { lastReply = body }
            }
        }
        let excerpt = TitleExcerpt.text(firstUser: firstUser, firstReply: firstReply,
            lastUser: lastUser, lastReply: lastReply, framed: false)
        titleGenAttempts += 1
        isTitleGenerating = true
        let entry = resolveSubEntry()
        let grouping = UserDefaults.standard.bool(forKey: "autoGroupingEnabled")
        let language = TitlePrompt.language(TitlePrompt.preferredLanguage())
        Task.detached(priority: .utility) { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.titleGenAttempts = 3
                    self?.isTitleGenerating = false
                }
            }
            guard await ChatStore.shared.getSession(id)?.title == nil else { return }
            do {
                if let entry {
                    let offer = grouping ? GroupOffer(folders: await ChatStore.shared.listFolders()) : GroupOffer()
                    let response = try await Self.requestTitleText(entry: entry, system: TitlePrompt.system,
                        prompt: TitlePrompt.user(excerpt: excerpt, offer: offer, language: language), maxTokens: 1024)
                    if let answer = TitleAnswer.parse(response, offered: offer.names), !answer.cleanTitle.isEmpty {
                        await ChatStore.shared.updateSessionTitle(id, title: answer.cleanTitle, category: answer.category)
                        if let name = answer.folder,
                           let folder = await ChatStore.shared.findFolderByName(offer.realName(name)),
                           await ChatStore.shared.getSession(id)?.folderId == nil {
                            await ChatStore.shared.setFolder(folder.id, forSessions: [id])
                        }
                        await MainActor.run { [weak self] in
                            if self?.isEmbedded != true { SessionActivityTracker.shared.updateSessionTitle(id, title: answer.cleanTitle) }
                        }
                        return
                    }
                }
            } catch { }
            if let fallback = TitleExcerpt.fallback(firstUser), await ChatStore.shared.getSession(id)?.title == nil {
                await ChatStore.shared.updateSessionTitle(id, title: fallback)
            }
        }
    }

    enum FolderSuggestion {
        case merge(folderId: String, folderName: String)
        case create(name: String, desc: String?)
    }

    private static func titleFailure(_ code: Int, _ message: String) -> NSError {
        NSError(domain: "TitleGen", code: code, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private static func requestTitleText(entry: ModelEntry, system: String, prompt: String, maxTokens: Int) async throws -> String {
        let provider = await titleProvider(entry)
        let stream = try await provider.streamAgentMessage(messages: [AgentMessage(role: .user, parts: [.text(prompt)])],
            systemPrompt: system, tools: [], maxTokens: maxTokens, thinkingLevel: .off)
        var result = ""
        for try await event in stream {
            if case .textDelta(let text) = event { result += text }
        }
        return result
    }

    private static func storedTitleText(_ row: RawMessage) -> String {
        RawMessage.stripSystemReminders(row.parts.compactMap { part in
            if case .text(let text) = part { return text }
            return nil
        }.joined(separator: "\n"))
    }

    static func regenerateSessionTitle(sessionId: String) async throws {
        let rows = await ChatStore.shared.loadMessages(sessionId: sessionId)
        let users = rows.filter { $0.role == .user }
        let replies = rows.filter { $0.role == .assistant }
        guard let firstUser = users.first, let firstReply = replies.first(where: { TitleExcerpt.hasText(storedTitleText($0)) }) ?? replies.first else { return }
        let lastReply = replies.last(where: { TitleExcerpt.hasText(storedTitleText($0)) }) ?? replies.last
        let excerpt = TitleExcerpt.text(firstUser: storedTitleText(firstUser), firstReply: storedTitleText(firstReply),
            lastUser: users.count > 1 ? users.last.map(storedTitleText) : nil,
            lastReply: users.count > 1 ? lastReply.map(storedTitleText) : nil, framed: true)
        let candidates = await regenerateTitleCandidates(sessionId: sessionId)
        guard !candidates.isEmpty else { throw titleFailure(-1, "No sub model available") }
        let prompt = TitlePrompt.user(excerpt: excerpt, offer: GroupOffer(), language: TitlePrompt.language(TitlePrompt.preferredLanguage()))
        var failure: Error?
        for entry in candidates.prefix(5) {
            do {
                let response = try await requestTitleText(entry: entry, system: TitlePrompt.system, prompt: prompt, maxTokens: 1024)
                guard let answer = TitleAnswer.parse(response) else {
                    throw titleFailure(-2, "Failed to parse title from response: \(response.prefix(200))")
                }
                guard !answer.cleanTitle.isEmpty else { continue }
                await ChatStore.shared.updateSessionTitle(sessionId, title: answer.cleanTitle, category: answer.category)
                return
            } catch { failure = error }
        }
        if let failure { throw failure }
    }

    static func suggestFolder(forSessionIds ids: [String]) async throws -> FolderSuggestion {
        guard !ids.isEmpty else { throw titleFailure(-3, "No sessions selected") }
        let sorted = ids.sorted()
        var chosen: ModelEntry?
        for id in sorted {
            if let entry = await regenerateTitleCandidates(sessionId: id).first { chosen = entry; break }
        }
        guard let entry = chosen else { throw titleFailure(-1, "No sub model available") }
        let allFolders = await ChatStore.shared.listFolders()
        var names: Set<String> = []
        let folders = allFolders.filter { names.insert($0.name.lowercased()).inserted }
        var folderLines: [String] = []
        for folder in folders {
            let members = await ChatStore.shared.sessionIdsInFolder(folder.id)
            var titles: [String] = []
            for id in members.prefix(3) {
                if let title = await ChatStore.shared.getSession(id)?.title { titles.append(title) }
            }
            folderLines.append(FolderSuggestPrompt.folderLine(name: folder.name, description: folder.desc, members: titles))
        }
        var sessionLines: [String] = []
        for id in sorted.prefix(20) {
            if let session = await ChatStore.shared.getSession(id) {
                sessionLines.append(FolderSuggestPrompt.sessionLine(title: session.title, category: session.category))
            }
        }
        guard !sessionLines.isEmpty else { throw titleFailure(-3, "No sessions found") }
        let response = try await requestTitleText(entry: entry, system: FolderSuggestPrompt.system,
            prompt: FolderSuggestPrompt.user(sessions: sessionLines, folders: folderLines), maxTokens: 256)
        guard let answer = FolderAnswer(response) else {
            throw titleFailure(-2, "Unparseable suggestion: \(response.prefix(200))")
        }
        if let merged = answer.mergeInto,
           let folder = folders.first(where: { $0.name.caseInsensitiveCompare(merged) == .orderedSame }) {
            return .merge(folderId: folder.id, folderName: folder.name)
        }
        guard !answer.newName.isEmpty else { throw titleFailure(-2, "Suggestion carried no folder name") }
        return .create(name: answer.newName, desc: answer.newDescription)
    }
}
