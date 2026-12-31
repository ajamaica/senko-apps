import Combine
import Foundation
import UIKit

private let chatStateLog = AppLogger(category: "ChatState")

@MainActor
final class AIChatViewModel: ObservableObject, ReplySpeechHost {
    static let kMaxToolResultChars = 15_000
    static let kImageContextKeepCount = 20
    static let kPerImageMaxBytes = 5 * 1024 * 1024
    static let kMessageImageMaxBytes = 25 * 1024 * 1024
    static let kRequestImageMaxBytes = 25 * 1024 * 1024
    static let maxAgentTurns = 200
    static var maxInLoopCompactions = 3
    /// Tokens the turns kept ahead of a compact summary may take, for a
    /// context window (`ContextPolicy.leadTokenBudget`). A `static var` for tests.
    static var leadTokenBudget: (Int) -> Int = ContextPolicy.leadTokenBudget(contextWindow:)
    static var diagRequestSeq: UInt64 = 0
    static let postStopSyncHoldSeconds: TimeInterval = 60
    static let bgHintBrowserThreshold: TimeInterval = 300
    let vmInstanceId = String(UUID().uuidString.prefix(6))

    var pendingSyncReloadOnIdle = false
    var postStopSyncHoldUntil: Date?
    var postStopSyncHoldTimer: Timer?
    var isSyncHeld: Bool { postStopSyncHoldUntil.map { $0 > Date() } ?? false }
    var lifecycleObservers: [Any] = []
    var lifecycleCancellables: Set<AnyCancellable> = []
    var bgHintBackgroundEntryDate: Date?
    nonisolated(unsafe) var _deinitSnapshot = "not processing"
    /// The app routes of the chat screen showing this chat, for links tapped in its transcript rows
    /// (`ChatLinkEntry.rowAction`): false when the system should open the link. Nil until a
    /// screen has shown the chat; kept after, as a screen rebuilt over the same chat may appear before the old one goes.
    var screenLinkRouter: (@MainActor (URL) -> Bool)?

    init() { startObserving() }
    deinit {
        for observation in lifecycleObservers { NotificationCenter.default.removeObserver(observation) }
        chatStateLog.debug("Chat state released: \(vmInstanceId) \(_deinitSnapshot)")
    }

    @Published var messages: [ChatMessage] = []
    var historicalMessageIds: Set<UUID> = []
    var pendingCardActionNotes: [String] = []
    var richBlockOpenURL: ((URL) -> Void)?
    /// Shows a card's page in this chat's browser; false when it could not.
    var richBlockOpenInBrowser: ((URL) -> Bool)?
    /// The same for the Browser's Ask panel showing this chat, which goes first (`BrowserAskModel`).
    var richBlockOpenInAsk: ((URL) -> Bool)?
    /// The panel that set `richBlockOpenInAsk`; only that one clears it.
    var richBlockOpenInAskOwner: ObjectIdentifier?
    /// The chat screen that set `richBlockOpenURL` and `richBlockOpenInBrowser`; only that screen clears them.
    var richBlockOpenURLOwner: UUID?
    var voiceUsedInComposition = false
    @Published var inputText = "" {
        didSet {
            if !oldValue.isEmpty && inputText.isEmpty { voiceUsedInComposition = false }
            updateSlashMenuState()
            updateMentionMenuState()
        }
    }
    @Published var inputCaret = 0 {
        didSet {
            updateMentionMenuState()
            if pendingCaret == inputCaret { pendingCaret = nil }
        }
    }
    @Published var pendingCaret: Int?
    @Published var isProcessing = false { didSet { processingChanged(from: oldValue) } }
    var isRedetectingInterruptedTail = false
    @Published var canResume = false { didSet { canResumeChanged(from: oldValue) } }
    @Published var isSuspended = false
    @Published var selectedModel: LLMModel = .claudeHaiku45
    @Published var isLoadingSession = false
    var hasCompletedInitialLoad = false
    @Published var errorMessage: String?
    var turnStartedByRetry = false
    @Published var transientNotice: String?
    @Published var autoRetryAttempt = 0
    @Published var autoRetryCountdown = 0
    var didInjectEmptyToolReminderThisRun = false
    @Published var fallbackTrigger = 0

    let scrollToBottomSignal = PassthroughSubject<Void, Never>()
    /// New content arrived while the chat screen's list is scrolled away (`isNearBottom` false): the chat screen
    /// stays put, and an embedded list that is itself following the bottom still follows it.
    let embeddedFollowBottomSignal = PassthroughSubject<Void, Never>()
    let requestComposerFocusSignal = PassthroughSubject<Void, Never>()
    let forceScrollToBottom = PassthroughSubject<Void, Never>()
    let forceScrollToTop = PassthroughSubject<Void, Never>()
    let blockContentFilledSignal = PassthroughSubject<(messageId: UUID, blockId: UUID), Never>()
    let contentOffsetYSignal = PassthroughSubject<CGFloat, Never>()
    let contentSizeDeltaSignal = PassthroughSubject<CGFloat, Never>()
    let retrySnapshotReloadSignal = PassthroughSubject<Void, Never>()
    @Published var isNearBottom = true
    @Published var isAtFirstTurn = false
    @Published var kernelStatus: KernelStatus = .notBooted

    var usesExternalSpeechPlayback = false
    var speakEnabled: Bool {
        get { !usesExternalSpeechPlayback && VoiceOutputState.shared.isEnabled }
        set { VoiceOutputState.shared.isEnabled = newValue }
    }
    @Published var enhancedCacheEnabled = false
    var showEnhancedCacheToggle: Bool {
        guard let entry = resolveCurrentEntry(),
              let provider = ProviderConfigStore.shared.instance(for: entry.providerInstanceId) else { return false }
        return provider.providerType == .anthropic && (provider.customBaseURL?.isEmpty ?? true)
    }
    @Published var showSlashMenu = false
    @Published var slashFilter = ""
    @Published var slashMenuSelectedIndex = -1
    @Published var isCompacting = false
    @Published var showCompactBeforeSendPrompt = false
    @Published var autoCompactEnabled = UserDefaults.standard.bool(forKey: "autoCompactOnThreshold") {
        didSet {
            if autoCompactEnabled != oldValue { UserDefaults.standard.set(autoCompactEnabled, forKey: "autoCompactOnThreshold") }
        }
    }
    var pendingTurnSourceNote: String?
    var pendingSendText: String?
    /// The parked send is a task handed over from the main chat (`senko-code ask`), not the person's own message: Cancel
    /// drops it and leaves the composer as the person has it, and sending it never takes the composer's place.
    var pendingSendIsHandOff = false
    var pendingSendAttachments: [InputAttachment] = []
    var pendingSendSourceNote: String?
    /// The parked send's `QueuedPrompt.answersTap`.
    var pendingSendAnswersTap: Int?
    var skipCompactCheck = false
    @Published var memoryEnabled = true

    var sessionStreamDuration: TimeInterval = 0
    var sessionStreamOutputTokens = 0
    var sessionCacheReadTokens = 0
    var sessionCacheWriteTokens = 0
    var sessionInputTokens = 0
    var sessionOutputTokens = 0
    @Published var toolSnapshots: [ToolSnapshotItem] = []
    @Published var attachments: [InputAttachment] = []
    @Published var loadingVideoCount = 0
    var deferredTextUpdates = DeferredTextUpdates()
    var streamingUIUpdatesSuspended = false
    var needsSnapshotReloadOnResume = false
    var onStreamingUIUpdatesResumed: (() -> Void)?
    var transitionSuspended = false
    var isTransitionSuspended: Bool { transitionSuspended }
    var isTruncatingForRetry = false
    /// The chat's own (hidden) tab pool, keyed by `sessionId` and released when a run ends.
    let ownBrowserTabPool = BrowserTabPool()
    /// A pool lent by the Home browser while its Ask Senko panel is attached. Never re-keyed,
    /// saved or released by this chat.
    private(set) var borrowedBrowserPool: BrowserTabPool?
    /// Tabs of the borrowed pool this chat's `browser_use` took (C2): given back at the run's end and on return, so the
    /// Home browser doesn't stay "Senko is browsing" through the grace period.
    var borrowedHeldTabIds: Set<Int> = []
    /// The pool the chat's browser tools and views use: the borrowed one, else its own.
    var browserTabPool: BrowserTabPool { borrowedBrowserPool ?? ownBrowserTabPool }
    @Published var browserTakeoverActive = false { didSet { if !browserTakeoverActive { browserTakeoverIsCheckout = false } } }
    /// The takeover running now came from a checkout card; it ends with the turn, as nothing else shows it.
    var browserTakeoverIsCheckout = false
    /// The tabs this chat uses are held (`BrowserTabPool.checkoutHold`).
    var checkoutHold: Bool {
        get { browserTabPool.checkoutHold }
        set { browserTabPool.checkoutHold = newValue }
    }
    @Published var promptQueue: [QueuedPrompt] = []
    @Published var speechPaused = false
    var fallbackReasons: [(model: String, instance: String, reason: String)] = []
    @Published var speechSpeed: Float = VoiceOutputPreferences.speedMultiplier
    @Published var isReadingAloud = false
    @Published var speechPlayerExpanded = false
    private(set) lazy var replySpeech = ReplySpeechController(host: self)

    func setSpeechSpeed(_ s: Float) { replySpeech.setSpeed(s) }
    func nextSpeechSpeed() { replySpeech.nextSpeed() }
    func toggleSpeechPause() { replySpeech.togglePause() }
    func readReplyFromStart(_ message: ChatMessage) { replySpeech.readFromStart(message) }
    func disableSpeech(resetSpeed: Bool) { replySpeech.disable(resetSpeed: resetSpeed) }
    func syncSpeechStateToGlobal(registerActive: Bool = false) { replySpeech.syncToGlobal(registerActive: registerActive) }
    func stopSpeech() { replySpeech.stop() }
    func speakText(_ rawText: String) { replySpeech.speakNow(rawText) }
    static func ensureSpeechPlaybackSession() { ReplySpeechController.beginPlaybackSession() }
    static var autoPlayHandler: (URL) -> Void = { GlobalAudioPlayer.shared.play(url: $0) }

    // Only the clock's formatted hour is cached. Identity, language and model
    // configuration must remain fresh even when they change within that hour.
    private var promptHour = ""
    private var promptHourExpires = Date.distantPast
    private var promptTimeZone = ""
    private var recentNotes = AgentPrompt.WarmPart()
    var baseSystemPrompt: String {
        let modelID = resolveCurrentEntry()?.model.id ?? selectedModel.id
        if AppleAI.usesCompactPrompt(modelID) {
            let downloaded = LocalModelCatalog.spec(for: modelID)
            let usesTools = downloaded?.supportsTools ?? true
            let pieces = [SystemPromptBuilder.identitySection(), AppleAI.compactInstructions]
                + (usesTools ? [AppleAI.onDeviceToolInstructions] : [])
                + (downloaded?.supportsTools == true ? [AppleAI.localModelToolInstructions(code: promptOffersSenkoCode)] : [])
                + [LocalModelRuntime.clockLine()]
            return pieces.joined(separator: "\n")
        }
        return AgentPrompt.base(identity: SystemPromptBuilder.identitySection(),
                                modelCount: ProviderConfigStore.shared.agentLoopEntries(sessionId: sessionId).count,
                                code: promptOffersSenkoCode)
    }

    /// The hour, zone and languages for the line that closes the prompt.
    private var promptClock: AgentPrompt.Clock {
        let now = Date(), zone = TimeZone.current
        if now >= promptHourExpires || promptTimeZone != zone.identifier {
            promptHour = AgentPrompt.hour(of: now)
            promptHourExpires = Calendar.current.dateInterval(of: .hour, for: now)?.end ?? now
            promptTimeZone = zone.identifier
        }
        let languages = UserDefaults.standard.object(forKey: "AppleLanguages") as? [String] ?? Locale.preferredLanguages
        return AgentPrompt.Clock(hour: promptHour, zone: zone.identifier, languages: languages)
    }

    /// `senko-code`'s prompt lines: with Code's flag on, in every chat but a Code conversation (stored kind `code`),
    /// whose shell refuses the tool.
    var promptOffersSenkoCode: Bool {
        CodeFeature.isEnabled && documentRef?.kind != CodeEditorHost.kind && !isCodeConversationNow
    }

    /// A Code conversation's prompt carries none of what other chats saved: no memory, no skills list, no MCP notes (a
    /// hostile repository could have the agent send them off the device). Known without waiting, or from the stored kind
    /// the turn runner resolved for this run (`promptIsCodeConversation`, a store error counting as Code).
    var promptOmitsSavedContext: Bool { promptIsCodeConversation || isCodeConversationNow }

    /// The full system prompt for `model`. `base` is the base prompt already
    /// built for this request, when the caller has one.
    func agentSystemPrompt(for model: LLMModel, base: String? = nil) -> String {
        let base = base ?? baseSystemPrompt
        var fragments: [String?] = [model.capabilityPromptFragment, model.agentBehaviorPromptFragment]
        // Apple's on-device model has 8,192 tokens for everything. Skills, MCP
        // servers and three days of notes took about 1,000 of them before the
        // chat began; it gets only its newest notes.
        let small = AppleAI.usesSmallestPrompt(model.id)
        let saved = !promptOmitsSavedContext
        if let sessionId, !small, saved {
            fragments.append(SkillStore.shared.skillPromptFragment(for: sessionId))
            fragments.append(MCPStore.shared.systemPromptSnippet(for: sessionId))
        }
        var notesIncluded = true
        let memoryOn = memoryEnabled && saved
        if memoryOn {
            if small {
                // Its newest notes, in about 300 tokens. It has no tool to search
                // the rest (see `AppleAgentProvider`): given one, it searched its
                // notes for a joke and answered "what did I ask first" from them.
                fragments += [Self.loadGlobalMemoryFragment(limit: 500), Self.loadRecentDailyMemoryFragment(limit: 500)]
                notesIncluded = false
            } else {
                // While the chat is busy its recent notes stay as first sent: a note
                // saved a minute ago is already in the chat, and changing the prompt
                // for it makes the provider read the whole chat again uncached.
                fragments += [Self.loadGlobalMemoryFragment(), recentNotes.value(now: Date()) { Self.loadRecentDailyMemoryFragment() }]
            }
        }
        fragments.append(editorPromptFragment())
        let present = fragments.compactMap { $0 }
        #if DEBUG
        if AppleAI.runsOnDevice(model.id) {
            AppLogger(category: "LocalModel").info("prompt characters base=\(base.count) fragments=\(fragments.map { $0?.count ?? 0 })")
        }
        #endif
        let status = saved ? AgentPrompt.memoryStatus(enabled: memoryOn, notesIncluded: notesIncluded) : AgentPrompt.codeMemoryStatus
        let prompt = ([base] + present).joined(separator: "\n\n") + status
        // The compact on-device base already ends with its own clock line.
        let compact = AppleAI.usesCompactPrompt(resolveCurrentEntry()?.model.id ?? selectedModel.id)
        return compact ? prompt : prompt + AgentPrompt.runtime(promptClock)
    }

    /// Set by the turn runner before each run's prompt: the conversation is a Code project's, by its stored kind (reset
    /// when the view model takes another session).
    var promptIsCodeConversation = false

    var sessionId: String? { didSet { ownBrowserTabPool.sessionId = sessionId; promptIsCodeConversation = false } }
    /// The document this chat belongs to (from the session, or the attached editor).
    var documentRef: DocumentRef?
    let editorHostState = EditorHostState()
    var draftId: String?
    var sessionSource: String?
    var suppressGeneralCompletionNotification = false
    var initialGroupId: String?
    nonisolated(unsafe) static var activeSessionId: String?
    static var visibleSessionIds: [String] = []
    /// View models an open editor is attached to. Weak and checked live, so the
    /// registration clears itself when the host is released without a detach
    /// (the host is weak), when the VM is detached, or when the VM goes away.
    /// Kept apart from `visibleSessionIds`, which the window registry replaces wholesale.
    final class WeakEmbedded { weak var vm: AIChatViewModel?; init(_ vm: AIChatViewModel) { self.vm = vm } }
    static var embeddedViewModels: [WeakEmbedded] = []
    static func isOnScreen(_ id: String) -> Bool {
        activeSessionId == id || visibleSessionIds.contains(id) || isShownByEditor(id)
    }
    private static func isShownByEditor(_ id: String) -> Bool {
        embeddedViewModels.removeAll { $0.vm == nil }
        return embeddedViewModels.contains { $0.vm?.sessionId == id && $0.vm?.isEmbedded == true }
    }
    nonisolated(unsafe) static var onAppearTimestamp: CFAbsoluteTime = 0

    private final class DiagnosticRounds: @unchecked Sendable {
        let lock = NSLock()
        var value = 0
    }
    nonisolated private static let rounds = DiagnosticRounds()
    nonisolated static func bumpDiagRound() -> Int {
        rounds.lock.lock()
        defer { rounds.lock.unlock() }
        rounds.value &+= 1
        return rounds.value
    }
    nonisolated static func currentDiagRound() -> Int {
        rounds.lock.lock()
        defer { rounds.lock.unlock() }
        return rounds.value
    }

    var titleGenAttempts = 0
    var isTitleGenerating = false
    var agentHistory: [AgentMessage] = []
    var lastDumpedAgentHistoryCount = 0
    let toolLoopDetector = ToolLoopDetector()
    private(set) var keepAliveHistory: [AgentMessage] = []
    private(set) var keepAliveSystemPrompt: String?
    private(set) var keepAliveTools: [AgentToolDefinition] = []
    func recordKeepAliveSnapshot(history: [AgentMessage], systemPrompt: String, tools: [AgentToolDefinition], entry: ModelEntry?) {
        keepAliveHistory = history
        keepAliveSystemPrompt = systemPrompt
        keepAliveTools = tools
        keepAliveEntry = entry
    }
    var cachedLatestMarker: CompactMarker?
    var rescueLeadUserTurns: Int?
    var requestOverheadTokens = 0
    /// The provider's count for the latest request and the estimate of that
    /// same request (`ContextTokenEstimate.measured`). Nil until a reply
    /// reports usage, and after the chat is loaded or cleared.
    var contextReading: ContextTokenEstimate.Reading?
    var cachedSessionModelId = ""
    var keepAliveEntry: ModelEntry?
    var pendingThoughtSignatures: [String: ToolCallMetadata] = [:]
    #if DEBUG
    var agentProviderOverride: ((ModelEntry) -> any AgentProvider)?
    /// The model this chat runs on, in memory only: the provider config, its default group and the session's binding
    /// aren't read or written for it (the debug chat-panel playground; tests).
    var entryOverride: ModelEntry?
    /// UI tests only (`-slidesAskFake NOMODEL`, `-sheetsAskFake NOMODEL`): this chat resolves no model, as on a device
    /// with no provider set up.
    var forcesNoModel = false
    var toolCallExecutorOverride: ToolCallExecuting?
    #endif
    /// Asked before every tool call of this chat, whatever the person saved for that tool (a group chat's Senko run:
    /// the answer goes to other people, so each use of the person's things is theirs to allow). False: the call is
    /// refused and the model is told so. Nil (every other chat): no extra question.
    var toolApproval: (@MainActor (_ name: String, _ arguments: [String: Any]) async -> Bool)?
    var intentRun: IntentAgentRun?
    var intentPersistenceTasks: [Task<Void, Never>] = []
    func flushIntentPersistence() async {
        let batch = intentPersistenceTasks
        intentPersistenceTasks.removeAll()
        for task in batch { await task.value }
    }
    var currentTask: Task<Void, Never>?
    var compactTask: Task<Void, Never>?
    var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    /// The run in progress began (or was ever) editor-hosted; its end stays
    /// quiet even if the editor has detached since.
    var runBeganEmbedded = false
    private(set) static var liveBackgroundTaskCount = 0
    static func noteBackgroundTaskBegan() { liveBackgroundTaskCount += 1 }
    static func noteBackgroundTaskEnded() { liveBackgroundTaskCount = max(0, liveBackgroundTaskCount - 1) }
    var committedBlockCount = 0
    var prevCommittedBlockCount = 0
    var userDidCancel = false
    var isDrainingQueue = false
    /// After a Stop with prompts queued, the queue's task is in its 200 ms wait: a Send meanwhile joins the queue.
    var isAwaitingQueueResume = false
    /// The newest queued prompt an edit sent during that wait set aside while the near-capacity question is open.
    var heldQueuedPrompt: QueuedPrompt?
    var postCompactDrainPending = false
    @Published var editingMessageIndex: Int?
    var backgroundSuspended = false
    var foregroundContinuation: CheckedContinuation<Void, Never>?
    var takeoverContinuation: CheckedContinuation<Void, Never>?
    var midActionTakeoverContinuation: CheckedContinuation<Void, Never>?
    /// Further browser actions of the same reply waiting for the same takeover (tools run side by side).
    var otherTakeoverWaits: [CheckedContinuation<Void, Never>] = []
    var takeoverTimeoutTask: Task<Void, Never>?
    var foregroundObserver: NSObjectProtocol?
    var backgroundStatusTimer: Timer?
    let defaultCommandTimeout: TimeInterval = 900
    @Published var runningCommandPid: Int32 = 0
    @Published var commandStartTime: Date?
    var commandCancelledByUser = false
    var toolDelayWaitCount = 0
    var toolDelayWaitActive: Bool { toolDelayWaitCount > 0 }
    var isReady: Bool {
        #if DEBUG
        if entryOverride != nil { return true }
        #endif
        return ProviderConfigStore.shared.instances.contains { $0.isEnabled }
    }
    var lastKnownDbSortOrder = 0
    var lastKnownDbCount = 0
    var lastKnownDbOrderHash = 0
    var lastBadgedAssistantTurnCount = -1

    static func clearUncommittedStreamTail(_ message: ChatMessage, committedBlockCount: Int) {
        let boundary = min(message.blocks.count, max(0, committedBlockCount))
        message.blocks = message.blocks.enumerated().compactMap { index, block in
            if index < boundary { return block }
            if block.kind == .text || block.kind == .thinking { return nil }
            switch block.toolStatus {
            case .running?, .streaming?: return nil
            default: return block
            }
        }
    }
    func runAgentLoop(resumingAt existingMsgIdx: Int? = nil, committedBlocks: Int? = nil) async throws {
        let executor: any ToolCallExecuting
        #if DEBUG
        executor = toolCallExecutorOverride ?? ToolCallExecutor(vm: self)
        #else
        executor = ToolCallExecutor(vm: self)
        #endif
        let runner = AgentTurnRunner(vm: self, executor: executor, resumingAt: existingMsgIdx, committedBlocks: committedBlocks)
        // The run's end, however it ends, closes an editor message it began.
        // The run's state is its own, so a send that starts before this
        // epilogue runs is never ended by it.
        let run = beginEditorRun()
        defer { endEditorRun(run) }
        do {
            try await EditorRun.$current.withValue(run) { try await runner.run() }
        } catch {
            finishEditorMessage(run, error is CancellationError || run.stoppedByUser ? .stopped : .failed)
            throw error
        }
        finishEditorMessage(run, run.stoppedByUser ? .stopped
            : runner.endedAtTurnLimit ? .limit
            : runner.endedWithReplyError ? .failed : .completed)
    }
    @Published var clearChatConfirmRequested = false
    @Published var showMentionMenu = false
    @Published var mentionSelectedIndex = -1
    @Published var mentionFilter = ""
    var mentionAnchor = -1
    var pendingThinkingLevel: ThinkingLevel?
}

// MARK: - Borrowed browser pool

extension AIChatViewModel {
    /// Uses `pool` (a Home browser's) for this chat's browser tools until `returnBrowserPool(pool)`. With more than one
    /// window the newer borrow wins: the tabs the chat held on the older pool are given back first.
    func borrowBrowserPool(_ pool: BrowserTabPool) {
        guard borrowedBrowserPool !== pool else { return }
        releaseBorrowedTabs()
        objectWillChange.send()
        borrowedBrowserPool = pool
    }

    /// Back to the chat's own pool. The borrowed one is left as it is, except the tabs this chat's runs held there,
    /// which are given back (C2).
    /// Only `pool`'s return counts: another window's newer borrow stays.
    func returnBrowserPool(_ pool: BrowserTabPool) {
        guard borrowedBrowserPool === pool else { return }
        releaseBorrowedTabs()
        objectWillChange.send()
        borrowedBrowserPool = nil
    }

    /// Before a `browser_use` call: the borrowed pool's tabs in use now, so `noteBorrowedTabs` can tell which the call
    /// took. Nil when the chat uses its own pool.
    func borrowedTabsInUse() -> Set<Int>? {
        guard let pool = borrowedBrowserPool else { return nil }
        return Set(pool.tabs.filter(\.inUse).map(\.id))
    }

    /// After a `browser_use` call: the tabs it took on the borrowed pool are this chat's to give back.
    func noteBorrowedTabs(before: Set<Int>?) {
        guard let before, let pool = borrowedBrowserPool else { return }
        borrowedHeldTabIds.formUnion(Set(pool.tabs.filter(\.inUse).map(\.id)).subtracting(before))
    }

    /// Gives back the borrowed pool's tabs this chat held: no longer in use, grace cancelled.
    func releaseBorrowedTabs() {
        defer { borrowedHeldTabIds = [] }
        guard let pool = borrowedBrowserPool, !borrowedHeldTabIds.isEmpty else { return }
        pool.releaseTabs(ids: borrowedHeldTabIds)
    }
}

enum LLMProviderError: LocalizedError {
    case noCredentials
    var errorDescription: String? { "No API credentials available" }
}
