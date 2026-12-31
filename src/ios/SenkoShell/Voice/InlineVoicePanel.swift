import SwiftUI
import UIKit

/// The composer's voice panel: capture button, status or waveform, transcript band and error line.
/// The view model belongs to the host and outlives this view, which the chat rebuilds per draft or session.
struct InlineVoiceInputView: View {
    @ObservedObject private var viewModel: VoiceInputViewModel
    @Binding private var inputText: String
    private let onPasteImage: ((UIImage) -> Void)?
    private let onPasteFile: ((URL) -> Void)?
    private let conversationContext: (() -> ConversationContext)?
    private let assistantBusy: Bool
    private let assistantError: String?
    private let browserOpen: () -> Bool
    private let onConversationSend: ((String) -> Bool)?

    @StateObject private var conversation: VoiceConversation
    @StateObject private var corrector = VoiceTranscriptCorrector()
    @ObservedObject private var output = VoiceOutputState.shared
    @ObservedObject private var player = VoiceOutputPlayer.shared
    @ObservedObject private var voiceMode = VoiceModePreference.shared
    @ObservedObject private var selection = VoiceSelectionStore.shared
    @AppStorage("voice.conversational") private var conversationSetting = true
    @Environment(\.scenePhase) private var scenePhase

    @State private var panelId = UUID()
    @State private var showingSettings = false
    @State private var bandContentHeight: CGFloat = 0
    @State private var editorHeldFocus = false
    /// Weak: a strong window in view state can keep a closed iPad scene alive.
    @State private var windowBox = VoiceWindowBox()
    @FocusState private var editorFocused: Bool
    @ScaledMetric(relativeTo: .body) private var bandMinimum: CGFloat = 28
    @ScaledMetric(relativeTo: .body) private var bandMaximum: CGFloat = 110
    @ScaledMetric(relativeTo: .body) private var captureMetric: CGFloat = 48
    @ScaledMetric(relativeTo: .body) private var iconMetric: CGFloat = 18

    init(viewModel: VoiceInputViewModel, inputText: Binding<String>, onPasteImage: ((UIImage) -> Void)? = nil,
         onPasteFile: ((URL) -> Void)? = nil, conversationContext: (() -> ConversationContext)? = nil,
         assistantBusy: Bool = false, assistantError: String? = nil, browserOpen: @escaping () -> Bool = { false },
         onConversationSend: ((String) -> Bool)? = nil) {
        self.viewModel = viewModel
        _inputText = inputText
        self.onPasteImage = onPasteImage
        self.onPasteFile = onPasteFile
        self.conversationContext = conversationContext
        self.assistantBusy = assistantBusy
        self.assistantError = assistantError
        self.browserOpen = browserOpen
        self.onConversationSend = onConversationSend
        _conversation = StateObject(wrappedValue: VoiceConversation(input: viewModel))
    }

    private var isRecording: Bool { viewModel.state == .recording }
    private var hasTranscript: Bool { !viewModel.transcript.isEmpty }
    /// Grows with Dynamic Type, capped so the status keeps the row's width at the largest sizes.
    private var captureSize: CGFloat { min(captureMetric, 64) }
    private var visibleText: String { VoiceStatusText.visibleTranscript(viewModel.transcript, caption: viewModel.liveTranscript) }

    private var context: VoiceConversation.Context {
        VoiceConversation.Context(
            assistantBusy: assistantBusy, assistantError: assistantError, sceneActive: scenePhase == .active,
            browserOpen: browserOpen(), inputIsEmpty: inputText.isEmpty,
            outputIdle: !output.isReadingAloud && !player.isPlaying && !player.isSynthesizing,
            conversationSetting: conversationSetting, hostCanSend: onConversationSend != nil)
    }

    var body: some View {
        panel
            .background { VoiceWindowReader(box: windowBox) }
            .modifier(lifecycle)
            .sheet(isPresented: $showingSettings, onDismiss: { viewModel.refreshInputProvider() }) {
                VoiceSettingsSheet(viewModel: viewModel, corrector: corrector, showsConversation: onConversationSend != nil,
                                   onCorrect: correctTranscript)
            }
    }

    private var lifecycle: VoicePanelLifecycle {
        VoicePanelLifecycle(
            viewModel: viewModel, context: context, conversation: conversation, inputText: inputText,
            enteredFromText: voiceMode.enteredFromText, inputOverride: selection.inputEntryId,
            onAppear: panelAppeared, onDisappear: panelDisappeared,
            onContext: { conversation.update($0) },
            onInputText: { text in
                if viewModel.transcript != text { viewModel.setTranscript(text) }
            },
            onTranscript: { text in
                if inputText != text { inputText = text }
            },
            onUtterance: {
                conversation.utteranceFinished(setInput: { inputText = $0 }, send: onConversationSend)
            },
            onVoiceEntry: { conversation.consumeVoiceEntry(.shared) },
            onEditing: editingChanged,
            onDebugTap: debugTap)
    }

    private var panel: some View {
        VStack(spacing: 8) {
            controlRow
            if viewModel.isEditingTranscript || !visibleText.isEmpty { transcriptBand }
            if let line = errorLine { errorRow(line) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background { pasteArea }
        .accessibilityElement(children: .contain)
    }

    // MARK: Controls

    private var controlRow: some View {
        HStack(spacing: 4) {
            captureButton
            Group {
                if isRecording {
                    AudioWaveformView(levels: viewModel.waveformLevels)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Listening")
                } else {
                    Text(statusLabel)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 32)
            if hasTranscript { editButton }
            settingsButton
        }
    }

    private var captureButton: some View {
        Button(action: conversation.captureButtonTapped) {
            Image(systemName: conversation.isRunning || isRecording ? "pause.fill" : "mic.fill")
                // style: exception (Chat content: the composer's mic, sized with the composer's capture button)
                .font(.system(size: captureSize * 20 / 48, weight: .medium))
                .foregroundStyle(SenkoColor.surface)
                .frame(width: captureSize, height: captureSize)
                .background(SenkoColor.ember, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.permissionDenied)
        .opacity(viewModel.permissionDenied ? 0.4 : 1)
        .accessibilityLabel(captureLabel)
        .accessibilityIdentifier("chat.voice.capture")
    }

    private var captureLabel: LocalizedStringKey {
        if !conversation.isConversational, isRecording { return "Finish dictation" }
        return conversation.isRunning || isRecording ? "Pause conversation" : "Start dictation"
    }

    private var editButton: some View {
        Button {
            if viewModel.isEditingTranscript {
                viewModel.endEditing(resume: false)
            } else {
                conversation.beginEditing()
            }
        } label: {
            panelIcon(viewModel.isEditingTranscript ? "checkmark" : "pencil")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(viewModel.isEditingTranscript ? "Done editing" : "Edit text")
    }

    private var settingsButton: some View {
        Button {
            conversation.holdForSettings()
            showingSettings = true
        } label: {
            panelIcon("gearshape")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Voice settings")
    }

    private func panelIcon(_ systemImage: String) -> some View {
        Image(systemName: systemImage)
            // style: exception (Chat content: the composer panel's edit and settings glyphs, which grow with the composer's text)
            .font(.system(size: min(iconMetric, 24)))
            .foregroundStyle(SenkoColor.ink)
            .frame(width: 44, height: 48)
            .contentShape(Rectangle())
    }

    private var statusLabel: String {
        VoiceStatusText.label(VoiceStatusText.Input(
            waitingForReply: conversation.isWaitingForReply, replyPaused: output.speechPaused,
            synthesizing: player.isSynthesizing, speaking: output.isReadingAloud || player.isPlaying,
            permissionDenied: viewModel.permissionDenied, startError: viewModel.startError,
            interrupted: viewModel.startErrorIsInterruption, editing: viewModel.isEditingTranscript,
            transcribing: viewModel.isTranscribing || viewModel.afterTranscription != nil,
            state: viewModel.state, hasTranscript: hasTranscript))
    }

    // MARK: Transcript band

    private var bandHeight: CGFloat { min(bandMaximum, max(bandMinimum, bandContentHeight)) }

    @ViewBuilder private var transcriptBand: some View {
        if viewModel.isEditingTranscript {
            TextField("", text: $viewModel.transcript, axis: .vertical)
                // style: exception (Chat content: the composer's voice transcript, edited in the composer's type)
                .font(.body)
                .foregroundStyle(SenkoColor.ink)
                .multilineTextAlignment(.center)
                .lineLimit(1 ... 5)
                .focused($editorFocused)
                .frame(minHeight: bandHeight)
                .padding(.horizontal, 8)
                .accessibilityLabel("Edit text")
                .onAppear { editorFocused = true }
                .onChange(of: editorFocused) { _, focused in if focused { editorHeldFocus = true } }
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button { viewModel.endEditing(resume: false) } label: { VoiceDoneLabel() }
                    }
                }
        } else {
            ScrollView {
                Text(verbatim: visibleText)
                    // style: exception (Chat content: the composer's voice transcript, in the composer's type)
                    .font(.body)
                    .foregroundStyle(SenkoColor.ink)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bandContentHeight = $0 }
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .frame(height: bandHeight)
            .onTapGesture(count: 2) { conversation.beginEditing() }
            .contextMenu {
                if hasTranscript {
                    Button(role: .destructive) { viewModel.clearTranscript() } label: { Label("Clear", systemImage: "trash") }
                }
            }
            .accessibilityAction(named: "Edit text") { conversation.beginEditing() }
            .accessibilityAction(named: "Clear") { viewModel.clearTranscript() }
        }
    }

    // MARK: Error line

    private var errorLine: String? {
        VoiceStatusText.errorLine(error: viewModel.transcribeError, retryCountdown: viewModel.retryCountdown,
                                  canRetry: viewModel.canManualRetry)
    }

    private func errorRow(_ line: String) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: line)
                .senkoType(.footnote)
                .foregroundStyle(SenkoColor.error)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("chat.voice.error")
            if viewModel.canManualRetry, !viewModel.isEditingTranscript {
                Button(action: viewModel.manualRetry) {
                    Label("Retry", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon)
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            }
        }
    }

    // MARK: Paste

    /// Sits behind the controls, so a long press only reaches it on the panel's blank space.
    private var pasteArea: some View {
        Color.clear
            .contentShape(Rectangle())
            .contextMenu {
                if onPasteImage != nil, UIPasteboard.general.hasImages {
                    Button(action: pasteImages) { Label("Paste Image", systemImage: "photo") }
                }
                if UIPasteboard.general.hasStrings {
                    Button(action: pasteText) { Label("Paste", systemImage: "doc.on.clipboard") }
                }
            }
    }

    private func pasteImages() {
        UIPasteboard.general.images?.forEach { onPasteImage?($0) }
    }

    private func pasteText() {
        guard let text = UIPasteboard.general.strings?.joined(separator: "\n"), !text.isEmpty else { return }
        switch VoiceTextPaste.destination(for: text, hasFileHandler: onPasteFile != nil) {
        case .file(let url): onPasteFile?(url)
        case .append: viewModel.setTranscript(viewModel.transcript + text)
        }
    }

    // MARK: Lifecycle

    private func panelAppeared() {
        viewModel.panelAppeared(panelId)
        conversation.browserCovers = browserOpen
        viewModel.accumulate = true
        VoiceCorrectionEngine.warmUp()
        viewModel.setTranscript(inputText)
        viewModel.prepare()
        conversation.update(context)
        conversation.consumeVoiceEntry(.shared)
    }

    private func panelDisappeared() {
        corrector.cancel()
        releaseKeyboard()
        if viewModel.panelDisappeared(panelId) {
            conversation.pause()
            viewModel.reset(clearTranscript: false)
        } else {
            conversation.detach()
        }
    }

    private func editingChanged(_ editing: Bool) {
        if !editing {
            editorFocused = false
            releaseKeyboard()
        }
    }

    /// Clearing focus can strand the keyboard's inset. Resign in this panel's window: in iPad multi-window another
    /// window may be key, and its text field isn't ours to take focus from.
    private func releaseKeyboard() {
        guard editorHeldFocus else { return }
        editorHeldFocus = false
        let box = windowBox
        Task { @MainActor in VoiceKeyboardRelease.perform(on: box.window) }
    }

    private func correctTranscript() {
        corrector.run(on: viewModel, context: conversationContext?() ?? ConversationContext()) { text in
            withSenkoAnimation(.standard) {
                viewModel.setTranscript(text)
                inputText = text
            }
        }
    }

    private func debugTap() {
        if viewModel.isTranscribing, conversation.isConversational { conversation.pause() } else { conversation.voiceTap() }
    }
}

/// Every observation of the panel, away from `body` to keep its type small.
private struct VoicePanelLifecycle: ViewModifier {
    @ObservedObject var viewModel: VoiceInputViewModel
    let context: VoiceConversation.Context
    let conversation: VoiceConversation
    let inputText: String
    let enteredFromText: Bool
    let inputOverride: String?
    let onAppear: () -> Void
    let onDisappear: () -> Void
    let onContext: (VoiceConversation.Context) -> Void
    let onInputText: (String) -> Void
    let onTranscript: (String) -> Void
    let onUtterance: () -> Void
    let onVoiceEntry: () -> Void
    let onEditing: (Bool) -> Void
    let onDebugTap: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: onAppear)
            .onDisappear(perform: onDisappear)
            .onChange(of: context) { _, new in
                onContext(new)
                if new.sceneActive { onVoiceEntry() }
            }
            .onChange(of: enteredFromText) { _, entered in if entered { onVoiceEntry() } }
            .onChange(of: inputOverride) { _, _ in viewModel.refreshInputProvider() }
            .onChange(of: inputText) { _, text in onInputText(text) }
            .onChange(of: viewModel.transcript) { _, text in onTranscript(text) }
            .onChange(of: viewModel.finalUtteranceToken) { _, _ in onUtterance() }
            .onChange(of: viewModel.state) { _, state in conversation.stateChanged(state) }
            .onChange(of: viewModel.isEditingTranscript) { _, editing in onEditing(editing) }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SenkoDebugVoiceMicTap"))) { _ in onDebugTap() }
            #endif
    }
}

/// A system toolbar shows a `Label` as its icon alone; this keeps both, as every Senko button has.
struct VoiceDoneLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").accessibilityHidden(true)
            Text("Done")
        }
        .fixedSize()
    }
}

/// The window the panel is in, held weakly. Not observable: nothing redraws when it changes.
@MainActor
final class VoiceWindowBox {
    weak var window: UIWindow?
}

/// Reports the UIKit window the panel is in.
struct VoiceWindowReader: UIViewRepresentable {
    let box: VoiceWindowBox

    func makeUIView(context: Context) -> ReaderView { ReaderView(box: box) }

    func updateUIView(_ view: ReaderView, context: Context) {}

    final class ReaderView: UIView {
        private let box: VoiceWindowBox

        init(box: VoiceWindowBox) {
            self.box = box
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            box.window = window
        }
    }
}

enum VoiceKeyboardRelease {
    @MainActor
    static func perform(on window: UIWindow?) {
        window?.endEditing(true)
    }
}
