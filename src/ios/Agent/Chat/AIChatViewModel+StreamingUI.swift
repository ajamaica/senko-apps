import Foundation

private let logger = AppLogger(category: "AIChatVM")

// MARK: - Streaming text and the message list's update windows

extension AIChatViewModel {
    /// Streamed text goes straight into its block, unless list updates are
    /// suspended (scrolling on old iOS, a sheet over the chat, a session
    /// switch): then it waits, newest per block, for the resume.
    func setStreamingTextBlockContent(msgIdx: Int, blockIdx: Int, text: String, parsedMarkdown: MarkdownContent?,
                                      cacheAttributedString final: Bool, requestScroll: Bool) {
        guard messages.indices.contains(msgIdx), messages[msgIdx].blocks.indices.contains(blockIdx) else { return }
        let message = messages[msgIdx]
        let block = message.blocks[blockIdx]
        // The hang logger keeps the latest text so a stall can be matched to what was on screen.
        #if DEBUG
        StreamingHangLogger.shared.recordStreamingFlush(messageId: message.id, blockId: block.id, text: text, finalFlush: final)
        #endif
        guard !streamingUIUpdatesSuspended else {
            logger.info("[StreamText] DEFERRED — uiSuspended=true text len=\(text.count) cacheAttr=\(final) blockId=\(block.id)")
            deferredTextUpdates.hold(.init(messageId: message.id, blockId: block.id, text: text,
                                           parsedMarkdown: parsedMarkdown, cacheAttributedString: final))
            return
        }
        applyStreamingText(text, to: block, parsedMarkdown: parsedMarkdown, final: final)
        if requestScroll { followBottomIfNearBottom() }
    }

    /// New content: the chat screen's list follows it when near the bottom (the scroll signal); an embedded list
    /// decides by its own position (the follow signal, sent when the chat screen's flag says no).
    func followBottomIfNearBottom() {
        if isNearBottom { scrollToBottomSignal.send() } else { embeddedFollowBottomSignal.send() }
    }

    /// Text held while suspended, into blocks still on screen.
    func flushDeferredStreamingTextUpdateIfNeeded() {
        guard !deferredTextUpdates.isEmpty else { return }
        for update in deferredTextUpdates.takeAll() {
            guard let block = messages.first(where: { $0.id == update.messageId })?.blocks.first(where: { $0.id == update.blockId }) else { continue }
            applyStreamingText(update.text, to: block, parsedMarkdown: update.parsedMarkdown, final: update.cacheAttributedString)
        }
        followBottomIfNearBottom()
    }

    /// A block that goes from empty to text gets its cell resized (the
    /// hosting cell can otherwise keep a zero height).
    private func applyStreamingText(_ text: String, to block: AssistantBlock, parsedMarkdown: MarkdownContent?, final: Bool) {
        let wasEmpty = block.content.isEmpty
        block.content = text
        if let parsedMarkdown {
            block.cachedMarkdown = parsedMarkdown
        } else if block.cachedMarkdown == nil {
            block.cachedMarkdown = MarkdownContent(prepareMarkdownForRender(text))
        }
        if final { cacheAttributedString(for: block) }

        guard wasEmpty, !text.isEmpty else { return }
        var found: (owner: ChatMessage, index: Int)?
        for message in messages {
            if let at = message.blocks.firstIndex(where: { $0 === block }) {
                found = (message, at)
                break
            }
        }
        guard let (owner, index) = found else { return }
        let before = index > 0 ? ToolStatusLine.name(owner.blocks[index - 1].kind) : "none"
        logger.info("[StreamText] FILLED — block[\(index)] went from empty to \(text.count) chars, previous block kind=\(before)")
        blockContentFilledSignal.send((messageId: owner.id, blockId: block.id))
    }

    /// The rendered text of a finished block, with its parsed markdown kept
    /// too so scrolling never parses it again.
    func cacheAttributedString(for block: AssistantBlock) {
        guard !block.content.isEmpty else { return }
        let content = block.cachedMarkdown ?? MarkdownContent(prepareMarkdownForRender(block.content))
        block.cachedMarkdown = content
        block.cachedAttributedString = autoreleasepool { renderMarkdownBlocks(content.blocks, sessionId: sessionId) }
    }

    // MARK: Suspension

    /// Resuming applies the held text first, then lets the list rebuild what
    /// it held back, then publishes (tool blocks changed in place don't
    /// publish by themselves).
    func setStreamingUIUpdatesSuspended(_ suspended: Bool) {
        guard streamingUIUpdatesSuspended != suspended else { return }
        let stack = Thread.callStackSymbols
        let caller = stack.count >= 2 ? Self.shortFrame(stack[1]) : "unknown"
        logger.info("[StreamText] \(suspended ? "SUSPEND" : "RESUME") list updates sid=\(sessionId?.prefix(8) ?? "nil") caller=\(caller)")
        guard !suspended else {
            streamingUIUpdatesSuspended = true
            return
        }
        // Held text goes in while the flag is still set; the list hears of the resume after.
        flushDeferredStreamingTextUpdateIfNeeded()
        clearStreamingUIUpdatesSuspended()
        objectWillChange.send()
    }

    /// The outgoing chat of a session switch: its views are being torn down
    /// on the render thread, and changing them then can crash SwiftUI
    /// (FB13213926), so nothing is published and text is held until the
    /// switch is over.
    func setSuspendedForTransition(_ suspended: Bool) {
        guard transitionSuspended != suspended else { return }
        transitionSuspended = suspended
        if suspended {
            streamingUIUpdatesSuspended = true
            return
        }
        flushDeferredStreamingTextUpdateIfNeeded()
        clearStreamingUIUpdatesSuspended()
        objectWillChange.send()
    }

    /// Every manual publish on a streaming path goes through here. A
    /// suspended chat is off screen and redraws in full when shown.
    func publishUnlessTransitioning() {
        if !transitionSuspended { objectWillChange.send() }
    }

    /// The one place the flag goes off: the list hears about it, and a
    /// redraw held back at the end of a turn happens now.
    private func clearStreamingUIUpdatesSuspended() {
        guard streamingUIUpdatesSuspended else { return }
        streamingUIUpdatesSuspended = false
        onStreamingUIUpdatesResumed?()
        guard needsSnapshotReloadOnResume else { return }
        needsSnapshotReloadOnResume = false
        logger.info("[BlocksLost] REPLAY retrySnapshot — list updates resumed. sid=\(sessionId?.prefix(8) ?? "nil") blocks=\(messages.reduce(0) { $0 + $1.blocks.count }) lastBlocks=\(messages.last?.blocks.count ?? 0) msgCount=\(messages.count)")
        retrySnapshotReloadSignal.send()
    }

    /// Coming back to a session whose turn ended while another was shown:
    /// the held redraw, on the next turn of the main queue, once the
    /// newly mounted list is listening.
    func consumeDeferredSnapshotIfNeeded() {
        logger.info("[BlocksLost] consumeDeferred onAppear-reuse sid=\(sessionId?.prefix(8) ?? "nil") vm=\(vmInstanceId) needsFlag=\(needsSnapshotReloadOnResume)")
        guard needsSnapshotReloadOnResume else { return }
        needsSnapshotReloadOnResume = false
        logger.info("[BlocksLost] REPLAY retrySnapshot — onAppear reuse consumed deferred. sid=\(sessionId?.prefix(8) ?? "nil") msgCount=\(messages.count)")
        DispatchQueue.main.async { [weak self] in self?.retrySnapshotReloadSignal.send() }
    }

    /// A call-stack frame as just its function name, for the suspend trace.
    private static func shortFrame(_ frame: String) -> String {
        let fields = frame.split(separator: " ")
        guard fields.count >= 4 else { return frame.trimmingCharacters(in: .whitespaces) }
        let symbol = fields[3...].joined(separator: " ")
        let name = symbol.split(separator: "+").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? symbol
        return String(name.prefix(80))
    }

    // MARK: Thinking level

    /// Kept with the session, or here until the session exists.
    func setThinkingLevel(_ level: ThinkingLevel) {
        let picked = ThinkingLevelChoice.picked(level, ceiling: resolveCurrentEntry()?.effectiveMaxThinkingLevel)
        if let sessionId {
            var config = ProviderConfigStore.shared.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
            config.thinkingLevel = picked
            ProviderConfigStore.shared.setInferenceConfig(config, for: sessionId)
        } else {
            pendingThinkingLevel = picked
        }
        if !transitionSuspended { objectWillChange.send() }
    }

    /// The session's level (else the one picked before it existed, else the
    /// default group's) as the current model will receive it.
    var currentThinkingLevel: ThinkingLevel {
        let store = ProviderConfigStore.shared
        let stored = sessionId.flatMap { store.inferenceConfig(for: $0)?.thinkingLevel }
            ?? pendingThinkingLevel
            ?? store.defaultPrimaryGroupId.flatMap { store.group(for: $0)?.defaultThinkingLevel }
            ?? .off
        guard stored.isEnabled else { return stored }
        let entry = resolveCurrentEntry()
        return ThinkingLevelChoice.effective(stored, ceiling: entry?.effectiveMaxThinkingLevel,
                                             offered: entry?.selectableThinkingLevels ?? [])
    }

    /// Saves a level picked before the first send. Off isn't saved: the
    /// session config can't tell it from "not set", so the group default
    /// applies. True when a level was saved, so binding the new session
    /// doesn't replace it with the group default.
    @discardableResult
    func flushPendingThinkingLevel() -> Bool {
        guard let pending = pendingThinkingLevel, pending != .off, let sessionId else { return false }
        var config = ProviderConfigStore.shared.inferenceConfig(for: sessionId) ?? SessionInferenceConfig()
        config.thinkingLevel = pending
        ProviderConfigStore.shared.setInferenceConfig(config, for: sessionId)
        pendingThinkingLevel = nil
        return true
    }

    // MARK: Small helpers

    /// Plays the first auto-play audio link in a reply (works in the
    /// background too, for Shortcuts runs).
    static func triggerAutoPlayAudio(in text: String) {
        guard let url = AutoPlayLink.firstURL(in: text) else { return }
        let globalFolders = ["memory": senkoMemoryPersistentDir, "skills": senkoSkillsPersistentDir, "shared": senkoSharedPersistentDir]
        let sessionFolder = activeSessionId.map { senkoPersistentBase.appendingPathComponent($0, isDirectory: true) }
        let found = url.scheme == "senko" ? AutoPlayLink.file(for: url, globalFolders: globalFolders, sessionFolder: sessionFolder) : url
        // A local file plays only when it passes the chat-folder check, as a picture or a sound card would.
        guard let found, let file = checkedMediaLinkForNativeText(found, sessionId: activeSessionId) else {
            logger.warning("⏵ auto_play: could not resolve the link")
            return
        }
        guard mediaLinkNeedsOffMainCheck(file) else {
            logger.info("⏵ auto_play: triggering playback (\(file.pathExtension))")
            autoPlayHandler(file)
            return
        }
        // A Files or iCloud link had only a first look on this thread: the full check runs off it, then it plays.
        let chat = activeSessionId
        DispatchQueue.global(qos: .userInitiated).async {
            guard let checked = checkedMediaLinkOffMain(file, sessionId: chat) else { return }
            DispatchQueue.main.async {
                logger.info("⏵ auto_play: triggering playback (\(checked.pathExtension))")
                autoPlayHandler(checked)
            }
        }
    }

    static func detectImageMime(_ data: Data) -> String { ImageMime.detect(data) }

    /// A note in the chat that the model never sees.
    func appendSystemInfo(_ text: String, icon: String) {
        let note = ChatMessage(role: .systemInfo, content: text)
        note.systemIcon = icon
        messages.append(note)
    }
}
