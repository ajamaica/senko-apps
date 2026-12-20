import AppIntents
import Combine
import GameController
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private let chatLogger = AppLogger(category: "SenkoURL")
private let layoutLogger = AppLogger(category: "InputBarLayout")

/// A chat: the transcript, the composer, the navigation bar and everything
/// they present. The parts live in ChatScreen/ (layout views, presentation
/// modifiers, pure rules); this type owns the state and wires them up.
struct AIChatView: View {
    @Environment(\.colorScheme) private var colorScheme
    var sessionId: String? = nil
    /// The parent's draft id (e.g. "__new__<UUID>"), for notification matching.
    var draftId: String? = nil
    /// Model group a new session binds to (long-press on the new-chat button).
    var initialGroupId: String? = nil

    typealias PendingProviderImport = ProviderImportCandidate

    @Environment(\.senkoWindowActions) private var windowActions
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
    @EnvironmentObject var shareCoordinator: ShareCoordinator
    @StateObject private var cached: CachedViewModel

    /// Always through the StateObject (an @ObservedObject would re-init with the body).
    private var vm: AIChatViewModel { cached.vm }

    private var inputTextBinding: Binding<String> {
        Binding(get: { cached.vm.inputText }, set: { cached.vm.inputText = $0 })
    }

    init(sessionId: String? = nil, draftId: String? = nil, initialGroupId: String? = nil) {
        self.sessionId = sessionId
        self.draftId = draftId
        self.initialGroupId = initialGroupId
        // Built inside the autoclosure, so only the StateObject's first
        // creation looks up the cache — ContentView re-inits this view on
        // every unrelated change it observes.
        _cached = StateObject(wrappedValue: CachedViewModel(sessionId: sessionId, draftId: draftId))
        AIChatViewModel.onAppearTimestamp = CFAbsoluteTimeGetCurrent()
    }

    // Observed so their changes re-render the chat.
    @StateObject private var oauth = ClaudeOAuthManager.shared
    @StateObject private var speechManager = SpeechRecognitionManager.shared
    @ObservedObject private var mentionIndex = FileMentionIndex.shared
    @ObservedObject private var configStore = ProviderConfigStore.shared
    @ObservedObject private var fontSettings = FontSettings.shared
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @ObservedObject private var voiceMode = VoiceModePreference.shared
    @ObservedObject private var voiceOutput = VoiceOutputState.shared
    /// The Face ID state, so the title blurs in step with the gate.
    @ObservedObject private var lockStore = SessionLockStore.shared
    @StateObject private var voiceVM = VoiceInputViewModel()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowSize) private var envWindowSize
    @Environment(\.accessibilityReduceMotion) private var reduceComputerMotion

    @AppStorage("cloudSync.v2.enabled") private var iCloudSyncEnabled: Bool = false
    /// Codex Fast Mode; OpenAIProvider reads the same key per request.
    @AppStorage(OpenAIProvider.fastModeDefaultsKey) private var codexFastModeEnabled: Bool = false
    /// Re-renders on an in-app language switch (UIKit-held strings such as
    /// the field's placeholder follow through updateUIView).
    @AppStorage("appLanguage") private var observedAppLanguage: String = ""
    /// The resized composer's height as a fraction of the window (0 = never resized).
    @AppStorage("chat.composer.heightFraction") private var composerHeightFraction: Double = 0

    // Composer
    @State private var inputFocused: Bool = false
    @State private var inputHasSelection: Bool = false
    @State private var inputIsScrollable: Bool = false
    /// The composer text is at its end (or short); with `inputIsScrollable`
    /// it decides whether a vertical drag scrolls the text or swipes to send.
    @State private var inputAtScrollBottom: Bool = true
    @State private var sendSwipeProgress: CGFloat = 0
    @State private var sendSwipeLocation: CGPoint = .zero
    /// Where swipe-to-send took over from the text's scroll in this drag.
    @State private var sendSwipeAnchor: CGFloat?
    @State private var composerDragOffset: CGFloat = 0
    @State private var attachmentGridHeight: CGFloat = 0
    /// Characters of the dictation already appended to the input.
    @State private var lastRecognizedLength: Int = 0
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    /// Unsent share-extension content is in the composer.
    @State private var hasInjectedShareContent = false

    // Composer height → transcript bottom inset (see composerGeometryChanged).
    @State private var inputBarHeight: CGFloat = 0
    @State private var inputBarHeightDebounce: Task<Void, Never>?
    /// Latest on-screen height reported; a debounced commit uses this.
    @State private var latestInputBarFrameH: CGFloat = 0
    /// Bumped on every geometry report (on- or off-screen), with its time:
    /// the foreground health probe's liveness signal.
    @State private var inputBarGeometryTick: Int = 0
    @State private var inputBarLastGeometryAt: CFAbsoluteTime?
    @State private var inputBarHealthProbe: Task<Void, Never>?
    /// The first on-screen height is applied at once; later ones are debounced.
    @State private var didSeedInputBarHeight = false
    @State private var floatingBarHeight: CGFloat = 0

    // Screen
    @State private var sheets = ChatPresentation()
    @State private var previews = ChatPreviews()
    @State private var isDropTargeted = false
    /// Snapshot of the session count, taken once on appear.
    @State private var totalSessionCount: Int? = nil
    @State private var isForcePulling = false
    @State private var forcePullToast: String?
    @State private var topSafeAreaInset: CGFloat = 59
    /// iPhone Duo's outer display: the title floats as a bubble and the bar has no background.
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var fallbackPulseOpacity: Double = 0
    /// The session's title and category, refreshed when it updates.
    @State private var titlePillSession: ChatSession?
    /// Default title: SOUL.md's name, else "Senko".
    @State private var soulName: String = SoulStore.cachedMetadata.name.isEmpty ? "Senko" : SoulStore.cachedMetadata.name
    /// This chat is the visible screen (false once another page covers it).
    @State private var isChatViewVisible: Bool = false
    @State private var computerBlockID: UUID?
    @State private var computerAvailableWidth: CGFloat = 0

    /// Voice mode is one preference shared by every chat; this is its window here.
    private var voiceInputActive: Bool {
        get { voiceMode.isVoiceActive }
        nonmutating set { voiceMode.isVoiceActive = newValue }
    }

    // MARK: Derived

    /// The window's size (fold, rotation and multitasking aware).
    private var windowSize: CGSize { envWindowSize.orKeyWindowSize }

    /// iPad-sized room (an unfolded foldable too), whatever the idiom.
    private var usesExpandedLayout: Bool {
        WindowMetrics.isExpanded(windowSize: windowSize, idiom: UIDevice.current.userInterfaceIdiom)
    }

    private var maxContentWidth: CGFloat? { ChatLayoutRules.maxContentWidth(regular: hSizeClass == .regular) }

    private var composerPolicy: ComposerHeightPolicy {
        ComposerHeightPolicy(windowHeight: windowSize.height, fraction: composerHeightFraction, dragOffset: composerDragOffset,
                             enabled: usesExpandedLayout, defaultHeight: Self.composerDefaultHeight)
    }

    /// The composer's natural cap, also the least a resize can go to.
    static var composerDefaultHeight: CGFloat { PastableUITextView.defaultMaxHeight }

    private var sendRules: ComposerSendRules {
        ComposerSendRules(text: vm.inputText, isReady: vm.isReady, isProcessing: vm.isProcessing,
                          hasLoadingAttachments: vm.hasLoadingAttachments, attachments: vm.attachments)
    }

    private var swipeToSendAllowed: Bool { !inputIsScrollable || inputAtScrollBottom }

    private var hasOverlayPresented: Bool { sheets.blocksComposerFocus }

    private var toolBarShown: Bool {
        ChatToolSteps.showsFloatingBar(processing: vm.isProcessing, takeover: vm.browserTakeoverActive, messages: vm.messages)
    }

    /// The chat as an entity for Siri; never for a locked chat.
    private var entityActivitySessionId: String? {
        guard let sid = vm.sessionId, !lockStore.appLockEnabled, !lockStore.isLocked(sid) else { return nil }
        return sid
    }

    /// The title blurs while the chat's lock is up; a chat without an id has no lock.
    private var titleIsVisuallyLocked: Bool {
        guard let id = vm.sessionId, !id.isEmpty else { return false }
        return lockStore.isVisuallyLocked(id)
    }

    // MARK: Senko Computer

    private var computerToolBlocks: [AssistantBlock] { ChatToolSteps.blocks(in: vm.messages) }

    /// Expanded windows show the computer themselves (docked or as a sheet).
    private var computerOpener: ((UUID) -> Void)? {
        guard usesExpandedLayout else { return nil }
        return { computerBlockID = $0 }
    }

    private var canDockComputer: Bool {
        ChatLayoutRules.canDockComputer(expanded: usesExpandedLayout, width: computerAvailableWidth)
    }

    private var computerDocked: Bool { canDockComputer && computerBlockID != nil }

    private var computerSheetPresented: Binding<Bool> {
        Binding(get: { computerBlockID != nil && !canDockComputer }, set: { if !$0 { computerBlockID = nil } })
    }

    private var computerPane: some View {
        let steps = computerToolBlocks
        return ToolLiveSheet(toolBlocks: steps, initialIdx: steps.firstIndex { $0.id == computerBlockID } ?? 0,
                             toolSnapshots: vm.toolSnapshots, browserPool: vm.browserTabPool,
                             onBrowserTakeover: { vm.browserTakeoverActive = true },
                             onTakeoverDone: { vm.resumeFromBrowserTakeover() },
                             onClose: { computerBlockID = nil }, isDocked: canDockComputer)
            .id(computerBlockID)
    }

    private var dockedComputer: some View {
        HStack(spacing: 0) {
            computerPane
                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous)
                        .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular)
                }
        }
        .frame(width: ChatLayoutRules.dockedComputerWidth(computerAvailableWidth))
        .padding(12)
        .transition(reduceComputerMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
        .accessibilityIdentifier("Senko Computer pane")
    }

    // MARK: Body

    var body: some View {
        HStack(spacing: 0) {
            chatSurface
                .frame(maxWidth: .infinity)
            if canDockComputer, computerBlockID != nil { dockedComputer }
        }
        .animation(SenkoMotion.animation(.standard, reduceMotion: reduceComputerMotion), value: computerDocked)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { computerAvailableWidth = $0 }
        .environment(\.openSenkoComputer, computerOpener)
        .sheet(isPresented: computerSheetPresented) { computerPane }
        .background(ChatColors.background)
        .onDrop(of: [UTType.image, .movie, .fileURL, .data], isTargeted: $isDropTargeted) { providers in
            // A drop none of whose items can be used is refused, so the system shows it went nowhere.
            handleDropProviders(providers)
        }
        .overlay {
            if isDropTargeted {
                let frame = RoundedRectangle(cornerRadius: SenkoRadius.lg)
                frame
                    .strokeBorder(SenkoColor.ember, style: StrokeStyle(lineWidth: SenkoBorder.strong, dash: [8]))
                    .background(SenkoColor.ember.opacity(SenkoOpacity.bannerTint).clipShape(frame))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .environment(\.chatSessionId, vm.sessionId)
        // "This chat" for Siri and Apple Intelligence.
        .userActivity(SenkoSpotlightIndex.chatActivityType, isActive: entityActivitySessionId != nil) { activity in
            guard let sid = entityActivitySessionId else { return }
            activity.title = titlePillSession?.title ?? soulName
            activity.isEligibleForHandoff = false
            activity.userInfo = ["sessionId": sid]
            activity.appEntityIdentifier = EntityIdentifier(for: SessionEntity.self, identifier: sid)
        }
        .modifier(NavBarStyleModifier(topSafeAreaInset: $topSafeAreaInset, extendsBehindNavigation: !computerDocked,
                                      floatingTitle: sideRail && !computerDocked))
        .tracksSideRail($sideRail)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .background(
            ChatToolbarHost(key: chatToolbarKey, title: {
                ChatPrincipalTitle(cap: ChatLayoutRules.titleWidthCap(windowWidth: windowSize.width)) {
                    ChatTitleButton(key: navTitleKey, largeText: dynamicTypeSize.isAccessibilitySize, sessionId: vm.sessionId,
                                    onSetSpeed: vm.setSpeechSpeed, onTap: { sheets.modelPicker = true })
                }
            }, trailing: {
                optionsButton
            })
            .equatable()
        )
        .modifier(ChatPromptsModifier(vm: vm, sheets: $sheets, toast: forcePullToast,
                                      onTitleSaved: { session, title, category in
                                          Task {
                                              await ChatStore.shared.updateSessionTitle(session.id, title: title, category: category)
                                              refreshTitlePillSession()
                                          }
                                      },
                                      onForcePull: runForcePull,
                                      importProvider: { configStore.importInstanceJSON($0) },
                                      onNewChat: { windowActions?.newChat() }))
        .modifier(ChatResourcesModifier(vm: vm, previews: $previews, inputFocused: $inputFocused,
                                        openLink: handleSenkoURLTap, onMarkdownImage: handleMarkdownImageTap,
                                        openRichBlockURL: openRichBlockURL, dismissCovers: dismissAllOwnedImmersiveCovers,
                                        routeBrokerURL: routeBrokerURL))
        .modifier(ChatToolSheetsModifier(vm: vm, sheets: $sheets, selectedPhotos: $selectedPhotoItems,
                                         onMoveDraft: moveDraft, onPhotosPicked: photosPicked))
        .onAppear(perform: appeared)
        .observingQuickActions(modifier: quickActionObserver)
        .onChange(of: vm.sessionId) { _ in refreshTitlePillSession() }
        .onReceive(NotificationCenter.default.publisher(for: .sessionDidUpdate)) { note in
            guard let sid = vm.sessionId, let updated = note.object as? String, updated == sid else { return }
            refreshTitlePillSession()
        }
        .onChange(of: shareCoordinator.bufferVersion) { version in
            // A share arriving while this chat is already open.
            chatLogger.info("[Share] AIChatView.onChange(bufferVersion)=\(version) sessionId=\(sessionId ?? "nil") draftId=\(draftId ?? "nil") hasBuffer=\(shareCoordinator.pendingShareBuffer != nil)")
            injectPendingShareIfNeeded()
        }
        .onDisappear(perform: disappeared)
        // With the voice panel up and its editor closed there is no
        // legitimate keyboard here, so a stale keyboard inset (iOS can leave
        // one behind across a background snapshot) is ignored outright.
        .ignoresSafeArea(.keyboard, edges: (voiceInputActive && !voiceVM.isEditingTranscript) ? .bottom : [])
        .onChange(of: scenePhase, perform: scenePhaseChanged)
        .onChange(of: deepLink.showTerminal) { show in
            guard show else { return }
            let command = deepLink.terminalInitCommand
            deepLink.showTerminal = false
            deepLink.terminalInitCommand = nil
            Task { @MainActor in
                // A Code project's conversation never opens a terminal from a link (by its stored kind, failing closed):
                // the link's text came from the agent.
                if await vm.isCodeConversation() { return }
                sheets.terminalCommand = command
                sheets.terminal = true
            }
        }
        // VoiceOver hears every turn end, whatever the keyboard setting below.
        .announceChatTurnEnd(isProcessing: vm.isProcessing) {
            if vm.userDidCancel { return .stopped }
            return vm.errorMessage == nil ? .finished : .failed
        }
        .onChange(of: vm.isProcessing) { processing in
            if !processing { replyEnded() }
        }
        // Deep descendants (a tool capsule's menu) read isProcessing from here.
        .environmentObject(vm)
    }

    private var chatSurface: some View {
        ZStack {
            messagesArea
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let error = vm.errorMessage {
                        chatErrorBanner(message: error) { vm.errorMessage = nil }
                    }
                    // senko-wait waits for this chat.
                    if let sid = vm.sessionId { ChatWaits(sessionId: sid) }
                }
                // The tool bar and composer float over the transcript. The
                // popups sit in the same stack, padded up by the composer's
                // height so their bottom meets its top (and covers the tool
                // bar), with a tap-outside catcher underneath them.
                .overlay(alignment: .bottom) { composerStack }
                .overlay { emptyChatHint }
                .overlay { entryLoading }
                .overlay { SessionLockGateOverlay(sessionId: vm.sessionId) }
                .modifier(ChatTransientNote(notice: vm.transientNotice) { shown in
                    if vm.transientNotice == shown { vm.transientNotice = nil }
                })
                #if DEBUG
                .task(id: vm.sessionId) { await ChatTourStates.apply(to: vm) }
                #endif
                .onChange(of: vm.isLoadingSession) { loading in
                    chatLogger.warning("[SpinnerTrace] isLoadingSession → \(loading) sid=\(vm.sessionId?.prefix(8) ?? "nil") msgs=\(vm.messages.count)")
                }
            KernelBootOverlay(status: vm.kernelStatus)
        }
    }

    /// A new chat's quiet invitation, in place of an empty transcript. It never covers loading
    /// or a running turn, and the composer stays the only control.
    private var emptyChatHint: some View {
        let shown = vm.messages.isEmpty && !vm.isLoadingSession && !vm.isProcessing
            && (sessionId == nil || vm.hasCompletedInitialLoad)
        return GeometryReader { proxy in
            // Only where it fits between the bar and the composer: on a short window with the
            // keyboard up (iPhone Duo's outer display) it would run into the title.
            if shown && proxy.size.height > 460 {
                VStack(spacing: 10) {
                    SenkoMark.image(size: .display)
                        .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text("What should Senko do?")
                        .senkoType(.title).foregroundStyle(SenkoColor.ink)
                    Text(verbatim: ChatLayoutRules.keepingLastWordTogether(AppLocalized("Ask in your own words, or add a photo or file with +.")))
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .multilineTextAlignment(.center)
                        // Narrow enough to break into two even lines instead of one line and a stray word.
                        .frame(maxWidth: 260)
                }
                .padding(.horizontal, 32).frame(maxWidth: 420)
                .frame(width: proxy.size.width, height: proxy.size.height).padding(.bottom, 160)
                // Lifts away as the first message arrives.
                .transition(.opacity.combined(with: .offset(y: -16)))
            }
        }
        .animation(SenkoMotion.animation(.emphasized, reduceMotion: reduceComputerMotion), value: shown)
        .allowsHitTesting(false)
    }

    /// The loading dots while entering a session; reloads with content on
    /// screen show nothing (the content stays usable).
    private var entryLoading: some View {
        ZStack {
            if SessionEntryLoading.isShown(hasSessionId: sessionId != nil, messagesEmpty: vm.messages.isEmpty,
                                           hasCompletedInitialLoad: vm.hasCompletedInitialLoad, isLoadingSession: vm.isLoadingSession) {
                SessionLoadingCard()
                    .accessibilityIdentifier("sessionLoadingCard")
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .senkoAnimation(.emphasized, value: vm.isLoadingSession)
        .allowsHitTesting(false)
    }

    private var composerStack: some View {
        ZStack(alignment: .bottom) {
            if vm.showSlashMenu || vm.showMentionMenu {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if vm.showSlashMenu { vm.dismissSlashMenu() } else if vm.showMentionMenu { vm.dismissMentionMenu() }
                    }
            }
            VStack(spacing: 0) {
                ChatFloatingToolPreview(steps: computerToolBlocks, shown: vm.isProcessing || vm.browserTakeoverActive,
                                        snapshots: vm.toolSnapshots, browserPool: vm.browserTabPool, maxContentWidth: maxContentWidth,
                                        onTakeover: { vm.browserTakeoverActive = true },
                                        onTakeoverDone: { vm.resumeFromBrowserTakeover() },
                                        onHeight: { floatingBarHeight = $0 })
                    // Flat in light, the shadow token in dark (as before Style 1.0).
                    .shadow(color: colorScheme == .dark ? SenkoColor.shadow : .clear, radius: SenkoElevation.dialog, x: 0, y: 4)
                composerBar
            }
            // The speech capsule keeps clear of the composer.
            .modifier(SenkoComposerEntrance(draftKey: draftId ?? sessionId ?? "new", enabled: true))
            .capsuleProtectedFrame("inputBar")
            ComposerPopupOverlay(content: popupContent, maxContentWidth: maxContentWidth,
                                 onCommand: { vm.executeSlashCommand($0) },
                                 onSetThinkingLevel: { vm.setThinkingLevel($0) },
                                 onToggleThinking: {
                                     vm.setThinkingLevel(vm.currentThinkingLevel.isEnabled ? .off : .medium)
                                     vm.dismissSlashMenu()
                                 },
                                 onMention: { vm.selectMention($0) })
                .padding(.bottom, inputBarHeight)
        }
    }

    private var popupContent: ComposerPopupContent {
        var content = ComposerPopupContent(slashShown: vm.showSlashMenu, mentionShown: vm.showMentionMenu)
        if vm.showSlashMenu && !vm.filteredSlashCommands.isEmpty {
            content.slash = .init(commands: vm.filteredSlashCommands, selected: vm.slashMenuSelectedIndex,
                                  memoryEnabled: vm.memoryEnabled, thinkingLevel: vm.currentThinkingLevel,
                                  thinkingSupported: vm.currentModelSupportsReasoning, thinkingLevels: vm.availableThinkingLevels)
        } else if vm.showMentionMenu {
            content.mention = .init(rows: vm.filteredMentionEntries, selected: vm.mentionSelectedIndex,
                                    filter: vm.mentionFilter, scanning: FileMentionIndex.shared.isScanning)
        }
        return content
    }

    // MARK: Transcript

    private var messagesArea: some View {
        ChatMessagesArea(
            vm: vm,
            inputFocused: inputFocused,
            actions: ChatTranscriptActions(
                retryMessage: { vm.retryFromMessage($0); vm.forceScrollToBottom.send() },
                retryLast: { vm.retry(); vm.forceScrollToBottom.send() },
                // The same handler as any senko:// link in the transcript.
                // The chat's own button, not a link from the conversation: straight to Settings.
                openSoulSettings: {
                    guard let url = URL(string: "senko://settings/soul") else { return }
                    DeepLinkRouter.handle(url: url, shareCoordinator: shareCoordinator)
                },
                edit: { id in
                    vm.editMessage(id)
                    inputFocused = true
                },
                deleteFrom: { vm.deleteFromMessage($0) },
                withdraw: { vm.withdrawQueuedMessage($0) },
                resume: { vm.resume(); vm.forceScrollToBottom.send() },
                stop: { vm.stopCurrentCommand() },
                compact: { sheets.compactAboveMessage = $0 },
                revertCompact: { Task { await vm.revertCompact() } },
                forceSync: {
                    guard let sid = vm.sessionId else { return }
                    Task {
                        let count = await ChatStore.shared.forceSyncSession(sid)
                        if #available(iOS 17.0, *), count > 0 { SyncCore.shared.scheduleSend(delay: 1) }
                    }
                },
                screenshot: { sheets.screenshot = ChatScreenshotPreview(image: $0) }
            ),
            maxContentWidth: maxContentWidth,
            floatingBarHeight: floatingBarHeight,
            composerHeight: inputBarHeight,
            toolBarShown: toolBarShown,
            messagesEmpty: vm.messages.isEmpty,
            loading: vm.isLoadingSession,
            nearBottom: vm.isNearBottom,
            atFirstTurn: vm.isAtFirstTurn,
            sessionId: vm.sessionId,
            dismissKeyboard: { inputFocused = false },
            showDownloads: { sheets.downloadsPanel = true }
        )
    }

    // MARK: Composer

    private var composerBar: some View {
        let rules = sendRules
        return ChatComposerBar(
            suspended: vm.isSuspended,
            attachments: attachmentStrip,
            field: composerField,
            leading: AnyView(HStack(spacing: ComposerMetrics.rowSpacing) {
                ComposerCircleButton(systemImage: "plus", label: Text("Add attachment"), id: "chat.composer.attach") {
                    inputFocused = false
                    vm.dismissSlashMenu()
                    vm.dismissMentionMenu()
                    sheets.pendingSource = nil
                    sheets.attachmentMenu = true
                }
                if vm.editingMessageIndex != nil { ComposerEditExitButton { vm.cancelEdit() } }
            }),
            trailing: AnyView(HStack(spacing: ComposerMetrics.rowSpacing) {
                ComposerMicButton(isVoiceActive: voiceInputActive, inputFocused: $inputFocused, id: "chat.composer.mic", onTap: micTapped)
                let enqueues = rules.buttonState == .enqueue
                ComposerSendButton(state: rules.buttonState, sendID: "chat.composer.send", stopID: "chat.composer.stop",
                                   onSend: { if enqueues { performEnqueue() } else { performSend() } },
                                   onStop: { vm.cancel() })
            }),
            maxContentWidth: maxContentWidth,
            speech: speechManager,
            live: ComposerLiveState(
                hasSelection: { inputHasSelection },
                swipeAllowed: { swipeToSendAllowed },
                voiceActive: { voiceInputActive },
                hasText: { !vm.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty },
                canSend: { sendRules.canSend },
                canEnqueue: { sendRules.canEnqueue },
                composerHeight: { inputBarHeight }
            ),
            hintEnqueues: rules.swipeEnqueues,
            inputFocused: $inputFocused,
            swipeProgress: $sendSwipeProgress,
            swipeLocation: $sendSwipeLocation,
            swipeAnchor: $sendSwipeAnchor,
            onRecognizedText: recognizedTextChanged,
            onGeometry: composerGeometryChanged,
            onSend: performSend,
            onEnqueue: performEnqueue
        )
    }

    private var attachmentStrip: AnyView? {
        guard !vm.attachments.isEmpty || vm.loadingVideoCount > 0 else { return nil }
        return AnyView(ComposerAttachmentStrip(
            attachments: vm.attachments, loadingVideoCount: vm.loadingVideoCount, gridHeight: $attachmentGridHeight,
            onRemove: { vm.removeAttachment($0) },
            onMove: { from, to in withSenkoAnimation(.standard) { vm.moveAttachment(fromID: from, toID: to) } }
        ))
    }

    /// The text field, or the voice panel in voice mode. Type-erased: the
    /// field's generic type inline here once overflowed the runtime's
    /// type-metadata decoder.
    private var composerField: AnyView {
        let topPadding = ChatLayoutRules.fieldTopPadding(hasAttachments: !vm.attachments.isEmpty, loadingVideos: vm.loadingVideoCount)
        if voiceInputActive {
            return AnyView(
                InlineVoiceInputView(
                    viewModel: voiceVM,
                    inputText: inputTextBinding,
                    onPasteImage: { vm.addImageAttachment($0) },
                    onPasteFile: { vm.addFileAttachment(from: $0) },
                    // Recent turns from the loaded list (no database read here).
                    conversationContext: { voiceCorrectionContext(from: vm.messages) },
                    assistantBusy: vm.isProcessing,
                    assistantError: vm.errorMessage,
                    onConversationSend: { text in
                        guard !vm.isProcessing, vm.isReady, !text.isEmpty else { return false }
                        vm.inputText = text
                        performSend()
                        // Slash commands, the context-limit refusal and send()'s own guard start no turn;
                        // a turn sets isProcessing before send() returns.
                        return vm.isProcessing
                    }
                )
                .id(draftId ?? sessionId ?? "voice-draft")
            )
        }
        let policy = composerPolicy
        let field = PastableTextView(
            text: inputTextBinding,
            isFocused: $inputFocused,
            hasSelection: $inputHasSelection,
            isScrollable: $inputIsScrollable,
            isAtScrollBottom: $inputAtScrollBottom,
            placeholder: AppLocalized("Ask Senko…"),
            onPasteImage: { vm.addImageAttachment($0) },
            onPasteFile: { vm.addFileAttachment(from: $0) },
            onReturnKey: handleReturnKey,
            onArrowUp: menuTakesArrowUp,
            onArrowDown: menuTakesArrowDown,
            onTab: menuTakesTab,
            onCaretChange: { vm.inputCaret = $0 },
            onSelectionReplace: { before, after in
                // Select-and-replace edits feed the voice-correction learner
                // (source text_input), off the keystroke path; its consent
                // and phonetic gates drop anything that doesn't qualify.
                Task.detached(priority: .utility) {
                    await VoiceCorrectionRecorder.shared.recordEdit(before: before, after: after, locale: "zh", source: "text_input")
                }
            },
            desiredCaret: vm.pendingCaret,
            // A resized composer raises the text view's own growth cap with it.
            maxHeightOverride: policy.textHeight,
            accessibilityLabel: AppLocalized("Message")
        )
        return AnyView(ComposerFieldFrame(field: field, fixedHeight: policy.textHeight, topPadding: topPadding,
                                          resizable: usesExpandedLayout, handle: {
            ComposerResizeHandle(
                onDrag: { composerDragOffset = -$0 },
                onDragEnd: { translation in
                    let resolved = composerPolicy.heightAfterDrag(translation: translation)
                    composerDragOffset = 0
                    composerHeightFraction = composerPolicy.fractionToStore(for: resolved)
                },
                onDoubleTap: {
                    let target = composerPolicy.toggledHeight
                    withSenkoAnimation(.standard) {
                        composerHeightFraction = composerPolicy.fractionToStore(for: target)
                    }
                }
            )
        }))
    }

    private func micTapped() {
        if vm.showSlashMenu { vm.dismissSlashMenu() }
        if voiceInputActive {
            // Back to text, keeping the transcript (the composer mirrors it).
            voiceVM.reset(clearTranscript: false)
            withSenkoAnimation(.standard) { voiceInputActive = false }
        } else {
            enterVoiceInput()
        }
    }

    /// The chat mic, widgets and shortcuts share one voice engine and composer.
    private func enterVoiceInput() {
        if speechManager.state == .recording { speechManager.stopRecording() }
        inputFocused = false
        vm.voiceUsedInComposition = true
        VoiceModePreference.shared.enteredFromText = true
        withSenkoAnimation(.standard) { voiceInputActive = true }
    }

    /// Dictation appends only what is new since the last update.
    private func recognizedTextChanged(_ text: String) {
        guard speechManager.state == .recording || !text.isEmpty else { return }
        if text.count > lastRecognizedLength {
            vm.inputText += String(text.dropFirst(lastRecognizedLength))
        }
        lastRecognizedLength = text.count
    }

    private func handleReturnKey() {
        if vm.showMentionMenu && vm.executeSelectedMention() { return }
        if vm.showSlashMenu && vm.executeSelectedSlashCommand() { return }
        switch ComposerReturnAction.resolve(sendRules) {
        case .enqueue: performEnqueue()
        case .send: performSend()
        case .nothing: break
        }
    }

    // The three keys below go to an open menu, the file menu first; each says whether it took the key.
    // A file menu with no rows takes no key, so the caret still moves.

    private func menuTakesArrowUp() -> Bool {
        if vm.showMentionMenu, !vm.filteredMentionEntries.isEmpty {
            vm.mentionMenuUp()
        } else if vm.showSlashMenu {
            vm.slashMenuUp()
        } else {
            return false
        }
        return true
    }

    private func menuTakesArrowDown() -> Bool {
        if vm.showMentionMenu, !vm.filteredMentionEntries.isEmpty {
            vm.mentionMenuDown()
        } else if vm.showSlashMenu {
            vm.slashMenuDown()
        } else {
            return false
        }
        return true
    }

    /// Tab commits the highlighted file, or completes the highlighted command without running it.
    private func menuTakesTab() -> Bool {
        if vm.showMentionMenu {
            // Nothing to commit leaves Tab to the field.
            return vm.executeSelectedMention()
        } else if vm.showSlashMenu {
            vm.slashMenuAutocomplete()
        } else {
            return false
        }
        return true
    }

    /// Drops the software keyboard (a hardware keyboard keeps focus, so the
    /// next message can be typed straight away).
    private func releaseKeyboardUnlessHardware() {
        guard GCKeyboard.coalesced == nil else { return }
        inputFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func stopDictation() {
        if speechManager.state == .recording { speechManager.stopRecording() }
        speechManager.recognizedText = ""
        lastRecognizedLength = 0
    }

    private func performEnqueue() {
        releaseKeyboardUnlessHardware()
        vm.forceScrollToBottom.send()
        stopDictation()
        vm.enqueuePrompt()
        // The queued text is gone from the composer; so is the voice transcript.
        if voiceInputActive { voiceVM.clearAndRearm() }
    }

    private func performSend() {
        // A slash command runs instead of being sent.
        if vm.tryExecuteInputAsSlashCommand() { return }
        chatLogger.info("🔑DRAFT performSend vm=\(vm.vmInstanceId) vm.sessionId=\(vm.sessionId ?? "nil") draftId=\(draftId ?? "nil") inputText='\(String(vm.inputText.prefix(50)))' isProcessing=\(vm.isProcessing)")
        releaseKeyboardUnlessHardware()
        // The reply should scroll into view.
        vm.forceScrollToBottom.send()
        stopDictation()
        hasInjectedShareContent = false
        // send() consumes inputText; clearing the voice transcript first would
        // mirror "" into it and send nothing. Re-arm listening only after.
        vm.send()
        if voiceInputActive { voiceVM.clearAndRearm() }
    }

    // MARK: Composer height

    /// The composer's global frame changed. Its height becomes the
    /// transcript's bottom inset: the first on-screen height at once (so the
    /// list lands on the real bottom straight away), later ones debounced
    /// past the panel's 280 ms animations and re-checked once more, so the
    /// inset can't freeze on a mid-animation frame.
    private func composerGeometryChanged(_ frame: CGRect) {
        let height = frame.size.height
        guard height > 0 else { return }
        let window = inputBarWindowBounds()
        let onscreen = ComposerGeometryRules.isOnscreen(frame: frame, window: window)
        // Recorded before either commit path reads it.
        if onscreen { latestInputBarFrameH = height }
        // Any report — even off-screen — shows the composer is still laying out.
        inputBarGeometryTick &+= 1
        inputBarLastGeometryAt = CFAbsoluteTimeGetCurrent()

        if !didSeedInputBarHeight, onscreen {
            seedComposerHeight(height, frame: frame)
            return
        }
        guard onscreen else {
            layoutLogger.info("inputBarHeight discarded=\(height) offscreen x=\(Int(frame.minX))…\(Int(frame.maxX)) win=\(Int(window.minX))…\(Int(window.maxX))")
            return
        }
        let voiceAtCapture = voiceInputActive
        inputBarHeightDebounce?.cancel()
        // The new wait replaces the old one.
        inputBarHeightDebounce = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled else { return }
            // A one-frame voice/text branch flip measured the wrong field.
            if voiceAtCapture != voiceInputActive {
                layoutLogger.info("inputBarHeight discarded=\(height) branchSwap voice=\(voiceAtCapture)→\(voiceInputActive)")
                return
            }
            let committed = latestInputBarFrameH > 0 ? latestInputBarFrameH : height
            inputBarHeight = committed
            layoutLogger.info("inputBarHeight settled=\(committed) x=\(Int(frame.minX))\(abs(committed - height) > 0.5 ? " (armedWith=\(height), used latest)" : "")")
            // Even the latest frame can be an animation tail: look once more.
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled, voiceAtCapture == voiceInputActive else { return }
            if let settled = ComposerGeometryRules.correction(committed: committed, latest: latestInputBarFrameH) {
                inputBarHeight = settled
                layoutLogger.info("inputBarHeight CORRECTED \(committed)→\(settled) — commit had caught an animation-tail frame")
            }
        }
    }

    /// The first height, applied synchronously, then confirmed against the
    /// freshest report once the panel's animation has surely ended.
    private func seedComposerHeight(_ height: CGFloat, frame: CGRect) {
        didSeedInputBarHeight = true
        inputBarHeightDebounce?.cancel()
        inputBarHeight = height
        layoutLogger.info("inputBarHeight seeded=\(height) x=\(Int(frame.minX))")
        let seededInVoice = voiceInputActive
        inputBarHeightDebounce = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            if Task.isCancelled { return }
            // The field measured may have been swapped for the other one meanwhile.
            guard seededInVoice == voiceInputActive else { return }
            if let settled = ComposerGeometryRules.correction(committed: height, latest: latestInputBarFrameH) {
                inputBarHeight = settled
                layoutLogger.info("inputBarHeight SEED-CORRECTED \(height)→\(settled) — seed had caught an animation frame")
            }
        }
    }

    /// The hosting window's bounds in the global space onGeometryChange
    /// uses (not the screen: iPad multitasking and Catalyst windows are
    /// sub-rects of it); the screen before a key window exists.
    private func inputBarWindowBounds() -> CGRect {
        keyWindow()?.bounds ?? WindowMetrics.bounds()
    }

    private func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
    }

    // MARK: Lifecycle

    private func appeared() {
        // Transcript rows are hosted apart from this view: their links reach its previews through the view model.
        vm.screenLinkRouter = deliverChatLink
        let sinceInit = (CFAbsoluteTimeGetCurrent() - AIChatViewModel.onAppearTimestamp) * 1000
        chatLogger.info("[SessionLoad] onAppear T+\(String(format: "%.0f", sinceInit))ms isNew=\(cached.isNew) msgs=\(vm.messages.count)")
        // Re-entering the same session keeps this view's state (it is keyed
        // by session id), including a possibly wrong height; re-arming the
        // seed lets the next geometry report re-measure.
        didSeedInputBarHeight = false
        inputBarHeightDebounce?.cancel()
        inputBarHeightDebounce = nil
        layoutLogger.info("inputBarHeight re-arm seed on appear (was \(inputBarHeight))")
        // A draft whose first send already stored its chat keeps it: the view
        // was rebuilt mid-turn (or appears again) with the running view model.
        let stored = ChatSessionBinding.stored(viewSessionId: sessionId, viewModelSessionId: vm.sessionId)
        vm.sessionId = stored
        vm.draftId = draftId
        vm.initialGroupId = initialGroupId
        // A bare COUNT(*), off the main actor (a full session listing here
        // once stalled the session load queued behind it).
        countSessionsOnce()
        if let stored { AIChatViewModel.activeSessionId = stored }
        vm.ensureKernelBooted()
        if let stored {
            loadOrReuse(stored)
        } else {
            chatLogger.info("🔄SESSION AIChatView.onAppear nil sessionId — draft mode")
            // A new draft: ready to type.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if !hasOverlayPresented && isChatViewVisible { inputFocused = true }
            }
        }
        chatLogger.info("[Share] AIChatView.onAppear: sessionId=\(sessionId ?? "nil") bufferVersion=\(shareCoordinator.bufferVersion) hasBuffer=\(shareCoordinator.pendingShareBuffer != nil)")
        injectPendingShareIfNeeded()
        injectPendingTransferIfNeeded()
        isChatViewVisible = true
        refreshTitlePillSession()
        // A quick action waiting for this chat can proceed now.
        tryMarkWorkflowChatReady(reason: "onAppear")
    }

    /// One lookup per screen, however often it appears.
    private func countSessionsOnce() {
        guard totalSessionCount == nil else { return }
        // Counted off the main actor; only the result comes back to it.
        let lookup = Task.detached(priority: .utility) { await ChatStore.shared.sessionCount() }
        Task { @MainActor in totalSessionCount = await lookup.value }
    }

    private func loadOrReuse(_ sessionId: String) {
        if cached.isNew || (vm.messages.isEmpty && !vm.isLoadingSession) {
            // New VM, or a cached one that came back empty (iOS 16 can
            // recreate the StateObject).
            chatLogger.info("🔄SESSION AIChatView.onAppear loading session \(sessionId) isNew=\(cached.isNew) msgs=\(vm.messages.count)")
            // userInitiated, so opening wins the ChatStore queue over sidebar refreshes.
            Task(priority: .userInitiated) {
                _ = await ChatStore.shared.repairSessionIfNeeded(sessionId: sessionId)
                await vm.loadSession()
            }
        } else if vm.messages.isEmpty && vm.isLoadingSession {
            // An earlier instance's load is still running: wait (up to 2 s),
            // then load again if nothing arrived.
            chatLogger.info("🔄SESSION AIChatView.onAppear WAITING for in-flight load session=\(sessionId)")
            Task {
                for _ in 0..<20 {
                    try? await Task.sleep(nanoseconds: 100_000_000)
                    if !vm.isLoadingSession { break }
                }
                if vm.messages.isEmpty && !vm.isLoadingSession {
                    chatLogger.warning("🔄SESSION AIChatView.onAppear RETRY load — messages still empty after in-flight load for \(sessionId)")
                    await vm.loadSession()
                }
            }
        } else {
            let reuseStart = CFAbsoluteTimeGetCurrent()
            chatLogger.info("🔄SESSION AIChatView.onAppear REUSING cached vm for \(sessionId) isProcessing=\(vm.isProcessing) msgs=\(vm.messages.count)")
            // Another session may have taken the mount meanwhile.
            vm.mountSenko(for: sessionId)
            // Sync may have landed rows while away; the reload only re-renders
            // on a difference. A running turn owns the transcript, so not then.
            vm.consumeDeferredSnapshotIfNeeded()
            let transcriptBusy = vm.isProcessing || vm.isCompacting
            if !transcriptBusy {
                Task { @MainActor in await vm.reloadMessagesFromDB(reason: "AIChatView.onAppear-reuse") }
            }
            let mountElapsed = (CFAbsoluteTimeGetCurrent() - reuseStart) * 1000
            // No load will run, so nothing else scrolls to the bottom.
            if !vm.messages.isEmpty { vm.forceScrollToBottom.send() }
            let totalElapsed = (CFAbsoluteTimeGetCurrent() - reuseStart) * 1000
            chatLogger.info("[SessionLoad] \(sessionId) — REUSE: \(String(format: "%.1f", totalElapsed))ms [mount: \(String(format: "%.1f", mountElapsed)) | msgs: \(vm.messages.count)]")
        }
    }

    private func disappeared() {
        isChatViewVisible = false
        // The probe would describe a composer that no longer exists.
        inputBarHealthProbe?.cancel()
        inputBarHealthProbe = nil
        if speechManager.state == .recording { speechManager.stopRecording() }
        // A responder left focused here keeps the keyboard's inset on the
        // window, which then lifts the home screen's bottom bar.
        inputFocused = false
        if let window = keyWindow(), window.endEditing(true) {
            layoutLogger.info("chat onDisappear — released a lingering first responder (would have left a phantom keyboard inset on the window)")
        }
        chatLogger.info("🔑DRAFT AIChatView.onDisappear vm=\(vm.vmInstanceId) sessionId=\(sessionId ?? "nil") draftId=\(draftId ?? "nil") vm.sessionId=\(vm.sessionId ?? "nil") vm.isProcessing=\(vm.isProcessing)")
    }

    private var voicePanelWithoutEditor: Bool { voiceInputActive && !voiceVM.isEditingTranscript }

    private func scenePhaseChanged(_ phase: ScenePhase) {
        if phase == .active { cameToForeground() }
        if phase != .active, voicePanelWithoutEditor, let window = keyWindow() {
            // Finish any keyboard dismissal before the suspend snapshot, so
            // no half-dismissed inset survives into the next foreground.
            let hadResponder = window.endEditing(true)
            UIView.performWithoutAnimation { window.layoutIfNeeded() }
            layoutLogger.info("[voice-bgfg] scene \(phase == .inactive ? "inactive" : "background") — forced keyboard-dismiss completion (hadResponder=\(hadResponder)) voice=\(voiceInputActive) editing=\(voiceVM.isEditingTranscript)")
        }
        if phase != .active, speechManager.state == .recording { speechManager.stopRecording() }
    }

    private func cameToForeground() {
        // Geometry reported while backgrounded is stale; a fresh report follows.
        inputBarHeightDebounce?.cancel()
        inputBarHeightDebounce = nil
        // …unless the composer stopped reporting altogether (seen on device
        // after rapid inactive/active cycles): then re-measure from scratch,
        // as leaving and re-entering the chat would.
        let committed = inputBarHeight
        let latest = latestInputBarFrameH
        let sinceReport = inputBarLastGeometryAt.map { CFAbsoluteTimeGetCurrent() - $0 } ?? -1
        if ComposerGeometryRules.needsReseed(seeded: didSeedInputBarHeight, latest: latest, committed: committed) {
            didSeedInputBarHeight = false
            layoutLogger.info("[voice-bgfg] scene active — composer geometry stale (committed=\(committed) latest=\(latest) lastReport=\(String(format: "%.1f", sinceReport))s ago); re-arming seed so the next callback re-measures")
        }
        // Say so when the composer did not wake up.
        inputBarHealthProbe?.cancel()
        let baseline = inputBarGeometryTick
        inputBarHealthProbe = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            let age = inputBarLastGeometryAt.map { CFAbsoluteTimeGetCurrent() - $0 } ?? -1
            if inputBarGeometryTick != baseline {
                layoutLogger.info("[InputBarHealth] OK after foreground — composer re-reported geometry (h=\(latestInputBarFrameH) committed=\(inputBarHeight))")
            } else {
                layoutLogger.error("[InputBarHealth] STALLED — no geometry callback 900ms after foreground. committed=\(inputBarHeight) latest=\(latestInputBarFrameH) lastReport=\(String(format: "%.1f", age))s ago voice=\(voiceInputActive) editing=\(voiceVM.isEditingTranscript) seeded=\(didSeedInputBarHeight). The composer host is not laying out; expect a blank bottom area. Leaving and re-entering the session rebuilds it.")
            }
        }
        // Voice panel without the editor: no responder belongs here.
        if voicePanelWithoutEditor, let window = keyWindow(), window.endEditing(true) {
            layoutLogger.info("[voice-bgfg] scene active — released a resurrected responder (voice mode, not editing)")
        }
    }

    /// A reply ended: bring the keyboard back (setting on by default), unless
    /// the turn was a retry, after a beat without a hardware keyboard, and
    /// only for a short reply in a chat still idle and in view.
    private func replyEnded() {
        guard ReplyFocusPolicy.isEnabled(UserDefaults.standard.object(forKey: "chat.autoFocusAfterReply")) else { return }
        let wasRetry = vm.turnStartedByRetry
        vm.turnStartedByRetry = false
        switch ReplyFocusPolicy.decide(wasRetry: wasRetry, hardwareKeyboard: GCKeyboard.coalesced != nil) {
        case .none:
            return
        case .focusNow:
            inputFocused = true
        case .checkLater:
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if ReplyFocusPolicy.shouldFocusLater(overlay: hasOverlayPresented, visible: isChatViewVisible,
                                                     processing: vm.isProcessing, queueEmpty: vm.promptQueue.isEmpty,
                                                     retryStarted: vm.turnStartedByRetry,
                                                     lastAssistantLength: ReplyFocusPolicy.lastAssistantLength(vm.messages)) {
                    inputFocused = true
                }
            }
        }
    }

    // MARK: Quick actions

    /// The id this view stands for in the navigation stack: the draft id
    /// until a draft's session exists (vm.sessionId stays nil until then).
    private var quickActionMatchId: String? { sessionId ?? draftId }

    private var quickActionObserver: QuickActionObserverModifier {
        QuickActionObserverModifier(sessionId: quickActionMatchId, isVisible: isChatViewVisible,
                                    onWaitingMatch: { tryMarkWorkflowChatReady(reason: "modifier-waiting") },
                                    onChatReady: { applyQuickAction($0) })
    }

    /// Tells a waiting quick action this chat is mounted and showing (it
    /// ignores the call unless it waits for this id).
    private func tryMarkWorkflowChatReady(reason: String) {
        guard let sid = quickActionMatchId, isChatViewVisible else { return }
        guard case .waitingForChatMount(_, let target) = QuickActionWorkflow.shared.state, target == sid else { return }
        chatLogger.info("[QuickAction] tryMarkWorkflowChatReady reason=\(reason) sid=\(sid)")
        QuickActionWorkflow.shared.markChatReady(sessionId: sid)
    }

    private func applyQuickAction(_ action: ChatLaunchAction) {
        chatLogger.info("[QuickAction] applyQuickAction action=\(String(describing: action)) showCamera=\(sheets.camera) hasOverlay=\(hasOverlayPresented) chatVisible=\(isChatViewVisible)")
        // A late delivery to a view that has gone: the workflow retries.
        guard isChatViewVisible else {
            chatLogger.info("[QuickAction] applyQuickAction skipped — view not visible")
            return
        }
        switch action {
        case .startVoice:
            enterVoiceInput()
            QuickActionWorkflow.shared.markCoverPresented()
        case .openCamera:
            // The keyboard goes so the camera doesn't fight the composer.
            inputFocused = false
            sheets.camera = true
            chatLogger.info("[QuickAction] openCamera — showCamera=true")
        }
    }

    // MARK: Shares and transfers

    /// A provider export (providerType, credentialType, models — the fields
    /// `importInstanceJSON` keys on): its JSON; nil for anything else.
    static func providerExportJSON(at url: URL) -> String? {
        guard url.pathExtension.lowercased() == "json",
              let data = try? Data(contentsOf: url),
              let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = fields["providerType"] as? String, ProviderType(rawValue: type) != nil,
              fields["credentialType"] is String,
              fields["models"] is [Any] else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Takes the pending share — only if it was routed to this chat (a nil
    /// destination, as on cold launch, also counts).
    private func injectPendingShareIfNeeded() {
        guard shareCoordinator.bufferTargets(sessionId, draftId: draftId) else {
            chatLogger.info("[Share] injectPendingShareIfNeeded — buffer is addressed to another session (mine: sessionId=\(sessionId ?? "nil") draftId=\(draftId ?? "nil")); leaving it")
            return
        }
        guard let pending = shareCoordinator.consumeBuffer() else {
            chatLogger.info("[Share] injectPendingShareIfNeeded — no buffer or expired")
            return
        }
        chatLogger.info("[Share] Injecting \(pending.items.count) items into chat")
        for (index, item) in pending.items.enumerated() {
            switch item.kind {
            case .inlineText:
                chatLogger.info("[Share] item[\(index)] inlineText: \(String(item.value.prefix(100)))")
                for piece in ComposerTextMerge.sharedAppends(item.value, inputEmpty: vm.inputText.isEmpty) { vm.inputText += piece }
            case .attachment:
                // "Ask Senko" sends at once, so its file is attached now: the import-or-attach question
                // for a provider export would answer after the message had gone.
                ingestSharedFile(item.value, index: index, offersProviderImport: pending.action != .ask)
            }
        }
        SharedContainerStore.cleanSharedFiles()
        chatLogger.info("[Share] Injection complete. inputText='\(String(self.vm.inputText.prefix(100)))' attachments=\(self.vm.attachments.count)")
        hasInjectedShareContent = true
        if pending.action == .ask {
            // "Ask Senko" came with its question: it goes out as the send button would send it.
            DispatchQueue.main.async { performSend() }
            return
        }
        if !vm.inputText.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if isChatViewVisible { inputFocused = true }
            }
        }
    }

    private func ingestSharedFile(_ name: String, index: Int, offersProviderImport: Bool = true) {
        guard let directory = SharedContainerStore.sharedFileDirectory else {
            chatLogger.error("[Share] item[\(index)] sharedFileDirectory is nil!")
            return
        }
        let fileURL = directory.appendingPathComponent(name)
        let exists = FileManager.default.fileExists(atPath: fileURL.path)
        chatLogger.info("[Share] item[\(index)] attachment: \(name) exists=\(exists) path=\(fileURL.path)")
        guard exists else { return }
        // The first provider export asks import-or-attach (the prompt is
        // modal). The shared original is cleaned up below, so the attach
        // branch gets a temporary copy.
        if offersProviderImport, sheets.providerImport == nil, let json = Self.providerExportJSON(at: fileURL) {
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("provider-share-\(UUID().uuidString).json")
            try? FileManager.default.copyItem(at: fileURL, to: copy)
            sheets.providerImport = ProviderImportCandidate(json: json, fileURL: copy)
            chatLogger.info("[Share] item[\(index)] detected Provider export JSON — prompting import vs attachment")
            return
        }
        vm.addFileAttachment(from: fileURL)
        chatLogger.info("[Share] item[\(index)] addFileAttachment done, attachments count=\(self.vm.attachments.count)")
    }

    /// Takes a "Move to…" stash addressed to this chat — by session id, or
    /// by draft id for a chat that doesn't exist yet.
    private func injectPendingTransferIfNeeded() {
        guard let transfer = ViewModelCache.pendingTransfer else { return }
        guard transfer.targetId == vm.sessionId || transfer.targetId == draftId else {
            // Not ours; the real target claims it, staleness discards it.
            if transfer.isStale {
                ViewModelCache.discardPendingTransfer(reason: "its target \(transfer.targetId) never appeared")
            }
            return
        }
        if transfer.isStale {
            ViewModelCache.discardPendingTransfer(reason: "its target \(transfer.targetId) appeared too late")
            return
        }
        ViewModelCache.pendingTransfer = nil
        chatLogger.info("[MoveTo] Injecting transfer: text='\(String(transfer.inputText.prefix(50)))' attachments=\(transfer.attachments.count) existing=\(vm.attachments.count)")
        if !vm.attachments.isEmpty {
            chatLogger.info("[MoveTo] Clearing \(vm.attachments.count) stale attachments from target session")
            for attachment in vm.attachments { try? FileManager.default.removeItem(at: attachment.cacheURL) }
            vm.attachments.removeAll()
        }
        for piece in ComposerTextMerge.transferAppends(transfer.inputText, inputEmpty: vm.inputText.isEmpty) { vm.inputText += piece }
        vm.attachments = transfer.attachments
        if let source = transfer.source { vm.sessionSource = source }
        // Once settled, and the source's keyboard is gone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if isChatViewVisible { inputFocused = true }
        }
    }

    /// "Move to…" picked a chat: stage the draft for it, clear this composer,
    /// navigate. Unclaimed after the stale window, the draft comes back.
    private func moveDraft(to targetId: String) {
        let movedText = vm.inputText
        let movedAttachments = vm.attachments
        let stash = ViewModelCache.PendingTransfer(targetId: targetId, inputText: movedText, attachments: movedAttachments)
        ViewModelCache.pendingTransfer = stash
        // The attachments' files stay: the stash and a restore share them.
        vm.inputText = ""
        vm.attachments.removeAll()
        hasInjectedShareContent = false
        DispatchQueue.main.asyncAfter(deadline: .now() + ViewModelCache.PendingTransfer.staleAfter) {
            // This exact stash (a newer move to the same chat replaces it).
            guard let stranded = ViewModelCache.pendingTransfer, stranded.targetId == targetId,
                  stranded.createdAt == stash.createdAt else { return }
            ViewModelCache.pendingTransfer = nil
            chatLogger.info("[MoveTo] Transfer to \(targetId) was never consumed — restoring content to source session")
            switch ComposerTextMerge.restoringUnclaimed(movedText, inputEmpty: vm.inputText.isEmpty) {
            case .replace(let text): vm.inputText = text
            case .append(let text): vm.inputText += text
            case .none: break
            }
            vm.attachments.append(contentsOf: movedAttachments)
        }
        inputFocused = false
        // After the sheet's dismissal animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NotificationCenter.default.post(name: .moveInputToSession, object: nil, userInfo: ["targetId": targetId])
        }
    }

    // MARK: Photos

    /// Picked photos and videos: a loading chip per item at once, then all
    /// loaded concurrently, each chip resolving in place (sending waits
    /// until every one settles).
    private func photosPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        vm.addPickedMedia(items)
        selectedPhotoItems = []
    }

    // MARK: Drops

    /// Files, images and videos dropped from other apps.
    /// Starts loading every usable item; true when at least one was usable.
    private func handleDropProviders(_ providers: [NSItemProvider]) -> Bool {
        chatLogger.info("[Drop] handleDropProviders called with \(providers.count) provider(s)")
        var used = 0
        for (index, provider) in providers.enumerated() {
            switch ChatDropRules.handler(for: provider) {
            case .fileURL?: dropFileURL(provider, index: index)
            case .image?: dropImage(provider, index: index)
            case .fileRepresentation(let type)?: dropFileRepresentation(provider, type: type, index: index)
            case nil:
                chatLogger.info("[Drop] provider[\(index)] SKIPPED — not a file the chat can use")
                continue
            }
            used += 1
        }
        return used > 0
    }

    /// Files, photos and documents (the usual iPad drop).
    private func dropFileURL(_ provider: NSItemProvider, index: Int) {
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, error in
            if let error {
                chatLogger.error("[Drop] provider[\(index)] loadItem fileURL error: \((error as NSError).domain) \((error as NSError).code)")
                return
            }
            guard let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) else {
                chatLogger.error("[Drop] provider[\(index)] loadItem fileURL failed to parse — item type: \(type(of: item))")
                return
            }
            chatLogger.info("[Drop] provider[\(index)] fileURL loaded")
            DispatchQueue.main.async { vm.addFileAttachment(from: url) }
        }
    }

    /// An image without a file URL (dragged from Photos).
    private func dropImage(_ provider: NSItemProvider, index: Int) {
        provider.loadObject(ofClass: UIImage.self) { item, error in
            if let error {
                chatLogger.error("[Drop] provider[\(index)] loadObject UIImage error: \((error as NSError).domain) \((error as NSError).code)")
                return
            }
            guard let image = item as? UIImage else {
                chatLogger.error("[Drop] provider[\(index)] loadObject UIImage returned nil")
                return
            }
            chatLogger.info("[Drop] provider[\(index)] UIImage loaded: \(image.size)")
            DispatchQueue.main.async { vm.addImageAttachment(image) }
        }
    }

    /// Any other data, copied out of the provider's temporary file.
    private func dropFileRepresentation(_ provider: NSItemProvider, type: String, index: Int) {
        chatLogger.info("[Drop] provider[\(index)] fallback loadFileRepresentation contentType=\(type)")
        provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
            if let error {
                chatLogger.error("[Drop] provider[\(index)] loadFileRepresentation error: \((error as NSError).domain) \((error as NSError).code)")
                return
            }
            guard let url else {
                chatLogger.error("[Drop] provider[\(index)] loadFileRepresentation returned nil URL")
                return
            }
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString.prefix(8) + "_" + url.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: url, to: copy)
                chatLogger.info("[Drop] provider[\(index)] file copied")
                DispatchQueue.main.async { vm.addFileAttachment(from: copy) }
            } catch {
                chatLogger.error("[Drop] provider[\(index)] copyItem failed: \((error as NSError).domain) \((error as NSError).code)")
            }
        }
    }

    // MARK: Links and media

    private func handleSenkoURLTap(_ url: URL) -> OpenURLAction.Result {
        routeSenkoURL(url) ? .handled : .systemAction
    }

    /// A card's openURL behaves like a tapped markdown link, with the system as fallback.
    private func openRichBlockURL(_ url: URL) {
        if !routeSenkoURL(url) { UIApplication.shared.open(url) }
    }

    /// Opens a link from the transcript: web pages in the preview, senko://
    /// routes where they belong, chat files in the preview for their type.
    /// False when the system should open it. A Code conversation's app links
    /// stop here, before anything is published (ChatLinkEntry).
    private func routeSenkoURL(_ url: URL) -> Bool {
        let vm = vm
        return ChatLinkEntry.open(url, isCodeConversation: { await vm.isCodeConversation() }, deliver: deliverChatLink).taken
    }

    /// The app routes of a link that passed the chat's gate: this screen's, and its transcript rows'
    /// (`screenLinkRouter`).
    private func deliverChatLink(_ url: URL) -> Bool {
        ChatLinkEntry.deliver(url, shareCoordinator: shareCoordinator,
                              web: { url in withSenkoAnimation { previews.showWeb(url, recordScope: nil) } }, resource: openChatFile)
    }

    private func openChatFile(_ url: URL) {
        guard let fileURL = resolveSenkoFileURL(url: url, sessionID: vm.sessionId) else {
            // Deleted, pruned with its session, or not synced yet: say so.
            previews.missingFileName = ChatLinkRoute.missingName(url)
            return
        }
        openResolvedChatFile(url, fileURL)
    }

    /// A resolved chat file in its editor, or previewed by the link's extension.
    /// `recordScope`: a guest record opened it (its chat page shows the dropped-pages note).
    private func openResolvedChatFile(_ url: URL, _ fileURL: URL, recordScope: String? = nil) {
        if (try? ImagesStore(root: ImagesStore.applicationRoot()).projectID(for: fileURL)) != nil {
            DeepLinkCoordinator.shared.requestImageProject(fileURL, from: vm.sessionId)
            return
        }
        // A .docx straight in Documents opens in the Docs editor.
        if let document = OfficeLinks.editableDocument(fileURL) {
            DeepLinkCoordinator.shared.requestDocument(document, from: vm.sessionId)
            return
        }
        let kind = ChatFilePreview.forExtension(url.pathExtension.lowercased())
        withSenkoAnimation { previews.show(kind, fileURL, recordScope: recordScope) }
    }

    /// A senko-open marker from a shell tool (see ChatResourcesModifier).
    /// The offer carries its own origin: the terminal over this chat may have
    /// consumed the broker's value already.
    private func routeBrokerURL(_ offer: SenkoOpenURLBroker.Offer) {
        let url = offer.url
        let broker = SenkoOpenURLBroker.shared
        if SenkoOpenURLBroker.isWebScheme(url.scheme) {
            // The tool sheet or the full-screen terminal presents it instead;
            // presenting here too would fight (and dismiss) their covers.
            guard !broker.toolSheetVisible, !broker.terminalVisible else { return }
            withSenkoAnimation { previews.showWeb(url, recordScope: offer.recordScope) }
        } else if offer.isRecord {
            openRecordedChatFile(url, recordScope: offer.recordScope)
        } else {
            _ = handleSenkoURLTap(url)
        }
        broker.consume()
    }

    /// A chat file a guest record names: walked without following a link
    /// anywhere on the way; a leaf kind is previewed from a private copy, any
    /// other kind opens by its real path as a tapped link would.
    private func openRecordedChatFile(_ url: URL, recordScope: String?) {
        let session = vm.sessionId
        Task { @MainActor in
            switch await SenkoOpenRecord.prepare(url, sessionID: session) {
            case .copy(let copy):
                let kind = ChatFilePreview.forExtension(url.pathExtension.lowercased())
                withSenkoAnimation { previews.show(kind, copy) }
            case .real(let file):
                openResolvedChatFile(url, file, recordScope: recordScope)
            case .missing:
                previews.missingFileName = ChatLinkRoute.missingName(url)
            case .refused:
                previews.cannotOpenFile = true
            }
        }
    }

    /// Before a more important full-screen presentation (an incoming share, a
    /// web-app link): only one cover can be up per host.
    private func dismissAllOwnedImmersiveCovers() {
        if previews.image != nil { previews.image = nil }
        if previews.gallery != nil { previews.gallery = nil }
        if previews.video != nil { previews.video = nil }
        if previews.fullBrowser != nil { previews.fullBrowser = nil }
        if sheets.terminal { sheets.terminal = false }
        if sheets.camera { sheets.camera = false }
    }

    /// A tapped markdown image opens a gallery of every inline image in the
    /// session's replies, starting at the tapped one.
    private func handleMarkdownImageTap(_ note: Notification) {
        guard let info = note.userInfo,
              let messageId = info[MarkdownImageTapRouter.messageIdKey] as? UUID,
              let source = info[MarkdownImageTapRouter.sourceURLKey] as? String else { return }
        let references = MarkdownGalleryIndex.references(in: vm.messages)
        guard !references.isEmpty else { return }
        let start = MarkdownGalleryIndex.startIndex(references, messageId: messageId, source: source)
        let sid = vm.sessionId
        let items = references.enumerated().map { index, reference -> GalleryItem in
            // Resolved like the inline renderer does; the id carries the
            // index, the message and a content fingerprint, so duplicates stay
            // separate pages and a rewritten file gets a fresh page.
            let canonical = ImageAttachment.canonicalizeMarkdownImageSource(reference.source)
            let fingerprint = senkoMediaCacheKey(for: canonical, sessionID: sid)
            return GalleryItem(id: "\(index)|\(reference.messageId)|\(fingerprint)", title: reference.title,
                               load: { await Self.loadMarkdownImage(source: canonical, fingerprintKey: fingerprint, sessionId: sid) })
        }
        previews.gallery = GalleryPresentation(items: items, startIndex: start)
    }

    /// A gallery image (senko:// or web), downsampled, cached by fingerprint
    /// so a rewritten file is picked up.
    private static func loadMarkdownImage(source: String, fingerprintKey: String, sessionId: String?) async -> UIImage? {
        let cacheKey = "gallery:\(fingerprintKey)"
        if let cached = NativeMediaImageCache.shared.image(for: cacheKey) { return cached }
        guard let url = URL(string: source) else { return nil }
        let data: Data
        if url.scheme == "senko" {
            guard let fileURL = resolveSenkoFileURLCached(url: url, sessionID: sessionId), let bytes = try? Data(contentsOf: fileURL) else { return nil }
            data = bytes
        } else {
            // A local file passes the full chat-folder check first, off the main thread, as on the inline picture.
            let checked = await Task.detached(priority: .userInitiated) { checkedMediaLinkOffMain(url, sessionId: sessionId) }.value
            guard let checked, let (bytes, _) = try? await URLSession.shared.data(from: checked) else { return nil }
            data = bytes
        }
        let image = downsampleImageData(data, maxPixelSize: 2048)
        if let image { NativeMediaImageCache.shared.set(image, for: cacheKey) }
        return image
    }

    // MARK: Navigation bar

    private var chatToolbarKey: ChatToolbarKey {
        ChatToolbarKey(navTitle: navTitleKey,
                       canMoveDraft: hasInjectedShareContent && sendRules.hasMovableContent,
                       messagesEmpty: vm.messages.isEmpty,
                       hasSession: vm.sessionId != nil,
                       isForcePulling: isForcePulling,
                       iCloudSyncEnabled: iCloudSyncEnabled,
                       memoryEnabled: vm.memoryEnabled,
                       speakEnabled: cached.vm.speakEnabled,
                       showEnhancedCacheToggle: cached.vm.showEnhancedCacheToggle,
                       enhancedCacheEnabled: cached.vm.enhancedCacheEnabled,
                       showFastModeToggle: activeModelSupportsFastMode,
                       fastModeEnabled: codexFastModeEnabled)
    }

    private var activeModelSupportsFastMode: Bool {
        let display = SessionModelDisplay(store: configStore, draftGroupId: vm.initialGroupId)
        guard let (instance, modelId) = display.resolvedInstanceAndModel(for: vm.sessionId) else { return false }
        return FastModeEligibility.supports(providerType: instance.providerType, credentialType: instance.credentialType,
                                            customBaseURL: instance.customBaseURL, modelId: modelId)
    }

    /// Everything the title shows (see NavTitleKey).
    private var navTitleKey: NavTitleKey {
        #if DEBUG
        NavbarEvalStats.toolbarPass += 1
        #endif
        let display = SessionModelDisplay(store: configStore, draftGroupId: vm.initialGroupId)
        let title = titlePillSession?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return NavTitleKey(
            sessionTitle: (title?.isEmpty ?? true) ? nil : title,
            canEditTitle: titlePillSession != nil,
            soulName: soulName,
            spokenRepliesEnabled: voiceOutput.isEnabled,
            modelName: display.displayName(for: vm.sessionId),
            isGroupBound: display.isGroupBound(for: vm.sessionId),
            showFastBolt: codexFastModeEnabled && activeModelSupportsFastMode,
            resolvedText: display.resolvedDetail(for: vm.sessionId).map { "\($0.providerLabel) · \($0.modelName)" },
            hasBinding: vm.sessionId.flatMap { configStore.binding(for: $0) } != nil,
            hasProviders: !configStore.instances.isEmpty,
            showThinkingBadge: !vm.availableThinkingLevels.isEmpty
                && (vm.currentThinkingLevel.isEnabled || vm.currentModelSupportsReasoning),
            thinkingLevelName: vm.currentThinkingLevel.displayName,
            fallbackTrigger: vm.fallbackTrigger,
            fallbackPulse: fallbackPulseOpacity,
            titleLocked: titleIsVisuallyLocked,
            isProactive: titlePillSession?.isProactive ?? false,
            bubble: sideRail && !computerDocked
        )
    }

    private var optionsButton: some View {
        ChatOptionsButton(
            systemRail: navTitleKey.bubble,
            canMoveDraft: hasInjectedShareContent && sendRules.hasMovableContent,
            messagesEmpty: vm.messages.isEmpty,
            hasSession: vm.sessionId != nil,
            isForcePulling: isForcePulling,
            iCloudSyncEnabled: iCloudSyncEnabled,
            memoryEnabled: vm.memoryEnabled,
            speakEnabled: cached.vm.speakEnabled,
            showEnhancedCacheToggle: cached.vm.showEnhancedCacheToggle,
            enhancedCacheEnabled: cached.vm.enhancedCacheEnabled,
            showFastModeToggle: activeModelSupportsFastMode,
            fastModeEnabled: codexFastModeEnabled,
            onMoveDraft: { sheets.moveDraft = true },
            onNewChat: requestNewChatFromMenu,
            onOpenWindow: supportsMultipleWindows ? {
                openWindow(value: SenkoWindowRoute(sessionId: vm.sessionId ?? draftId ?? "__new__\(UUID().uuidString)", chatOnly: true))
            } : nil,
            onNewWindow: supportsMultipleWindows ? {
                openWindow(value: SenkoWindowRoute(sessionId: "__new__\(UUID().uuidString)", chatOnly: true))
            } : nil,
            // As /compact.
            onCompact: { vm.compactAll() },
            onClearChat: { sheets.clearChatConfirm = true },
            onForceSync: runForceSync,
            onForcePull: { sheets.forcePullConfirm = true },
            onOpenTerminal: { sheets.terminal = true },
            onOpenBrowser: { sheets.browser = true },
            onBrowseFiles: { sheets.fileBrowser = true },
            onSkills: { sheets.sessionSkills = true },
            onMCPs: { sheets.sessionMCPs = true },
            onMemories: { sheets.sessionMemory = true },
            setSpeakEnabled: { enabled in
                cached.vm.speakEnabled = enabled
                // The persisted "Read replies" preference follows.
                VoiceOutputPreferences.isEnabled = enabled
                if enabled { VoiceOutputState.shared.isMuted = false } else { cached.vm.stopSpeech() }
            },
            setEnhancedCache: { on in
                if on && !UserDefaults.standard.bool(forKey: "enhancedCacheConfirmed") {
                    sheets.enhancedCacheAlert = true
                } else {
                    cached.vm.enhancedCacheEnabled = on
                }
            },
            setFastMode: { codexFastModeEnabled = $0 },
            onTokenUsage: { sheets.tokenUsage = true },
            // The menu rows calling these exist in DEBUG only (as do the
            // symbols); Release keeps no-op closures so it links.
            onCopyRequests: {
                #if DEBUG
                let requests = LastAPIRequestBody.shared.getAll()
                UIPasteboard.general.string = requests.isEmpty
                    ? "(no requests captured)"
                    : requests.enumerated().map { $1.formatted(index: $0 + 1) }.joined(separator: "\n\n")
                #endif
            },
            onCopySessionData: {
                #if DEBUG
                copySessionDataToClipboard()
                #endif
            }
        )
    }

    /// New Chat from the menu: a running task asks first (stopping it is
    /// destructive); otherwise straight to a fresh draft.
    private func requestNewChatFromMenu() {
        if vm.isProcessing { sheets.newChatStopConfirm = true } else { windowActions?.newChat() }
    }

    /// Refreshes the title's session snapshot (off the ChatStore actor, then
    /// back on the main actor; only for the session still shown).
    private func refreshTitlePillSession() {
        guard let sid = vm.sessionId else {
            titlePillSession = nil
            return
        }
        Task {
            let session = await ChatStore.shared.getSession(sid)
            await MainActor.run {
                guard sid == vm.sessionId else { return }
                // A plain replace: animating the bar title slides the old text.
                if session?.id != titlePillSession?.id || session?.title != titlePillSession?.title
                    || session?.category != titlePillSession?.category || session?.source != titlePillSession?.source {
                    titlePillSession = session
                }
            }
        }
    }

    // MARK: iCloud

    /// Toast, then clears after 4 s.
    private func showToast(_ text: String) {
        forcePullToast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { forcePullToast = nil }
    }

    /// Marks the whole chat for upload and asks for a send soon.
    private func runForceSync() {
        guard let id = vm.sessionId, !isForcePulling else { return }
        isForcePulling = true
        // Stays until the result replaces it.
        forcePullToast = AppLocalized("Marking for upload…")
        Task {
            let marked = await ChatStore.shared.forceSyncSession(id)
            if #available(iOS 17.0, *) {
                await MainActor.run { SyncCore.shared.scheduleSend(delay: 0.5) }
            }
            await MainActor.run {
                isForcePulling = false
                showToast(AppLocalized("Marked \(marked) records for sync. iCloud is uploading now."))
            }
        }
    }

    /// Replaces the chat's local transcript with iCloud's, then reloads twice as the rows land.
    private func runForcePull() {
        guard let id = vm.sessionId, !isForcePulling else { return }
        isForcePulling = true
        forcePullToast = AppLocalized("Pulling from iCloud…")
        Task {
            let outcome = await ChatStore.shared.forcePullSession(sessionId: id)
            try? await Task.sleep(for: .milliseconds(800))
            await vm.reloadMessagesFromDB(reason: "forcePull-tick1")
            try? await Task.sleep(for: .milliseconds(1200))
            await vm.reloadMessagesFromDB(reason: "forcePull-tick2")
            await MainActor.run {
                isForcePulling = false
                switch outcome {
                case .applied(let pulled, let deleted):
                    showToast(AppLocalized("Pulled \(pulled) records · removed \(deleted) local"))
                case .cloudEmpty:
                    showToast(AppLocalized("iCloud has no records for this chat — local messages preserved"))
                case .failed(let message):
                    showToast(AppLocalized("Force Pull failed: \(message) — local messages preserved"))
                }
            }
        }
    }

    #if DEBUG
    /// The session's stored history as JSON on the pasteboard.
    private func copySessionDataToClipboard() {
        Task {
            guard let sid = vm.sessionId else {
                UIPasteboard.general.string = "(no session)"
                return
            }
            let stored = await ChatStore.shared.loadMessages(sessionId: sid)
            let entries = stored.map(Self.debugEntry)
            if let data = try? JSONSerialization.data(withJSONObject: entries, options: [.prettyPrinted, .sortedKeys]),
               let text = String(data: data, encoding: .utf8) {
                UIPasteboard.general.string = text
            }
        }
    }

    private static func debugEntry(_ message: RawMessage) -> [String: Any] {
        let parts: [[String: Any]] = message.parts.map { part in
            switch part {
            case .text(let text):
                return ["type": "text", "text": text]
            case .toolUse(let use):
                // The input JSON as an object, for readable output.
                let input = (try? JSONSerialization.jsonObject(with: Data(use.input.utf8))) ?? use.input
                return ["type": "tool_use", "id": use.toolUseId, "name": use.name, "input": input]
            case .toolResult(let result):
                return ["type": "tool_result", "tool_use_id": result.toolUseId, "output": result.output, "is_error": !result.success]
            case .mediaRef(let ref):
                return ["type": "media", "mime": ref.mimeType, "file": ref.originalFileName ?? ref.relativePath]
            }
        }
        var entry: [String: Any] = ["role": message.role.rawValue, "parts": parts,
                                    "created": ISO8601DateFormatter().string(from: message.createdAt)]
        if let usage = message.tokenUsage {
            entry["usage"] = ["input_tokens": usage.inputTokens, "output_tokens": usage.outputTokens,
                              "cache_creation_tokens": usage.cacheCreationTokens, "cache_read_tokens": usage.cacheReadTokens]
        }
        return entry
    }
    #endif
}

/// "Exit Edit Mode", shown while a past message is being edited.
// style: exception (Chat content: the composer's exit-edit pill)
private struct ComposerEditExitButton: View {
    let onExit: () -> Void

    var body: some View {
        Button(action: onExit) {
            let pill = Capsule()
            Text("Exit Edit Mode", comment: "Cancel message editing")
                .foregroundStyle(ChatColors.secondaryText)
                // style: exception (Chat content: the composer's exit-edit pill)
                .font(.system(size: 13, weight: .medium))
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(ChatColors.inputIconBg, in: pill)
                // style: exception (Chat content: the composer's exit-edit pill)
                .overlay(pill.stroke(ChatColors.inputIconBorder, lineWidth: 0.5))
        }
    }
}
