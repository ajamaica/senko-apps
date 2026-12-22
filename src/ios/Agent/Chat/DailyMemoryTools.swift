import Foundation

extension AIChatViewModel {
    func executeMemoryWrite(from json: String) -> FileToolResult {
        guard memoryEnabled else {
            return FileToolResult(output: "Memory saving is disabled for this session. Use /memory to re-enable.", success: false)
        }
        guard let content = ToolArguments(json: json)?.string("content") else {
            return FileToolResult(output: "Error: Missing required 'content' parameter", success: false)
        }
        let now = Date(), root = Self.senkoMemoryPersistentDir
        let name = MemoryText.dailyFileName(now)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let destination = root.appendingPathComponent(name)
            // The guest can write this folder: never read or write through a link it left.
            // A file that is there but was not read (too large) is not rewritten from empty.
            let prior = try GuestFolderFile.textForUpdate(at: destination)
            try GuestFolderFile.write(Data((MemoryText.entry(content, at: now) + prior).utf8), to: destination)
            let day = (name as NSString).deletingPathExtension
            Task { await ChatStore.shared.markDirty(recordType: "MemoryDailyV2", recordId: day) }
            NotificationCenter.default.post(name: .memoryFilesDidChange, object: nil)
            let followUp = keepFollowUp(from: json, note: content, noteFile: name, now: now)
            return FileToolResult(output: "Memory saved to \(name) (\(content.count) chars)" + followUp, success: true)
        } catch let error as POSIXError where error.code == .EILSEQ {
            return FileToolResult(output: "Error: \(name) is not valid UTF-8 text, so the memory was not saved and the file was left as it is. Tell the user that this daily log needs to be fixed or removed in Settings > Memory.", success: false)
        } catch let error as POSIXError where error.code == .EFBIG {
            return FileToolResult(output: "Error: \(name) is too large to update, so the memory was not saved and the file was left as it is.", success: false)
        } catch {
            return FileToolResult(output: "Error saving memory: \(error.localizedDescription)", success: false)
        }
    }

    func executeMemoryGet(from json: String) -> FileToolResult {
        guard memoryEnabled else {
            return FileToolResult(output: "Memory is disabled for this session. Use /memory to re-enable, or open Settings to change the default.", success: false)
        }
        let args = ToolArguments(json: json)
        let root = Self.senkoMemoryPersistentDir
        let includeGlobal = (args?.string("scope") ?? "all") == "all"
        let global = GuestFolderFile.text(at: root.appendingPathComponent(MemoryText.globalFileName)) ?? ""
        let globalIsEmpty = global.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
            .filter { $0.hasSuffix(".md") && $0 != MemoryText.globalFileName }.sorted(by: >)
        if includeGlobal && !globalIsEmpty { names.insert(MemoryText.globalFileName, at: 0) }
        let note = includeGlobal && globalIsEmpty ? MemoryText.missingGlobalNote : ""
        let files = names.lazy.map { name in
            MemoryText.File(name: name, text: GuestFolderFile.text(at: root.appendingPathComponent(name)) ?? "")
        }
        let words = MemoryText.keywords(args?.string("keywords"))
        let output = names.isEmpty ? "No memory files found." :
            (words.isEmpty ? MemoryText.listing(files) : MemoryText.search(Array(files), keywords: words))
        return FileToolResult(output: note + output + waitingFollowUps(now: Date()), success: true)
    }

    /// Follow-ups are for chats the person started, while they want suggestions. Never for a locked chat, or with the
    /// app locked: a notification would show its words.
    var offersFollowUps: Bool {
        let lock = SessionLockStore.shared
        return sessionSource == nil && SuggestionSettings().enabledKinds.contains(.followUp)
            && !lock.appLockEnabled && !lock.isLocked(sessionId ?? "")
    }

    /// Keeps, replaces or cancels the follow-up that came with a saved note. Returns what to tell the model, if anything.
    private func keepFollowUp(from json: String, note: String, noteFile: String, now: Date) -> String {
        guard offersFollowUps, let sessionId, let arguments = ToolArguments(json: json) else { return "" }
        let given = SuggestionFollowUpRule.fields.filter {
            !(arguments.string($0) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !given.isEmpty else { return "" }
        let store = SuggestionFollowUpStore()
        if given == [SuggestionFollowUpRule.topicField] {
            store.remove(topic: SuggestionFollowUpRule.normalizedTopic(arguments.string(SuggestionFollowUpRule.topicField) ?? ""))
            return "\nFollow-up cancelled."
        }
        let spoken = messages.filter { $0.role == .user && !$0.isQueued }.map(\.content)
        switch SuggestionFollowUpRule.make(
            arguments: arguments.values, note: note, noteFile: noteFile, sessionId: sessionId, spoken: spoken,
            declined: SuggestionSettings().history.declinedTopics ?? [], waiting: store.all, now: now, calendar: .current) {
        case .success(let followUp):
            store.save(followUp)
            return "\nFollow-up set (\(followUp.topic)). \(SuggestionFollowUpRule.noPromise)"
        case .failure(let reason):
            return "\nNo follow-up was set: \(reason.rawValue). The note is saved; do not try again."
        }
    }

    /// Named in `memory_get`, so a later chat can cancel one that no longer applies.
    private func waitingFollowUps(now: Date) -> String {
        guard offersFollowUps else { return "" }
        let waiting = SuggestionFollowUpStore().all.filter { $0.fireAt > now }
        guard !waiting.isEmpty else { return "" }
        return "\n\n[Follow-ups waiting; cancel one with memory_write if it no longer applies]\n"
            + waiting.map { "- \($0.topic): \($0.text)" }.joined(separator: "\n")
    }

    /// `limit`: at most this many characters of the file, for a small window.
    nonisolated static func loadGlobalMemoryFragment(limit: Int? = nil) -> String? {
        guard let text = GuestFolderFile.text(at: senkoMemoryPersistentDir.appendingPathComponent(MemoryText.globalFileName)),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return MemoryText.globalFragment(limit.map { String(text.prefix($0)) } ?? text)
    }

    /// The last three days that have notes. With `limit`, for a small window:
    /// only the newest of those days, and its newest notes within that many
    /// characters, to the end of a line.
    nonisolated static func loadRecentDailyMemoryFragment(limit: Int? = nil) -> String? {
        let now = Date(), calendar = Calendar.current
        var fragments: [String] = []
        for days in 0..<30 {
            guard fragments.count < (limit == nil ? 3 : 1) else { break }
            guard let date = calendar.date(byAdding: .day, value: -days, to: now) else { continue }
            let name = MemoryText.dailyFileName(date)
            guard var text = GuestFolderFile.text(at: senkoMemoryPersistentDir.appendingPathComponent(name)),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            if let limit { text = MemoryText.newest(text, characters: limit) }
            fragments.append(MemoryText.dailyFragment(text, day: (name as NSString).deletingPathExtension, daysAgo: days))
        }
        // A limit is for the window that also goes without memory_get.
        return fragments.isEmpty ? nil : MemoryText.recentFragment(fragments, searchable: limit == nil)
    }
}
