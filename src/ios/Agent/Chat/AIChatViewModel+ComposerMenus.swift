import Foundation

/// `[MentionPicker]` lines reconstruct a stuck mention menu from shared logs.
private let mentionLog = AppLogger(category: "MentionPicker")

// MARK: - `/` command menu

extension AIChatViewModel {
    typealias SlashCommand = Senko.SlashCommand

    /// The menu's rows for the current filter. Skills and MCP servers switched
    /// off for this chat (or globally, before the chat is saved) are left out.
    var filteredSlashCommands: [SlashCommand] {
        let sid = sessionId
        let skills = SkillStore.shared.userSkills
            .filter { skill in sid.map { SkillStore.shared.isEnabledForSession(skill.id, sessionId: $0) } ?? skill.isEnabled }
            .map { SlashCatalog.Skill(id: $0.id, name: $0.name, description: $0.description, version: "\($0.version)") }
        let servers = MCPStore.shared.userServers
            .filter { server in sid.map { MCPStore.shared.isEnabledForSession(server.id, sessionId: $0) } ?? server.enabled }
            .map { SlashCatalog.Server(id: $0.id, note: $0.note, isSTDIO: $0.isSTDIO) }
        return SlashCatalog.rows(filter: slashFilter, memoryEnabled: memoryEnabled, skills: skills, servers: servers,
                                 usage: slashFilter.isEmpty ? SlashUsage.load() : [:])
    }

    /// Runs on every composer edit. Closing leaves the last filter in place.
    func updateSlashMenuState() {
        if let filter = SlashTrigger.filter(for: inputText) {
            showSlashMenu = true
            slashFilter = filter
        } else {
            showSlashMenu = false
        }
        slashMenuSelectedIndex = -1
    }

    func slashMenuUp() {
        let count = filteredSlashCommands.count
        guard count > 0 else { return }
        slashMenuSelectedIndex = MenuCursor.up(from: slashMenuSelectedIndex, count: count)
    }

    func slashMenuDown() {
        let count = filteredSlashCommands.count
        guard count > 0 else { return }
        slashMenuSelectedIndex = MenuCursor.down(from: slashMenuSelectedIndex, count: count)
    }

    /// Return with the menu open: runs the highlighted row, if one is highlighted.
    func executeSelectedSlashCommand() -> Bool {
        let rows = filteredSlashCommands
        guard rows.indices.contains(slashMenuSelectedIndex) else { return false }
        executeSlashCommand(rows[slashMenuSelectedIndex])
        return true
    }

    /// Tab: fills "/<title> " from the highlighted row (or the first) without running it.
    func slashMenuAutocomplete() {
        let rows = filteredSlashCommands
        guard let index = MenuCursor.committed(slashMenuSelectedIndex, count: rows.count) else { return }
        fillComposer(with: rows[index])
    }

    /// Send pressed on a line that names a built-in command: runs it instead of sending.
    func tryExecuteInputAsSlashCommand() -> Bool {
        guard let command = SlashCatalog.builtin(typed: inputText) else { return false }
        executeSlashCommand(command)
        return true
    }

    func dismissSlashMenu() {
        inputText = ""
        closeSlashMenu()
    }

    func executeSlashCommand(_ command: SlashCommand) {
        SlashUsage.record(command.id, at: Date().timeIntervalSince1970)
        if command.isSkill || command.isMCP {
            fillComposer(with: command)
            return
        }
        dismissSlashMenu()
        switch command.id {
        case "compact":
            compactAll()
        case "memory":
            memoryEnabled.toggle()
            let enabled = memoryEnabled
            if let sid = sessionId {
                Task { await ChatStore.shared.setMemoryEnabled(sessionId: sid, enabled: enabled) }
            }
            appendSystemInfo("Memory writes \(enabled ? "enabled" : "disabled"). Reads are unaffected.", icon: "brain.head.profile")
        case "clear":
            clearChatConfirmRequested = true
        default:
            break
        }
    }

    /// Writing the text reopens the menu (it starts with "/"), so it closes after.
    private func fillComposer(with command: SlashCommand) {
        inputText = "/\(command.title) "
        closeSlashMenu()
        requestComposerFocusSignal.send()
    }

    private func closeSlashMenu() {
        showSlashMenu = false
        slashMenuSelectedIndex = -1
    }
}

// MARK: - `@` file mention menu

extension AIChatViewModel {
    /// Files matching the current filter, read fresh so index updates show up.
    var filteredMentionEntries: [FileMentionEntry] {
        let filter = mentionFilter
        let entries = FileMentionIndex.shared.matches(for: filter)
        #if DEBUG
        print("[MentionRead] filteredMentionEntries ACCESS filterLen=\((filter as NSString).length) count=\(entries.count)")
        #endif
        return entries
    }

    /// Runs on every edit and caret move: follows the `@` token under the
    /// caret, opening the menu on a new token and closing it when the caret
    /// leaves one. Never open together with the `/` menu.
    func updateMentionMenuState() {
        if showSlashMenu {
            if showMentionMenu {
                mentionLog.info("[MentionPicker] event=dismiss reason=slashMenuOpen show=true→false")
                dismissMentionMenu()
            }
            return
        }
        let length = (inputText as NSString).length
        let caret = min(max(inputCaret, 0), length)
        guard let token = MentionToken.at(caret: caret, in: inputText) else {
            // Only the open → closed edge is logged; most keystrokes land here.
            if showMentionMenu {
                mentionLog.info("[MentionPicker] event=dismiss reason=caretLeftAnchor inputLen=\(length) caretPos=\(caret)")
                dismissMentionMenu()
            }
            return
        }
        mentionAnchor = token.anchor
        mentionFilter = token.filter
        if showMentionMenu {
            // Typing narrowed the list: keep the highlight on a real row so Return commits one.
            let count = filteredMentionEntries.count
            if !(0..<count).contains(mentionSelectedIndex) {
                mentionSelectedIndex = MenuCursor.kept(mentionSelectedIndex, count: count)
            }
        } else {
            openMentionMenu(for: token, caret: caret)
        }
    }

    func dismissMentionMenu() {
        let wasShowing = showMentionMenu
        showMentionMenu = false
        mentionSelectedIndex = -1
        mentionFilter = ""
        mentionAnchor = -1
        if wasShowing { mentionLog.info("[MentionPicker] event=dismissed — menu closed and its state reset") }
    }

    func mentionMenuUp() {
        let count = filteredMentionEntries.count
        guard count > 0 else { return }
        mentionSelectedIndex = MenuCursor.up(from: mentionSelectedIndex, count: count)
    }

    func mentionMenuDown() {
        let count = filteredMentionEntries.count
        guard count > 0 else { return }
        mentionSelectedIndex = MenuCursor.down(from: mentionSelectedIndex, count: count)
    }

    /// Return with the menu open: inserts the highlighted file (or the first).
    @discardableResult
    func executeSelectedMention() -> Bool {
        let entries = filteredMentionEntries
        guard let index = MenuCursor.committed(mentionSelectedIndex, count: entries.count) else { return false }
        selectMention(entries[index])
        return true
    }

    /// Replaces the `@` token with "@<path> " and moves the caret after it.
    func selectMention(_ entry: FileMentionEntry) {
        guard mentionAnchor >= 0 else { return }
        let result = MentionToken.inserting(path: entry.linuxPath, at: mentionAnchor, in: inputText)
        mentionLog.info("[MentionPicker] event=select nameLen=\((entry.basename as NSString).length) pathLen=\((entry.linuxPath as NSString).length) candidatesAtSelect=\(self.filteredMentionEntries.count)")
        // Closed first, so the text change below doesn't reopen it on the inserted path.
        dismissMentionMenu()
        inputText = result.text
        pendingCaret = result.caret
    }

    /// The first row is highlighted so Return inserts the top match. The menu
    /// waits for an index scan to finish (at most 250 ms) so its entrance
    /// animation doesn't run while the rows are still filling in.
    private func openMentionMenu(for token: MentionToken, caret: Int) {
        mentionSelectedIndex = 0
        let index = FileMentionIndex.shared
        let entries = index.entries.count
        let scanning = index.isScanning
        mentionLog.info("[MentionPicker] event=trigger anchor=\(token.anchor) caretPos=\(caret) filterLen=\((token.filter as NSString).length) entries=\(entries) scanning=\(scanning) sid=\(self.sessionId ?? "<nil>")")
        if !scanning && entries > 0 {
            showMentionMenu = true
            mentionLog.info("[MentionPicker] event=present mode=immediate entries=\(entries)")
            index.refreshIfNeeded(sessionId: sessionId)
            return
        }
        index.refreshIfNeeded(sessionId: sessionId)
        guard index.isScanning else {
            showMentionMenu = true
            mentionLog.info("[MentionPicker] event=present mode=eager-empty entries=\(entries) scanning=false")
            return
        }
        mentionLog.info("[MentionPicker] event=present mode=deferred scanning=true awaiting scan-finish or 250ms grace")
        Task { @MainActor [weak self] in
            let started = Date()
            let deadline = started.addingTimeInterval(0.25)
            while FileMentionIndex.shared.isScanning {
                let left = deadline.timeIntervalSinceNow
                if left <= 0 { break }
                try? await Task.sleep(nanoseconds: UInt64(min(left, 0.03) * 1_000_000_000))
            }
            guard let self else { return }
            let waitMs = Int(Date().timeIntervalSince(started) * 1000)
            let stillScanning = FileMentionIndex.shared.isScanning
            let entriesNow = FileMentionIndex.shared.entries.count
            // The menu opens even when the token moved meanwhile; the drift is only logged.
            if self.mentionAnchor != token.anchor {
                mentionLog.info("[MentionPicker] event=deferredAnchorDrift waitMs=\(waitMs) anchorChanged from=\(token.anchor) to=\(self.mentionAnchor) stillScanning=\(stillScanning) entries=\(entriesNow)")
            }
            self.showMentionMenu = true
            mentionLog.info("[MentionPicker] event=presentDeferred waitMs=\(waitMs) stillScanning=\(stillScanning) entries=\(entriesNow)")
        }
    }
}
