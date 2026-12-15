import Foundation
import UIKit

private let logger = AppLogger(category: "AIChatVM")

/// Executes the tool calls of one model reply. `ToolCallExecutor` is the real
/// one; tests substitute their own through `AIChatViewModel.toolCallExecutorOverride`.
@MainActor
protocol ToolCallExecuting {
    func execute(_ calls: [TurnStreamResult.ToolEntry], msgIdx: Int,
                 tools: [AgentToolDefinition]) async -> ToolBatchResult
}

/// What a batch of tool calls produced, in tool-call order.
struct ToolBatchResult {
    /// One `.toolResult` per call, then an optional image-budget reminder.
    var parts: [AgentContentPart] = []
    /// Snapshots to persist with the tool-result row, by tool-call id.
    var snapshots: [String: (toolName: String, snapshot: ToolSnapshot)] = [:]
    /// Snapshot items for the tool detail list, in call order.
    var snapshotItems: [ToolSnapshotItem] = []
    /// True when any call was cancelled by the user.
    var cancelled = false
}

extension TokenUsage {
    /// Folds one request's usage into the turn's, as documented on
    /// `TokenUsage`: token counts keep the turn's peak, cache numbers and the
    /// context size are the latest request's.
    mutating func absorbRequest(_ request: TokenUsage) {
        inputTokens = max(inputTokens, request.inputTokens)
        outputTokens = max(outputTokens, request.outputTokens)
        cacheCreationTokens = request.cacheCreationTokens
        cacheReadTokens = request.cacheReadTokens
        latestContextTokens = request.latestContextTokens
    }
}

/// How asking the model for one reply ended.
private enum ReplyOutcome {
    case reply(TurnStreamResult)
    /// Go round again without using up an iteration (context compaction).
    case again
    /// The run's message left `messages`; the reply has nowhere to land.
    case gone
    /// The provider rejected the context again after a compaction: nothing
    /// left to fold, so the loop stops with the exhausted notice.
    case contextExhausted
}

extension TurnStreamResult {
    /// No text, no tool call and no reasoning, without the stream having
    /// been cut, hitting the token limit or being declined. A refusal is
    /// deterministic, so retrying it only burns tokens
    /// [T-ios-fable5-empty-response].
    var isEmptyReply: Bool {
        assistantText.isEmpty && toolEntries.isEmpty && (reasoningContent ?? "").isEmpty
            && stopReason != .maxTokens && stopReason != .refusal
    }

    /// The part of `assistantText` that read-aloud has not reached.
    var unspokenTail: String {
        guard spokenTextOffset < assistantText.count else { return "" }
        let start = assistantText.index(assistantText.startIndex, offsetBy: spokenTextOffset)
        return String(assistantText[start...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One run of the agent loop for a view model: request → stream → tool calls
/// → tool results → next request, until the model answers without calling a
/// tool, the user stops it, or a limit is reached.
///
/// The runner owns the loop's bookkeeping (the assistant message it writes
/// into, the committed-block boundary, the active provider and group) and
/// works on the view model's published state directly. The model is reached
/// through the view model's provider factory and retry/fallback helpers, and
/// tool calls through a `ToolCallExecuting`.
@MainActor
final class AgentTurnRunner {
    /// The assistant notice a send gets when no model is set up; the Ask Senko panel's Settings route keys off it.
    nonisolated static var noModelNotice: String { AppLocalized("No model configured. Add a provider in Settings.") }

    /// How one loop iteration ended.
    private enum Step {
        /// Go on to the next iteration; the iteration counts against the limit.
        case next
        /// Go on, but disarm the turn-limit notice for the rest of the run
        /// (a queued prompt started after a finished reply).
        case nextDisarmingLimit
        /// Go on without using up an iteration (compaction, context recovery).
        case again
        /// Stop the loop. `atLimit` keeps the turn-limit notice armed.
        case stop(atLimit: Bool = false)
    }

    /// The caller name the context estimate logs carry (`[CompactDiag]`).
    private static let diagCaller = "runAgentLoop(resumingAt:committedBlocks:)"

    private unowned let vm: AIChatViewModel
    private let executor: ToolCallExecuting
    private let resumeIndex: Int?
    private let resumeBlocks: Int?

    // Route: which entry and provider serve the requests.
    private var entry: ModelEntry!
    private var provider: (any AgentProvider)!
    private var activeGroupId: String?
    private var activeEntryId: String?
    /// The model the loop started with; requests keep using it for limits.
    private var activeModel: LLMModel!
    private var tools: [AgentToolDefinition] = []
    private var systemPrompt = ""

    // Position: the assistant message this run writes into.
    private var msgIdx = 0
    private var runMsgId = UUID()
    /// Blocks `[0, committed)` of the message are in the history and the DB.
    private var committed = 0 {
        didSet { vm.committedBlockCount = committed }
    }
    private var turnUsage = TokenUsage()

    // Limits.
    private var turnCount = 0
    /// Compactions made for the estimate's sake since the last tool round.
    /// The budget (`maxInLoopCompactions`) bounds compacting with nothing new
    /// in between; a tool round resets it, as it does the flags below: a
    /// heavy run (a video render, an image series, a long document edit)
    /// legitimately needs one compaction per round for many rounds, and past
    /// a per-run budget each of those rounds paid a rejected request first.
    private var compactions = 0
    /// The context estimate of the request in flight.
    private var requestEstimate = 0
    private var forceCompaction = false
    /// A provider rejection gets one rescue compaction. A tool round after
    /// it re-arms the rescue: the round added stored history the next
    /// rejection's compaction can fold. Only a rejection right after a
    /// rescue, with nothing new to fold, ends the run.
    private var recoveredContextRejection = false
    /// A compaction since the last tool round could not bring the request
    /// under the compact threshold (or found nothing to fold): the estimate
    /// no longer asks for one and requests go out as they are. A provider
    /// rejection still gets its one forced compaction: the threshold sits
    /// below the provider's limit, so folding older history can make a
    /// rejected request fit. A tool round clears it: new stored history is
    /// new material to fold, and `compactionCanRelieve` judges it afresh.
    private var compactionCannotRelieve = false
    /// The run stopped on `maxAgentTurns` (or an exit that keeps that notice).
    private(set) var endedAtTurnLimit = false
    /// The final reply carries an error on its bubble (dropped stream,
    /// truncation, refusal, empty answer).
    private(set) var endedWithReplyError = false

    init(vm: AIChatViewModel, executor: ToolCallExecuting, resumingAt resumeIndex: Int?, committedBlocks: Int?) {
        self.vm = vm
        self.executor = executor
        self.resumeIndex = resumeIndex
        self.resumeBlocks = committedBlocks
    }

    // MARK: - Run

    func run() async throws {
        // REPRO-DIAG: one "round" per loop run; grep `ROUND \d+` to slice logs.
        let round = AIChatViewModel.bumpDiagRound()
        AppLogger(category: "RoundMarker").warning("══════════════ ROUND BEGIN \(round) ══════════════ vm=\(vm.vmInstanceId) session=\(vm.sessionId ?? "nil") history=\(vm.agentHistory.count) resuming=\(resumeIndex != nil)")
        defer { AppLogger(category: "RoundMarker").warning("══════════════ ROUND END \(round) ════════════════ vm=\(vm.vmInstanceId) session=\(vm.sessionId ?? "nil") history=\(vm.agentHistory.count) estimated ~\(vm.estimateContextTokens(Self.diagCaller)) tokens") }
        logger.info("🔄SESSION [vm=\(vm.vmInstanceId)] runAgentLoop START session=\(vm.sessionId ?? "nil") history=\(vm.agentHistory.count) resuming=\(resumeIndex != nil)")
        defer { logger.info("🔄SESSION [vm=\(vm.vmInstanceId)] runAgentLoop END session=\(vm.sessionId ?? "nil") history=\(vm.agentHistory.count) estimated ~\(vm.estimateContextTokens(Self.diagCaller)) tokens") }

        guard await prepare() else { return }

        // A counted loop is the backstop against tool cycles that slip past
        // ToolLoopDetector. Only running out of iterations arms the notice:
        // every other exit says so explicitly.
        var atLimit = true
        loop: while turnCount < AIChatViewModel.maxAgentTurns {
            switch try await iterate() {
            case .next:
                turnCount += 1
            case .nextDisarmingLimit:
                turnCount += 1
                atLimit = false
            case .again:
                continue
            case .stop(let limit):
                turnCount += 1
                atLimit = limit
                break loop
            }
        }
        finish(atTurnLimit: atLimit)
    }

    // MARK: - Setup

    /// Resolves the route, builds the prompt, places the assistant message
    /// and repairs the history. False when no model is configured.
    private func prepare() async -> Bool {
        let started = CFAbsoluteTimeGetCurrent()
        // [T-ios-empty-after-toolresult-reminder] One reminder retry per run.
        vm.didInjectEmptyToolReminderThisRun = false

        guard let entry = vm.resolveCurrentEntry() else {
            let notice = ChatMessage(role: .assistant, content: "", blocks: [])
            notice.error = Self.noModelNotice
            vm.messages.append(notice)
            return false
        }
        self.entry = entry
        provider = await vm.makeAgentProvider(for: entry)
        if let gemini = provider as? GeminiAgentProvider, !vm.pendingThoughtSignatures.isEmpty {
            gemini.restoreToolCallMetadata(vm.pendingThoughtSignatures)
            vm.pendingThoughtSignatures = [:]
        }
        activeEntryId = entry.id
        activeGroupId = Self.fallbackGroup(for: entry, sessionId: vm.sessionId)
        tools = vm.makeAgentTools()
        activeModel = ProviderConfigStore.shared.entry(for: entry.id)?.model ?? vm.selectedModel
        // [T-memory-enabled-new-session-bug DIAG] The value memory injection keys off.
        AppLogger(category: "MemDiag").info("[MemDiag] inject-decision sid=\(vm.sessionId?.prefix(8) ?? "nil") vm.memoryEnabled=\(vm.memoryEnabled)")
        // A Code conversation's prompt carries no memory, skills or MCP notes: decided by its stored kind, failing closed.
        vm.promptIsCodeConversation = await vm.isCodeConversation()
        systemPrompt = vm.agentSystemPrompt(for: activeModel)
        vm.requestOverheadTokens = ContextTokenEstimate.requestOverhead(systemPrompt: systemPrompt, tools: tools)
        logger.info("⏱️ [runAgentLoop] prompt build elapsed=\(String(format: "%.1f", (CFAbsoluteTimeGetCurrent() - started) * 1000))ms history=\(vm.agentHistory.count)")
        await Task.yield()

        if let resumeIndex {
            msgIdx = resumeIndex
            let inBounds = resumeIndex >= 0 && resumeIndex < vm.messages.count
            let role = inBounds ? (vm.messages[resumeIndex].role == .assistant ? "assistant" : "user") : "OOB"
            let blocks = inBounds ? vm.messages[resumeIndex].blocks.count : -1
            AppLogger(category: "RetryDiag").info("[RetryDiag] runAgentLoop RESUME existingMsgIdx=\(resumeIndex) role=\(role) blocks=\(blocks) committedBlocks=\(resumeBlocks ?? -1) messagesCount=\(vm.messages.count)")
        } else {
            vm.messages.append(ChatMessage(role: .assistant, content: "", blocks: []))
            msgIdx = vm.messages.count - 1
        }
        // The message is re-found by id whenever `messages` may have changed
        // (delete, reload, compaction) instead of trusting the index.
        runMsgId = msgIdx < vm.messages.count ? vm.messages[msgIdx].id : UUID()
        committed = resumeBlocks ?? 0

        logger.info("📐 Context baseline: agentHistory=\(vm.agentHistory.count) msgs, estimated ~\(vm.estimateContextTokens(Self.diagCaller)) tokens, turnUsage.latestContextTokens=\(turnUsage.latestContextTokens) (model window: \(ProviderConfigStore.shared.entry(for: entry.id)?.model.contextWindowTokens ?? 0))")

        // A reply cut mid-stream can carry tool calls with partial arguments;
        // answering them gets a 400, so the model retries from the turn before.
        if let last = vm.agentHistory.last, last.role == .assistant, last.isInterrupted {
            vm.agentHistory.removeLast()
            logger.warning("Dropped interrupted assistant message with partial tool_use(s) — will retry from previous turn")
        }
        // [T-ios-retry-orphan-toolresult] The pairing as it arrived, before repair.
        vm.dumpHistoryPairing("runAgentLoop-entry (pre-orphan-scan)")
        await Task.yield()
        AgentHistorySanitizer.repairToolPairing(&vm.agentHistory, logger: logger)
        logger.info("⏱️ [runAgentLoop] setup complete elapsed=\(String(format: "%.1f", (CFAbsoluteTimeGetCurrent() - started) * 1000))ms (prompt+orphanScan)")
        await Task.yield()
        return true
    }

    /// The group whose members back this run up. A session bound to a group
    /// uses it; a session with no binding at all (e.g. synced without its
    /// binding row) uses the default group when the entry belongs to it. An
    /// explicit direct-entry binding is a user pin and never falls back.
    static func fallbackGroup(for entry: ModelEntry, sessionId: String?) -> String? {
        let store = ProviderConfigStore.shared
        let binding = sessionId.flatMap { store.binding(for: $0) }
        if case .group(let groupId, _)? = binding?.primarySource { return groupId }
        guard binding == nil, let groupId = store.defaultPrimaryGroupId,
              store.group(for: groupId)?.memberEntryIds.contains(entry.id) == true else { return nil }
        return groupId
    }

    // MARK: - One iteration

    private func iterate() async throws -> Step {
        // [LoopHeartbeat] (#181) Pins the iteration a wedged loop died in.
        logger.info("[LoopHeartbeat] turnCount=\(turnCount) session=\(vm.sessionId ?? "nil") time=\(AIChatViewModel.diagTimestamp(Date()))")
        try Task.checkCancellation()
        if let sid = vm.sessionId, !vm.isEmbedded {
            SessionActivityTracker.shared.updateLoopIteration(sid, iteration: turnCount + 1)
        }
        reanchorMessage()

        // Old images become placeholders first, then old tool output moves to
        // files when the context is close to full.
        vm.trimOldImagesFromHistory()
        let routeModel = ProviderConfigStore.shared.entry(for: activeEntryId ?? "")?.model ?? vm.selectedModel
        vm.offloadContextIfNeeded(model: routeModel, lastContextTokens: turnUsage.latestContextTokens)
        if let step = await guardContext() { return step }
        // What the estimate makes of the request about to go out, to set
        // beside the provider's count of it (`account`).
        requestEstimate = vm.estimateContextTokens(Self.diagCaller)

        CrashReporter.shared.setLastAPI(provider: provider.name, model: routeModel.id)
        logger.info("Calling \(provider.name) API (streaming) with \(vm.agentHistory.count) messages")
        // [StreamDiag] (#181) Request sequence, matched by the STALL line.
        AIChatViewModel.diagRequestSeq &+= 1
        let requestSeq = AIChatViewModel.diagRequestSeq
        logger.info("[StreamDiag] req#\(requestSeq) DISPATCH turnCount=\(turnCount) session=\(vm.sessionId ?? "nil") provider=\(provider.name) model=\(routeModel.id) messages=\(vm.agentHistory.count) at=\(AIChatViewModel.diagTimestamp(Date()))")
        #if DEBUG
        traceRequest()
        let iterationStart = Date()
        AgentRequestTrace.shared.step("streamAgentMessage.call", detail: "maxTokens=\(provider.defaultMaxTokens)")
        #endif

        let streamStart = Date()
        let entryBefore = activeEntryId
        vm.fallbackReasons.removeAll()
        let outcome: ReplyOutcome
        do {
            outcome = try await requestReply(entryBefore: entryBefore, requestSeq: requestSeq, streamStart: streamStart)
        } catch {
            if !(error is CancellationError) { markCutOff() }
            throw error
        }
        let reply: TurnStreamResult
        switch outcome {
        case .reply(let value):
            reply = value
        case .again:
            return .again
        case .gone:
            logger.warning("⚠️ Agent loop: assistant message id=\(runMsgId) left messages during the request (count=\(vm.messages.count)) — stopping")
            return .stop()
        case .contextExhausted:
            return contextExhausted()
        }
        account(reply, streamedFor: Date().timeIntervalSince(streamStart))
        renderFinalText(reply.assistantText)
        AIChatViewModel.triggerAutoPlayAudio(in: reply.assistantText)
        #if DEBUG
        logger.debug("📊 Turn usage — in: \(turnUsage.inputTokens), out: \(turnUsage.outputTokens), cache_create: \(turnUsage.cacheCreationTokens), cache_read: \(turnUsage.cacheReadTokens)")
        LastAPIRequestBody.shared.updateLatest(
            usage: CapturedUsage(
                inputTokens: reply.iterationUsage.inputTokens,
                outputTokens: reply.iterationUsage.outputTokens,
                cacheCreationTokens: reply.iterationUsage.cacheCreationTokens,
                cacheReadTokens: reply.iterationUsage.cacheReadTokens
            ),
            durationMs: Int(Date().timeIntervalSince(iterationStart) * 1000)
        )
        #endif
        vm.generateSessionTitleIfNeeded(toolEntries: reply.toolEntries.map { (name: $0.name, args: $0.args) })

        guard msgIdx >= 0, msgIdx < vm.messages.count else {
            logger.error("⚠️ Agent loop: msgIdx \(msgIdx) out of bounds after streaming, breaking")
            return .stop()
        }
        // Text held back while streaming updates were suspended must reach the
        // blocks before they are read for the history and the DB.
        vm.flushDeferredStreamingTextUpdateIfNeeded()

        let (assistant, historyIndex) = commitReply(reply)
        let signatures = reply.toolEntries.reduce(into: [String: String]()) { map, call in
            if let signature = call.metadata?.thoughtSignature { map[call.id] = signature }
        }
        if reply.toolEntries.isEmpty {
            return await finishReply(reply, assistant: assistant, historyIndex: historyIndex, signatures: signatures)
        }
        return await runTools(reply, assistant: assistant, historyIndex: historyIndex, signatures: signatures)
    }

    /// [T-ios-inloop-compact-freeze] Finds the run's message again after
    /// `messages` changed under the loop. A reload rebuilds the array from the
    /// DB: the trailing assistant message then holds what this run already
    /// persisted, so it is adopted with all its blocks committed. With no
    /// assistant to adopt, a fresh one keeps the rest of the turn visible.
    private func reanchorMessage() {
        guard msgIdx < 0 || msgIdx >= vm.messages.count || vm.messages[msgIdx].id != runMsgId else { return }
        if let found = vm.messages.firstIndex(where: { $0.id == runMsgId }) {
            AppLogger(category: "BlocksLost").warning("[BlocksLost] LOOP-RESYNC msgIdx \(msgIdx)→\(found) after external messages mutation (count=\(vm.messages.count))")
            msgIdx = found
        } else if let last = vm.messages.indices.last, vm.messages[last].role == .assistant {
            AppLogger(category: "BlocksLost").warning("[BlocksLost] LOOP-REBIND msgIdx \(msgIdx)→\(last) — streaming message instance gone, adopting trailing assistant (count=\(vm.messages.count))")
            msgIdx = last
            runMsgId = vm.messages[last].id
            committed = vm.messages[last].blocks.count
        } else {
            AppLogger(category: "BlocksLost").warning("[BlocksLost] LOOP-REAPPEND — streaming message gone and no trailing assistant (count=\(vm.messages.count)); appending fresh assistant message")
            vm.messages.append(ChatMessage(role: .assistant, content: "", blocks: []))
            msgIdx = vm.messages.count - 1
            runMsgId = vm.messages[msgIdx].id
            committed = 0
        }
    }

    /// The reply was cut off for good (the error ends the loop). When the
    /// failed stream had already put output on screen, the reply is an
    /// interrupted turn: the bubble counts the interruption and the session
    /// offers Resume — the state `InterruptedTail` gives the same session on
    /// reload. The partial reply stays out of the history (it is never
    /// committed), so Resume re-asks from the last complete turn.
    private func markCutOff() {
        guard let index = locateRunMessage() else { return }
        let message = vm.messages[index]
        let tail = message.blocks.dropFirst(min(committed, message.blocks.count))
        guard tail.contains(where: { $0.kind != .info }) else { return }
        message.streamInterruptCount += 1
        vm.canResume = true
        logger.info("[StreamEnd] reply cut off after output — interrupts=\(message.streamInterruptCount), Resume offered")
    }

    /// True when the run's message is no longer in `messages` and no
    /// assistant message took its place (a reload rebuilds it at the same
    /// index, which the next iteration adopts).
    private var messageIsGone: Bool {
        locateRunMessage() == nil && !(msgIdx >= 0 && msgIdx < vm.messages.count && vm.messages[msgIdx].role == .assistant)
    }

    /// The index of the run's message, re-found by id; nil when it is gone.
    private func locateRunMessage() -> Int? {
        vm.messages.firstIndex(where: { $0.id == runMsgId })
    }

    private var indexIsStale: Bool {
        msgIdx < 0 || msgIdx >= vm.messages.count || vm.messages[msgIdx].id != runMsgId
    }

    // MARK: - Context guard

    /// [T-chat-auto-compact-inloop] The send-time context check doesn't cover
    /// a turn that grows through many tool rounds. Near capacity the loop
    /// compacts in place (without using up an iteration).
    ///
    /// A compaction that could not bring the request under the threshold —
    /// the kept recent turns, prompt and tool schemas alone reach it — is
    /// neither attempted nor repeated for the estimate's sake: the request
    /// goes out as it is and the model judges whether it fits. Compacting
    /// anyway used to fold one new message, then hit "already compacted"
    /// twice and stop the run as exhausted within seconds. The same goes
    /// once the run has spent `maxInLoopCompactions` on the estimate's
    /// behalf: stopping there left the run waiting for the user's next
    /// message, whose send then compacted and carried on.
    ///
    /// A rejection by the provider is different: the compact threshold sits
    /// below the provider's limit, so folding older history can still make
    /// the rejected request fit. It gets one compaction of whatever is there,
    /// budget or not (`recoverFromContextRejection` allows one per rejection
    /// that new tool rounds separate); when that finds nothing to fold, the
    /// run stops with a resumable notice. Nil means go ahead.
    private func guardContext() async -> Step? {
        let forced = forceCompaction
        forceCompaction = false
        let check = forced ? ContextPolicy.CheckResult.needsCompact : vm.checkContextBeforeSend()
        switch check {
        case .ok:
            return nil
        case .needsCompact:
            if !forced, compactionCannotRelieve {
                logger.info("[Context] In-loop near capacity after a compaction that could not relieve it — sending as is")
                return nil
            }
            if !forced, compactions >= AIChatViewModel.maxInLoopCompactions {
                logger.info("[Context] In-loop near capacity with the run's \(compactions) compaction(s) spent — sending as is")
                return nil
            }
            if !forced, !vm.compactionCanRelieve() {
                compactionCannotRelieve = true
                logger.info("[Context] In-loop near capacity, but the kept turns, prompt and tools alone reach the threshold — not compacting, sending as is")
                return nil
            }
            // Not a prompt still waiting in the queue: it is not in the
            // history yet, and anchoring on it greyed it above the divider.
            guard let anchor = vm.messages.last(where: { CompactPlan.counts($0, queuedToo: false) })?.id else { return contextExhausted() }
            compactions += 1
            logger.info("[Context] In-loop near capacity — auto-compacting (\(compactions)/\(AIChatViewModel.maxInLoopCompactions)) turnCount=\(turnCount) forced=\(forced)")
            let folded = await vm.compactBefore(anchor, allowDuringProcessing: true)
            guard folded else {
                compactionCannotRelieve = true
                guard forced else {
                    logger.info("[Context] In-loop compaction found nothing new to fold — sending as is")
                    return nil
                }
                if shortenLeadForRescue() { return .again }
                logger.info("[Context] In-loop compaction found nothing new to fold — stopping as exhausted")
                return contextExhausted()
            }
            continueBelowDivider()
            forgetReportedContext()
            if !forced, vm.checkContextBeforeSend() == .needsCompact {
                compactionCannotRelieve = true
                logger.info("[Context] In-loop compaction left the request near capacity — sending as is")
                return nil
            }
            return .again
        }
    }

    /// The provider's last reading describes the request before a compaction
    /// (or before the lead was shortened). `dynamicMaxTokens` takes the larger
    /// of it and the estimate, so left in place it cut the next reply — the
    /// one that carries the work on — to the 1,024-token floor on a large
    /// window. The next reply reports the new size.
    private func forgetReportedContext() {
        turnUsage.latestContextTokens = 0
    }

    private func contextExhausted() -> Step {
        logger.info("[Context] In-loop exhausted — stopping loop with resumable notice (turnCount=\(turnCount))")
        vm.appendSystemInfo(AppLocalized("Context is full and could not be compacted further. Start a new session or clear the chat to continue."), icon: "exclamationmark.triangle")
        vm.canResume = true
        return .stop()
    }

    /// [T-ios-inloop-compact-divider-order] GH#235. The compaction anchored on
    /// this run's own bubble, which now sits above the divider and is greyed
    /// as compacted history. Seal it (dropping it if it never got content) and
    /// write the rest of the turn into a fresh bubble below the divider; its
    /// blocks start uncommitted.
    private func continueBelowDivider() {
        if let sealedIndex = locateRunMessage() {
            let sealed = vm.messages[sealedIndex]
            sealed.isAwaitingModelResponse = false
            if sealed.blocks.isEmpty && sealed.content.isEmpty {
                vm.messages.remove(at: sealedIndex)
                logger.info("[Context] In-loop compact: dropped empty sealed bubble at \(sealedIndex)")
            }
        }
        let fresh = ChatMessage(role: .assistant, content: "", blocks: [])
        fresh.isAwaitingModelResponse = true
        vm.messages.append(fresh)
        msgIdx = vm.messages.count - 1
        runMsgId = fresh.id
        committed = 0
        logger.info("[Context] In-loop compact: continuing in fresh bubble idx=\(msgIdx) id=\(runMsgId.uuidString.prefix(8)) below the divider")
    }

    // MARK: - Request and stream

    /// Opens the request (with group fallback), reads the reply and runs the
    /// recovery ladder. Nil when the loop should go round again without
    /// counting the iteration (the context was rejected and gets compacted).
    private func requestReply(entryBefore: String?, requestSeq: UInt64, streamStart: Date) async throws -> ReplyOutcome {
        // Phase B: the compact summary is synthesised at request time. The
        // editor's note rides on the request only.
        let history = await vm.requestHistory()
        // [T-msgidx-oob] The compaction guard above awaits and mutates `messages`.
        if indexIsStale {
            guard let found = locateRunMessage() else {
                logger.error("🔀STREAM round-start: assistant message id=\(runMsgId) vanished (count=\(vm.messages.count)) — aborting round")
                throw LLMError.transientError(message: "The assistant message was removed while preparing the request.")
            }
            logger.warning("🔀STREAM round-start: msgIdx resynced → \(found) (count=\(vm.messages.count))")
            msgIdx = found
        }
        let stream: AsyncThrowingStream<AgentStreamEvent, Error>
        do {
            var groupId = activeGroupId, entryId = activeEntryId
            // The fallback updates the route even when it ends up throwing.
            defer { activeGroupId = groupId; activeEntryId = entryId }
            stream = try await vm.streamWithGroupFallback(
                provider: provider, messages: history, baseSystemPrompt: vm.baseSystemPrompt,
                systemPrompt: systemPrompt, tools: tools, model: activeModel,
                lastContextTokens: turnUsage.latestContextTokens, chatMessage: vm.messages[msgIdx],
                activeGroupId: &groupId, activeEntryId: &entryId
            )
        } catch let error as LLMError where error.isContextTooLarge {
            return recoverFromContextRejection()
        }
        // [StreamDiag] (#181) The request was accepted; first bytes are logged
        // by the consumer as event #1.
        logger.info("[StreamDiag] req#\(requestSeq) STREAM-OPEN elapsed=\(String(format: "%.2f", Date().timeIntervalSince(streamStart)))s at=\(AIChatViewModel.diagTimestamp(Date()))")
        await adoptFallbackEntry(since: entryBefore)
        vm.scrollToBottomSignal.send()

        do {
            let reply = try await vm.processStreamEvents(stream: stream, msgIdx: msgIdx, provider: provider)
            if messageIsGone { return .gone }
            guard reply.isEmptyReply else { return .reply(reply) }
            return try await nudgeAfterEmptyReply(entryBefore: entryBefore)
        } catch let error as LLMError where error.isContextTooLarge {
            return recoverFromContextRejection()
        } catch let error as LLMError where error.isRetryable {
            return try await recoverMidStream(from: error, entryBefore: entryBefore)
        }
    }

    /// The provider said the context is too large: compact once and retry.
    /// Rejected again right after that, the context is exhausted — repeating
    /// the request, or showing the provider's "compact this conversation"
    /// hint for a chat that has just been compacted, could not help. A tool
    /// round in between re-arms the rescue (`runTools`).
    private func recoverFromContextRejection() -> ReplyOutcome {
        guard !recoveredContextRejection else {
            if shortenLeadForRescue() { return .again }
            logger.info("[Context] Provider rejected the context again after compacting — stopping as exhausted")
            return .contextExhausted
        }
        recoveredContextRejection = true
        forceCompaction = true
        return .again
    }

    /// The last lever when a rescue compaction has left the request
    /// rejected, or found nothing to fold: everything older is already in
    /// the summary, so what the provider refuses is the lead of kept recent
    /// turns. The request is retried with only the latest user turn in it.
    /// Once per lead (the next compaction restores the usual few), and only
    /// with a marker, as the lead exists only under one. False when spent.
    private func shortenLeadForRescue() -> Bool {
        guard vm.cachedLatestMarker != nil, vm.rescueLeadUserTurns == nil else { return false }
        vm.rescueLeadUserTurns = 1
        forgetReportedContext()
        logger.info("[Context] Rescue compaction could not make the request fit — retrying with only the latest user turn before the summary")
        return true
    }

    /// An empty reply. Right after a tool result the model owes a follow-up,
    /// so one round gets a <system-reminder> appended to that result
    /// [T-ios-empty-after-toolresult-reminder]. Otherwise it is reported as a
    /// transient error, which the caller's retry ladder picks up.
    private func nudgeAfterEmptyReply(entryBefore: String?) async throws -> ReplyOutcome {
        guard !vm.didInjectEmptyToolReminderThisRun, vm.lastEffectiveMessageIsToolResult() else {
            // An on-device model would return the same nothing again.
            if AppleAI.runsOnDevice(provider.model.id) {
                logger.error("🔁STREAM empty response from on-device model — reporting error")
                throw AppleProviderError(message: AppleAI.emptyReplyMessage)
            }
            logger.error("🔁STREAM empty response (no content, no stop reason) — treating as transient error")
            throw LLMError.transientError(message: "Server returned an empty response (overloaded or upstream error)")
        }
        vm.didInjectEmptyToolReminderThisRun = true
        logger.error("🔁STREAM empty after tool result — injecting <system-reminder> and retrying one round")
        let history = await vm.withEditorNote { vm.historyWithEmptyToolResultReminder() }
        // [T-msgidx-oob] The stream was a suspension point (field crash 1.11(15)).
        if indexIsStale {
            guard let found = locateRunMessage() else {
                logger.error("🔁STREAM empty-reminder: assistant message id=\(runMsgId) vanished (count=\(vm.messages.count)) — aborting round")
                throw LLMError.transientError(message: "Server returned an empty response (overloaded or upstream error)")
            }
            logger.warning("🔁STREAM empty-reminder: msgIdx resynced → \(found) (count=\(vm.messages.count))")
            msgIdx = found
        }
        let stream = try await vm.streamWithAutoRetry(
            provider: provider,
            messages: vm.applyRequestImageBudget(history),
            systemPrompt: systemPrompt, tools: tools,
            maxTokens: vm.dynamicMaxTokens(provider: provider, model: activeModel, lastContextTokens: turnUsage.latestContextTokens),
            chatMessage: vm.messages[msgIdx]
        )
        let reply = try await vm.processStreamEvents(stream: stream, msgIdx: msgIdx, provider: provider)
        if messageIsGone { return .gone }
        if reply.isEmptyReply {
            logger.error("🔁STREAM still empty after <system-reminder> retry — reporting error")
            throw LLMError.providerError(message: "The model returned no response after a tool result, even after a reminder. It may be overloaded — please retry or switch models.")
        }
        return .reply(reply)
    }

    /// The retry ladder for a stream that failed (or came back empty) after
    /// opening. The failed in-flight tail is cleared — committed blocks stay
    /// [T-ios-stream-retry-text-disappear] — and counted as an interruption.
    /// With an "always" group the next member is tried at once; otherwise the
    /// same model is retried first, and the group falls back when that fails
    /// too. Errors outside the ladder propagate.
    private func recoverMidStream(from error: LLMError, entryBefore: String?) async throws -> ReplyOutcome {
        logger.error("🔁STREAM mid-stream retryable error, entering autoRetry: \(error.localizedDescription)")
        if messageIsGone { return .gone }
        guard let found = locateRunMessage() else {
            logger.error("🔁STREAM mid-stream catch: assistant message id=\(runMsgId) no longer in messages (count=\(vm.messages.count)) — aborting retry")
            throw error
        }
        msgIdx = found
        await clearFailedTail()

        let strategy = activeGroupId.flatMap { ProviderConfigStore.shared.group(for: $0) }?.fallbackStrategy ?? .limited
        if strategy == .always {
            logger.error("🔀STREAM always-strategy, skipping autoRetry — direct group fallback: \(error.localizedDescription)")
            noteFallbackReason(error.fallbackReason)
            guard let found = locateRunMessage() else {
                logger.error("🔀STREAM always-strategy: assistant message id=\(runMsgId) vanished post-await (count=\(vm.messages.count)) — aborting fallback")
                throw error
            }
            msgIdx = found
            return try await fallBackUntilContent(entryBefore: entryBefore)
        }

        let history = await vm.requestHistory()
        guard let found = locateRunMessage() else {
            logger.error("🔁STREAM autoRetry path: assistant message id=\(runMsgId) vanished post-await (count=\(vm.messages.count)) — aborting retry")
            throw error
        }
        msgIdx = found
        do {
            let stream = try await vm.streamWithAutoRetry(
                provider: provider,
                messages: vm.applyRequestImageBudget(history),
                systemPrompt: systemPrompt, tools: tools,
                maxTokens: vm.dynamicMaxTokens(provider: provider, model: activeModel, lastContextTokens: turnUsage.latestContextTokens),
                chatMessage: vm.messages[msgIdx]
            )
            let reply = try await vm.processStreamEvents(stream: stream, msgIdx: msgIdx, provider: provider)
            if messageIsGone { return .gone }
            if reply.isEmptyReply {
                // Persistently empty (e.g. overloaded): let the group take over.
                logger.error("🔁STREAM autoRetry also returned empty — triggering group fallback")
                throw LLMError.providerError(message: "Server is overloaded")
            }
            return .reply(reply)
        } catch let retryError as LLMError where retryError.isFallbackable || retryError.isRetryable {
            logger.error("🔀STREAM retries exhausted, attempting group fallback: \(retryError.localizedDescription)")
            noteFallbackReason(retryError.fallbackReason)
            guard let found = locateRunMessage() else {
                logger.error("🔀STREAM retry-exhausted catch: assistant message id=\(runMsgId) gone (count=\(vm.messages.count)) — aborting fallback")
                throw retryError
            }
            msgIdx = found
            await clearFailedTail()
            guard let refound = locateRunMessage() else {
                logger.error("🔀STREAM retry-exhausted fallback: assistant message id=\(runMsgId) vanished post-await (count=\(vm.messages.count)) — aborting")
                throw retryError
            }
            msgIdx = refound
            return try await fallBackUntilContent(entryBefore: entryBefore)
        }
    }

    private func clearFailedTail() async {
        let index = msgIdx
        let boundary = committed
        await MainActor.run {
            guard index < vm.messages.count else { return }
            AIChatViewModel.clearUncommittedStreamTail(vm.messages[index], committedBlockCount: boundary)
            vm.messages[index].streamInterruptCount += 1
        }
    }

    /// Records why the active entry failed, for the "switched model" notice.
    private func noteFallbackReason(_ reason: String) {
        let store = ProviderConfigStore.shared
        guard let id = activeEntryId, let failing = store.entry(for: id) else { return }
        let instance = store.instance(for: failing.providerInstanceId)?.label ?? failing.model.provider
        vm.fallbackReasons.append((model: failing.model.displayName, instance: instance, reason: reason))
    }

    /// Walks the group until a member returns content.
    private func fallBackUntilContent(entryBefore: String?) async throws -> ReplyOutcome {
        var groupId = activeGroupId, entryId = activeEntryId
        var served: (any AgentProvider)?
        defer { activeGroupId = groupId; activeEntryId = entryId }
        let history = await vm.requestHistory()
        // The note was a suspension point; the run's message may have moved.
        if indexIsStale {
            guard let found = locateRunMessage() else {
                logger.error("🔀STREAM fallback: assistant message id=\(runMsgId) vanished (count=\(vm.messages.count)) — aborting fallback")
                throw LLMError.transientError(message: "The assistant message was removed while preparing the request.")
            }
            msgIdx = found
        }
        let reply = try await vm.streamWithGroupFallbackUntilContent(
            provider: provider,
            messages: vm.applyRequestImageBudget(history),
            baseSystemPrompt: vm.baseSystemPrompt, systemPrompt: systemPrompt, tools: tools,
            model: activeModel, lastContextTokens: turnUsage.latestContextTokens,
            chatMessage: vm.messages[msgIdx], msgIdx: msgIdx,
            activeGroupId: &groupId, activeEntryId: &entryId,
            servedBy: { served = $0 }
        )
        activeGroupId = groupId
        activeEntryId = entryId
        await adoptFallbackEntry(since: entryBefore, servedBy: served)
        return messageIsGone ? .gone : .reply(reply)
    }

    /// After a fallback moved the run to another entry: rebuild the provider
    /// and the prompt for it, and put the "switched model" notice (with the
    /// reasons) at the top of the message.
    /// `servedBy` is the provider that streamed the reply, kept so the
    /// metadata it recorded (Gemini thought signatures) goes with it.
    private func adoptFallbackEntry(since entryBefore: String?, servedBy: (any AgentProvider)? = nil) async {
        guard activeEntryId != entryBefore, let newId = activeEntryId,
              let newEntry = ProviderConfigStore.shared.entry(for: newId) else { return }
        logger.info("🔀AGENT_LOOP provider updated after fallback: \(entryBefore ?? "nil") → \(newId)")
        if let servedBy, servedBy.model.id == newEntry.model.id {
            provider = servedBy
        } else {
            provider = await vm.makeAgentProvider(for: newEntry)
        }
        systemPrompt = vm.agentSystemPrompt(for: newEntry.model)
        vm.requestOverheadTokens = ContextTokenEstimate.requestOverhead(systemPrompt: systemPrompt, tools: tools)
        vm.fallbackTrigger += 1
        guard !vm.fallbackReasons.isEmpty else { return }
        // [T-ios-fallback-switch-msgidx-oob] The awaits above can shrink
        // `messages`; the notice is only a hint, so it is skipped if the
        // message is gone.
        if let found = locateRunMessage() {
            msgIdx = found
            let trail = vm.fallbackReasons.map { "⚠️ \($0.model) (\($0.instance)): \($0.reason)" }
            let label = ProviderConfigStore.shared.instance(for: newEntry.providerInstanceId)?.label ?? newEntry.model.provider
            let notice = trail.joined(separator: "\n") + "\n" + AppLocalized("Switched to \(newEntry.model.displayName) (\(label))")
            vm.messages[msgIdx].blocks.insert(AssistantBlock(kind: .info, content: notice), at: 0)
        } else {
            logger.error("🔀AGENT_LOOP applyFallbackSwitch: assistant message id=\(runMsgId) no longer in messages (count=\(vm.messages.count)) — skipping fallback notice")
        }
        vm.fallbackReasons.removeAll()
    }

    // MARK: - After the stream

    /// The reply's usage replaces the turn's (each request reports the whole
    /// context); the session totals add it up.
    private func account(_ reply: TurnStreamResult, streamedFor duration: TimeInterval) {
        turnUsage.absorbRequest(reply.turnUsage)
        if reply.turnUsage.latestContextTokens > 0, requestEstimate > 0 {
            vm.contextReading = ContextTokenEstimate.Reading(reported: reply.turnUsage.latestContextTokens, estimated: requestEstimate)
        }
        logger.info("📐 Context after API: latestContextTokens=\(turnUsage.latestContextTokens) (in:\(turnUsage.inputTokens) cache_read:\(turnUsage.cacheReadTokens) cache_create:\(turnUsage.cacheCreationTokens))")
        let usage = reply.turnUsage
        vm.sessionInputTokens += usage.inputTokens
        vm.sessionOutputTokens += usage.outputTokens
        vm.sessionCacheReadTokens += usage.cacheReadTokens
        vm.sessionCacheWriteTokens += usage.cacheCreationTokens
        if duration > 0 && usage.outputTokens > 0 {
            vm.sessionStreamDuration += duration
            vm.sessionStreamOutputTokens += usage.outputTokens
        }
    }

    /// The last throttled render may be behind the full text; render it now,
    /// with a fresh parse (a stale cached parse would hide the final tokens).
    private func renderFinalText(_ text: String) {
        guard !text.isEmpty else {
            logger.info("[StreamEnd] NO TEXT — tool-only response, nothing to flush")
            return
        }
        guard msgIdx >= 0, msgIdx < vm.messages.count else { return }
        let blocks = vm.messages[msgIdx].blocks
        let textIndex = blocks.lastIndex(where: { $0.kind == .text })
        if let textIndex, blocks[textIndex].content != text {
            logger.info("[StreamEnd] FINAL FLUSH text len=\(text.count) blockContent len=\(blocks[textIndex].content.count) uiSuspended=\(vm.streamingUIUpdatesSuspended) appState=\(UIApplication.shared.applicationState.rawValue)")
            vm.setStreamingTextBlockContent(msgIdx: msgIdx, blockIdx: textIndex, text: text,
                                            parsedMarkdown: MarkdownContent(prepareMarkdownForRender(text)),
                                            cacheAttributedString: true, requestScroll: true)
        } else {
            let content = textIndex.map { blocks[$0].content } ?? "<no text block>"
            logger.info("[StreamEnd] SKIP FLUSH — content already matches. text len=\(text.count) blockContent len=\(content.count) hasCachedAttr=\(textIndex.map { blocks[$0].cachedAttributedString != nil } ?? false) hasCachedMD=\(textIndex.map { blocks[$0].cachedMarkdown != nil } ?? false)")
        }
    }

    /// Appends this iteration's assistant message to the history: the text
    /// of the blocks added since the last commit, then every tool call. The
    /// last text block may lag the streamed text, so the longer of the two is
    /// used and written back. Returns the message and its history index.
    private func commitReply(_ reply: TurnStreamResult) -> (AgentMessage, Int?) {
        let blocks = vm.messages[msgIdx].blocks
        let lastTextIndex = blocks.lastIndex(where: { $0.kind == .text })
        var parts: [AgentContentPart] = []
        for index in min(committed, blocks.count)..<blocks.count where blocks[index].kind == .text {
            let block = blocks[index]
            let content = index == lastTextIndex && reply.assistantText.count > block.content.count
                ? reply.assistantText : block.content
            guard !content.isEmpty else { continue }
            parts.append(.text(content))
            if content.count > block.content.count { block.content = content }
        }
        parts += reply.toolEntries.map { .toolUse(id: $0.id, name: $0.name, input: $0.args) }
        vm.prevCommittedBlockCount = vm.committedBlockCount
        committed = blocks.count

        var message = AgentMessage(role: .assistant, parts: parts)
        message.reasoningContent = reply.reasoningContent
        message.reasoningEcho = reply.reasoningEcho
        // A reply with nothing to send back (thinking only, a refusal, an
        // empty answer) stays out of the history: it would go out as an empty
        // assistant turn, and it has no stored row either. Its reasoning is
        // not needed — echo requirements apply to assistant turns that exist,
        // and official Anthropic thinking is never echoed (no signatures).
        var historyIndex: Int?
        if !parts.isEmpty {
            historyIndex = vm.agentHistory.count
            vm.agentHistory.append(message)
        }

        // Cache keep-alive replays exactly what Anthropic was sent.
        if provider is AnthropicAgentProvider, let sid = vm.sessionId {
            vm.recordKeepAliveSnapshot(history: vm.effectiveAgentHistory(), systemPrompt: systemPrompt, tools: tools,
                                       entry: ProviderConfigStore.shared.entry(for: activeEntryId ?? ""))
            logger.info("🔥 cache keep-alive: snapshot updated — session=\(sid.prefix(8)) history=\(vm.agentHistory.count) tools=\(tools.count) sysPromptLen=\(systemPrompt.count) enhancedCache=\(vm.enhancedCacheEnabled) cacheRead=\(turnUsage.cacheReadTokens) cacheCreate=\(turnUsage.cacheCreationTokens)")
            CacheKeepAliveManager.shared.recordRequest(sessionId: sid, vm: vm)
        }
        return (message, historyIndex)
    }

    // MARK: - Reply without tool calls

    private func finishReply(_ reply: TurnStreamResult, assistant: AgentMessage, historyIndex: Int?,
                             signatures: [String: String]) async -> Step {
        logger.info("Agent loop ending — no tool calls. stopReason=\(String(describing: reply.stopReason))")
        // [T-ios-stale-resume-banner] A complete reply ends any earlier
        // interrupted state; the incomplete cases below re-arm it.
        vm.canResume = false
        let problem = replyProblem(reply)
        endedWithReplyError = problem != nil
        if let problem {
            logger.warning(problem.log)
            vm.messages[msgIdx].error = problem.message
            vm.canResume = true
        }

        if !reply.unspokenTail.isEmpty { vm.replySpeech.enqueue(reply.unspokenTail) }
        let index = msgIdx
        let interrupts = await MainActor.run { vm.messages[index].streamInterruptCount }
        let shownBlocks = await MainActor.run { index < vm.messages.count ? vm.messages[index].blocks.count : -1 }
        logger.info("[BlocksLost] PERSIST final (no-tool) sid=\(vm.sessionId?.prefix(8) ?? "nil") agentParts=\(assistant.parts.count) uiBlocks=\(shownBlocks)")
        if turnCount > 0 && reply.assistantText.count < 10 {
            logger.warning("[ModelDiag] SUSPICIOUS short final text after \(turnCount) tool turn(s): \(reply.assistantText.count) chars, sid=\(vm.sessionId?.prefix(8) ?? "nil") outputTokens=\(turnUsage.outputTokens) contextTokens=\(turnUsage.latestContextTokens ?? 0)")
        }
        // [T-token-attribution-snapshot] The entry that served this request,
        // which is the backup model after a silent fallback.
        if let rowId = await vm.persistAgentMessage(assistant, tokenUsage: turnUsage, thoughtSignatures: signatures,
                                                   streamInterruptCount: interrupts, modelEntryId: activeEntryId),
           let historyIndex, historyIndex < vm.agentHistory.count {
            vm.agentHistory[historyIndex].dbMessageId = rowId
            // [T-error-persist-ios] Written every time, nil included, so a
            // successful retry clears an error stored earlier.
            if msgIdx < vm.messages.count {
                await ChatStore.shared.updateMessageErrorInfo(messageId: rowId, errorInfo: vm.messages[msgIdx].error)
            }
        }

        // [T-ios-queued-message-continues-prev-turn] A prompt queued during the
        // run becomes its own user turn now that this one has converged.
        if await startQueuedTurn() { return .nextDisarmingLimit }
        return .stop()
    }

    /// Why a tool-less reply is incomplete, if it is.
    private func replyProblem(_ reply: TurnStreamResult) -> (log: String, message: String)? {
        switch reply.stopReason {
        case nil:
            // [T-stream-drop-silent] The stream ended without a terminal event:
            // an interruption, even when some text arrived.
            return ("Agent loop ended with nil stopReason (stream closed unexpectedly)", reply.assistantText.isEmpty
                ? AppLocalized("Response ended unexpectedly (no content received)")
                : AppLocalized("The connection dropped — this reply may be incomplete. Tap Resume to continue."))
        case .maxTokens?:
            return ("Agent loop ended at max_tokens with no tool calls", AppLocalized("Response truncated (max tokens reached)"))
        case .refusal?:
            // [T-ios-fable5-empty-response] A safety-classifier decline; the
            // same request would be declined again.
            return ("Agent loop ended with stop_reason=refusal — model declined the request",
                    AppLocalized("The model declined to respond to this request. Try rephrasing, or switch to a different model."))
        case .endTurn? where reply.assistantText.isEmpty && (reply.reasoningContent ?? "").isEmpty:
            // An empty answer that survived every retry. [T-error-persist-ios]
            // Near a full context it is most likely an overflow symptom; the
            // window is re-read in case it was edited during the run.
            let model = ProviderConfigStore.shared.entry(for: entry.id)?.model ?? entry.model
            let window = vm.effectiveContextWindow(for: model)
            let nearlyFull = window > 0 && vm.estimateContextTokens(Self.diagCaller) > Int(Double(window) * 0.7)
            return ("Agent loop ended at endTurn with empty content", nearlyFull
                ? AppLocalized("The model returned an empty response. The conversation context may be too large — try compacting or starting a new session.")
                : AppLocalized("Model returned an empty response. Please try again or switch models."))
        default:
            return nil
        }
    }

    /// Lands queued prompts as a new user turn and moves the run to a fresh
    /// assistant message. False when nothing was queued.
    private func startQueuedTurn() async -> Bool {
        var index = msgIdx
        var boundary = committed
        let started = await vm.injectQueuedPromptsAsNewTurn(msgIdx: &index, committedBlockCount: &boundary,
                                                            turnUsage: turnUsage)
        msgIdx = index
        if boundary != committed { committed = boundary }
        guard started else { return false }
        if msgIdx < vm.messages.count { runMsgId = vm.messages[msgIdx].id }
        vm.canResume = false
        turnUsage = TokenUsage()
        return true
    }

    // MARK: - Tool round

    private func runTools(_ reply: TurnStreamResult, assistant: AgentMessage, historyIndex: Int?,
                          signatures: [String: String]) async -> Step {
        // The assistant row is written together with the results below, in
        // one transaction; its id is known now and compaction needs it.
        let assistantRow = await vm.buildRawMessage(assistant, thoughtSignatures: signatures)
        if let assistantRow, let historyIndex, historyIndex < vm.agentHistory.count {
            vm.agentHistory[historyIndex].dbMessageId = assistantRow.id
        }
        if !reply.unspokenTail.isEmpty { vm.replySpeech.enqueue(reply.unspokenTail) }

        let batch = await executor.execute(reply.toolEntries, msgIdx: msgIdx, tools: tools)
        vm.toolSnapshots.append(contentsOf: batch.snapshotItems)
        let results = AgentMessage(role: .user, parts: batch.parts)
        logger.info("Appending tool result message with \(batch.parts.count) part(s) to agentHistory (now \(vm.agentHistory.count + 1) messages)")
        let resultsIndex = vm.agentHistory.count
        vm.agentHistory.append(results)

        let statuses = terminalToolStatuses()
        let index = msgIdx
        let shownBlocks = await MainActor.run { index < vm.messages.count ? vm.messages[index].blocks.count : -1 }
        logger.info("[BlocksLost] PERSIST mid-loop (tool) sid=\(vm.sessionId?.prefix(8) ?? "nil") agentParts=\(assistant.parts.count) uiBlocks=\(shownBlocks)")
        if let resultsRow = await vm.buildRawMessage(results, snapshots: batch.snapshots, toolStatuses: statuses) {
            await ChatStore.shared.appendMessages((assistantRow.map { [$0] } ?? []) + [resultsRow])
            if resultsIndex < vm.agentHistory.count {
                vm.agentHistory[resultsIndex].dbMessageId = resultsRow.id
            }
        } else if let assistantRow {
            await ChatStore.shared.appendMessage(assistantRow)
        }
        // New stored history: the next context rejection gets its own rescue,
        // and the estimate may compact again (judged afresh by the projection).
        recoveredContextRejection = false
        compactions = 0
        compactionCannotRelieve = false

        guard msgIdx < vm.messages.count else { return .stop(atLimit: true) }
        vm.messages[msgIdx].isAwaitingModelResponse = true

        // Stopped during the tools: the history is paired, so commit and stop.
        if batch.cancelled || vm.userDidCancel {
            logger.info("⏹️ User cancelled during tool execution — committed \(batch.parts.count) tool result(s), stopping agent loop")
            commitShownBlocks()
            vm.messages[msgIdx].usage = turnUsage
            return .stop()
        }
        // [T-ios-queued-message-interrupt-on-toolclose] A queued prompt
        // interrupts the plan once the current call has closed, as its own
        // turn (appending it after the results would merge it into them, #579).
        if !vm.promptQueue.isEmpty {
            logger.info("📨[QueueInterrupt] \(vm.promptQueue.count) queued prompt(s) — interrupting after current tool call to start a standalone turn")
            commitShownBlocks()
            if await startQueuedTurn() { return .next }
        }
        await vm.waitIfBackgroundSuspended()
        await vm.waitIfBrowserTakeover()

        // Only `.maxTokens` needs a notice here: this path always has tool
        // calls, so the no-tool "no stop reason" notice can't apply.
        guard reply.stopReason == .toolUse else {
            if reply.stopReason == .maxTokens {
                logger.warning("Agent loop stopped: max_tokens reached")
                vm.messages[msgIdx].error = AppLocalized("Response truncated (max tokens reached)")
                vm.canResume = true
            }
            return .stop()
        }
        return .next
    }

    /// Terminal tool statuses on the message, so the stored results can tell
    /// failed from cancelled.
    private func terminalToolStatuses() -> [String: String] {
        guard msgIdx < vm.messages.count else { return [:] }
        var statuses: [String: String] = [:]
        for block in vm.messages[msgIdx].blocks {
            guard let id = block.toolUseId, let status = block.toolStatus else { continue }
            switch status {
            case .success: statuses[id] = "success"
            case .failed: statuses[id] = "failed"
            case .cancelled: statuses[id] = "cancelled"
            case .streaming, .running: break
            }
        }
        return statuses
    }

    private func commitShownBlocks() {
        vm.prevCommittedBlockCount = vm.committedBlockCount
        committed = vm.messages[msgIdx].blocks.count
    }

    // MARK: - Finish

    private func finish(atTurnLimit: Bool) {
        endedAtTurnLimit = atTurnLimit
        if atTurnLimit, msgIdx >= 0, msgIdx < vm.messages.count {
            logger.warning("⚠️ runAgentLoop hit maxAgentTurns=\(AIChatViewModel.maxAgentTurns) — finalizing as resumable")
            vm.messages[msgIdx].error =
                "Stopped after \(AIChatViewModel.maxAgentTurns) agent turns to prevent runaway tool use. " +
                "The model kept calling tools without finishing — tap Resume to continue from here, " +
                "or send a new message to start over."
            vm.canResume = true
        }
        guard msgIdx < vm.messages.count else { return }
        let message = vm.messages[msgIdx]
        message.isAwaitingModelResponse = false
        message.usage = turnUsage
        // Safety net: no tool block may stay streaming or running after the run.
        for block in message.blocks {
            let leftAs: String
            switch block.toolStatus {
            case .streaming: leftAs = "streaming"
            case .running: leftAs = "running"
            default: continue
            }
            block.toolStatus = .cancelled
            logger.warning("⚠️ Run ended with a tool block still \(leftAs) — cancelled. toolUseId=\(block.toolUseId ?? "nil") kind=\(ToolStatusLine.name(block.kind)) contentLen=\(block.content.count)")
        }
        // Finished text blocks keep their parse and rendering for scrolling.
        for block in message.blocks where block.kind == .text && !block.content.isEmpty {
            block.cachedMarkdown = MarkdownContent(prepareMarkdownForRender(block.content))
            vm.cacheAttributedString(for: block)
        }
    }

    // MARK: - Debug trace

    #if DEBUG
    /// [T-ios-log-noise-reduction] Every history entry goes to the in-memory
    /// AgentRequestTrace; only entries new since the last request are logged.
    private func traceRequest() {
        AgentRequestTrace.shared.begin()
        AgentRequestTrace.shared.step("agentLoop.start", detail: "provider=\(provider.name) messages=\(vm.agentHistory.count)")
        if vm.agentHistory.count < vm.lastDumpedAgentHistoryCount { vm.lastDumpedAgentHistoryCount = 0 }
        let firstNew = vm.lastDumpedAgentHistoryCount
        logger.debug("📋 agentHistory dump: total=\(vm.agentHistory.count) newSince=\(firstNew)")
        for (i, message) in vm.agentHistory.enumerated() {
            let summary = message.parts.map(Self.traceSummary).joined(separator: " | ")
            AgentRequestTrace.shared.step("agentHistory[\(i)]", detail: "\(message.role.rawValue): \(summary)")
            if i >= firstNew { logger.debug("📋 agentHistory[\(i)] \(message.role.rawValue): \(summary)") }
        }
        vm.lastDumpedAgentHistoryCount = vm.agentHistory.count
    }

    /// Ids are cut at 20 characters: Anthropic ids share an 8-character
    /// prefix, which would hide differences between parallel calls.
    private static func traceSummary(_ part: AgentContentPart) -> String {
        switch part {
        case .text(let text):
            return "text(\(text.count)ch): \"\(text.prefix(200))\(text.count > 200 ? "..." : "")\""
        case .toolUse(let id, let name, _):
            return "tool_use(\(name), id:\(id.prefix(20)))"
        case .toolResult(let id, let name, let content, let isError, let image, _, _, _):
            let tail = content.count > 400 ? " tail=\"...\(content.suffix(200))\"" : ""
            return "tool_result(\(name), id:\(id.prefix(20)), \(content.count)ch\(isError ? " [ERROR]" : "")\(image != nil ? " [IMG]" : "")): head=\"\(content.prefix(200))\(content.count > 200 ? "..." : "")\"" + tail
        case .imageData(_, let mime, _):
            return "image(\(mime))"
        }
    }
    #endif
}
