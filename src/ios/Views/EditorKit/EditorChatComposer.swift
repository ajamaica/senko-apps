import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What the panel's composer sends.
enum EditorChatSend {
    /// "About: <label>" in the user's language.
    static func aboutLine(_ label: String) -> String { String(localized: "About: \(label)") }

    /// The typed text, plus "About: <chip>" on its own paragraph when the editor shows a chip, so the saved message
    /// says what it was about (spec §4.4). Text that already ends with that exact paragraph is sent as it is. With no
    /// typed text (an attachment-only send) the message is just the line.
    static func outgoingText(_ text: String, chip: EditorPanelChip?) -> String {
        guard let chip else { return text }
        let line = aboutLine(chip.label)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return line }
        let paragraph = "\n\n" + line
        if text == line || text.hasSuffix(paragraph) { return text }
        return text + paragraph
    }

    /// A sent message put back in the composer: its trailing "About: …" paragraph (any label, in the user's
    /// language) taken off, so the next send adds the chip's line once. A message that is only that line (an
    /// attachment-only send) comes back empty.
    static func strippingAboutLine(_ text: String) -> String {
        // The localized line's text around the label, found by formatting a marker in its place.
        let marker = "\u{1F}"
        let parts = aboutLine(marker).components(separatedBy: marker)
        guard parts.count == 2 else { return text }
        let split = text.range(of: "\n\n", options: .backwards)
        let last = split.map { text[$0.upperBound...] } ?? text[...]
        guard !last.contains("\n"), last.hasPrefix(parts[0]), last.hasSuffix(parts[1]),
              last.count > parts[0].count + parts[1].count else { return text }
        return split.map { String(text[..<$0.lowerBound]) } ?? ""
    }
}

/// The Ask Senko panel's composer, built from the chat's own parts (ChatComposerParts): attachment tiles, the text
/// field (or the voice panel), then + on the leading side and mic · send on the trailing side, on the composer surface.
/// It writes the document chat VM's `inputText` and attachments, and sends, queues or stops by `ComposerSendRules` as the
/// chat does. Slash commands run through `tryExecuteInputAsSlashCommand()` before a send; the slash and mention popups
/// are not shown in the panel. The + opens the system photo library or file picker and adds through the VM's
/// attachment entry points, as the chat's attachment sheet does (no camera here).
struct EditorChatComposer: View {
    @ObservedObject var vm: AIChatViewModel
    @ObservedObject var state: EditorPanelState
    let idPrefix: String
    @Binding var focus: Bool
    /// The composer's height, whenever it changes (the transcript's bottom inset, the sheet's collapsed height).
    let onHeight: (CGFloat) -> Void

    @StateObject private var voice = VoiceInputViewModel()
    @State private var voiceActive = false
    @State private var hasSelection = false
    @State private var scrollable = false
    @State private var atScrollBottom = true
    @State private var gridHeight: CGFloat = 0
    @State private var choosingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingFiles = false

    init(vm: AIChatViewModel, state: EditorPanelState, idPrefix: String, focus: Binding<Bool>,
         onHeight: @escaping (CGFloat) -> Void) {
        self.vm = vm
        self.state = state
        self.idPrefix = idPrefix
        _focus = focus
        self.onHeight = onHeight
    }

    /// The chat's file types (its document picker's).
    static let fileTypes: [UTType] = [.image, .pdf, .plainText, .json, .sourceCode, .presentation, .spreadsheet, .data]

    private func id(_ part: EditorChatPanelID) -> String { part.id(idPrefix) }

    private var rules: ComposerSendRules {
        ComposerSendRules(text: vm.inputText, isReady: vm.isReady, isProcessing: vm.isProcessing,
                          hasLoadingAttachments: vm.hasLoadingAttachments, attachments: vm.attachments)
    }

    private var inputText: Binding<String> {
        Binding(get: { vm.inputText }, set: { vm.inputText = $0 })
    }

    var body: some View {
        ChatComposerBox(attachments: attachmentStrip, field: field, leading: leading, trailing: trailing)
            .modifier(ComposerSurface())
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { onHeight(proxy.size.height) }
                    .onChange(of: proxy.size.height) { _, height in onHeight(height) }
            })
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(id(.composer))
            .photosPicker(isPresented: $choosingPhotos, selection: $photos, maxSelectionCount: 50,
                          matching: .any(of: [.images, .videos]))
            .onChange(of: photos) { _, items in
                guard !items.isEmpty else { return }
                vm.addPickedMedia(items)
                photos = []
            }
            .fileImporter(isPresented: $choosingFiles, allowedContentTypes: Self.fileTypes,
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { for url in urls { vm.addFileAttachment(from: url) } }
            }
            .onDisappear { if voiceActive { voice.reset(clearTranscript: false) } }
            // A send near the context limit parks the message and asks, as in the chat.
            .modifier(ChatContextPromptAlert(vm: vm))
    }

    // MARK: Parts

    private var attachmentStrip: AnyView? {
        guard !vm.attachments.isEmpty || vm.loadingVideoCount > 0 else { return nil }
        return AnyView(ComposerAttachmentStrip(
            attachments: vm.attachments, loadingVideoCount: vm.loadingVideoCount, gridHeight: $gridHeight,
            onRemove: { vm.removeAttachment($0) },
            onMove: { from, to in withSenkoAnimation(.standard) { vm.moveAttachment(fromID: from, toID: to) } }
        ))
    }

    private var field: AnyView {
        if voiceActive {
            return AnyView(
                InlineVoiceInputView(viewModel: voice, inputText: inputText,
                                     onPasteImage: { vm.addImageAttachment($0) },
                                     onPasteFile: { vm.addFileAttachment(from: $0) })
                    .padding(.horizontal, 12)
            )
        }
        let topPadding = ChatLayoutRules.fieldTopPadding(hasAttachments: !vm.attachments.isEmpty, loadingVideos: vm.loadingVideoCount)
        return AnyView(
            PastableTextView(
                text: inputText,
                isFocused: $focus,
                hasSelection: $hasSelection,
                isScrollable: $scrollable,
                isAtScrollBottom: $atScrollBottom,
                placeholder: AppLocalized("Ask Senko…"),
                onPasteImage: { vm.addImageAttachment($0) },
                onPasteFile: { vm.addFileAttachment(from: $0) },
                onReturnKey: returnKey,
                accessibilityIdentifier: id(.field),
                accessibilityLabel: AppLocalized("Message")
            )
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, topPadding)
            .padding(.bottom, 10)
        )
    }

    private var leading: AnyView {
        AnyView(HStack(spacing: ComposerMetrics.rowSpacing) {
            Menu {
                Button { choosingPhotos = true } label: { Label("Photos & videos", systemImage: "photo.on.rectangle") }
                Button { choosingFiles = true } label: { Label("Choose file", systemImage: "doc") }
            } label: {
                ComposerCircleButton.circle(systemImage: "plus")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add attachment"))
            .accessibilityIdentifier(id(.attach))
            if vm.editingMessageIndex != nil {
                // Editing a sent message: leave it (the chat's "Exit Edit Mode", as an icon circle with that label).
                ComposerCircleButton(systemImage: "xmark", label: Text("Exit Edit Mode", comment: "Cancel message editing"),
                                     id: id(.editExit)) { vm.cancelEdit() }
            }
        })
    }

    private var trailing: AnyView {
        let state = rules.buttonState
        let enqueues = state == .enqueue
        return AnyView(HStack(spacing: ComposerMetrics.rowSpacing) {
            ComposerMicButton(isVoiceActive: voiceActive, inputFocused: $focus, id: id(.mic), onTap: micTapped)
            ComposerSendButton(state: state, sendID: id(.send), stopID: id(.stop),
                               onSend: { if enqueues { enqueue() } else { send() } },
                               onStop: { vm.cancel() })
        })
    }

    // MARK: Actions

    private func returnKey() {
        switch ComposerReturnAction.resolve(rules) {
        case .enqueue: enqueue()
        case .send: send()
        case .nothing: break
        }
    }

    private func micTapped() {
        if voiceActive {
            // Back to text, keeping the transcript (the field mirrors it).
            voice.reset(clearTranscript: false)
            withSenkoAnimation(.standard) { voiceActive = false }
        } else {
            focus = false
            vm.voiceUsedInComposition = true
            withSenkoAnimation(.standard) { voiceActive = true }
        }
    }

    /// The typed text with the chip's "About:" line, for the VM to send or queue; restored when the VM didn't take it
    /// (a refused send leaves the composer as the user left it).
    private func withChipLine(_ act: () -> Void) {
        let typed = vm.inputText
        let outgoing = EditorChatSend.outgoingText(typed, chip: state.chip)
        vm.inputText = outgoing
        act()
        if vm.inputText == outgoing { vm.inputText = typed }
    }

    private func send() {
        // A slash command runs instead of being sent.
        if vm.tryExecuteInputAsSlashCommand() { return }
        vm.forceScrollToBottom.send()
        // send() consumes inputText; the voice transcript is cleared only after.
        withChipLine { vm.send(byPerson: true) }
        if voiceActive { voice.clearAndRearm() }
    }

    private func enqueue() {
        vm.forceScrollToBottom.send()
        withChipLine { vm.enqueuePrompt(byPerson: true) }
        if voiceActive { voice.clearAndRearm() }
    }
}
