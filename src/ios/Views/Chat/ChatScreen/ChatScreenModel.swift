import Combine
import SwiftUI

private let cacheLogger = AppLogger(category: "SenkoURL")

/// The chat's view model, taken from `ViewModelCache` once per AIChatView
/// identity (a @StateObject), so a still-running cached VM is picked up
/// again. It forwards the VM's changes so SwiftUI sees them through this
/// object.
@MainActor
final class CachedViewModel: ObservableObject {
    let vm: AIChatViewModel
    /// The VM was created now (not found in the cache).
    let isNew: Bool
    private var forwarding: AnyCancellable?

    init(sessionId: String?, draftId: String? = nil) {
        guard let sessionId else {
            // The draft's first send already stored its chat and this view
            // was rebuilt mid-turn: show the chat that is running, not a
            // second, empty draft beside it. [T-ios-draft-rebuild]
            if let draftId, let running = ViewModelCache.shared.get(forDraft: draftId) {
                vm = running
                isNew = false
                cacheLogger.info("🔑DRAFT CachedViewModel.init DRAFT \(draftId) — reusing vm=\(running.vmInstanceId) sessionId=\(running.sessionId ?? "nil") isProcessing=\(running.isProcessing)")
                forwarding = running.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
                DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
                return
            }
            let draft = draftId.map(ViewModelCache.shared.createDraft(id:)) ?? ViewModelCache.shared.createDraft()
            vm = draft
            isNew = true
            cacheLogger.info("🔑DRAFT CachedViewModel.init DRAFT vm=\(draft.vmInstanceId)")
            forwarding = draft.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
            return
        }
        let (found, created) = ViewModelCache.shared.getOrCreate(for: sessionId)
        vm = found
        isNew = created
        // A cache hit whose rows an iCloud merge changed while another
        // session was showing reloads; a new VM loads from scratch anyway.
        if !created, ViewModelCache.shared.consumeStaleFlag(sessionId: sessionId) {
            cacheLogger.info("🔑DRAFT CachedViewModel.init sessionId=\(sessionId) — STALE flag consumed, scheduling reload")
            Task { @MainActor [weak vm = found] in await vm?.loadSession() }
        }
        cacheLogger.info("🔑DRAFT CachedViewModel.init sessionId=\(sessionId) vm=\(found.vmInstanceId) isNew=\(created)")
        forwarding = found.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // A recreated wrapper around an already-loaded VM may have missed
        // changes between the two subscriptions: render once more.
        if !created {
            DispatchQueue.main.async { [weak self] in self?.objectWillChange.send() }
        }
    }
}

/// "Show in Files" from the downloads panel: the file browser, at the
/// session workspace, highlighting this file.
struct DownloadLocateTarget: Identifiable {
    let filename: String
    var id: String { filename }
}

/// The chat's own sheets, covers and alerts. One value, so the transitions
/// between them (the attachment source sheet handing over to a picker, say)
/// are plain functions.
struct ChatPresentation {
    var subscriptionPlans = false
    var titleEditSession: ChatSession?
    var forcePullConfirm = false
    var providerImport: ProviderImportCandidate?
    var providerImportResult: String?
    var downloadsPanel = false
    var locateDownload: DownloadLocateTarget?
    var enhancedCacheAlert = false
    var newChatStopConfirm = false
    var clearChatConfirm = false
    var compactAboveMessage: UUID?
    var screenshot: ChatScreenshotPreview?

    var fileBrowser = false
    var browser = false
    var terminal = false
    var terminalCommand: String?
    var attachmentMenu = false
    /// The source chosen in the attachment sheet, opened once it is gone.
    var pendingSource: SenkoAttachmentSource?
    var camera = false
    var photoPicker = false
    var documentPicker = false
    var moveDraft = false
    var modelPicker = false
    var sessionSkills = false
    var sessionMCPs = false
    var sessionMemory = false
    var tokenUsage = false

    /// While any of these is up the composer must not take focus (the
    /// keyboard would come up behind it).
    var blocksComposerFocus: Bool {
        attachmentMenu || fileBrowser || browser || terminal || camera || photoPicker || documentPicker || modelPicker
    }

    /// The attachment sheet closed: open the chosen source's picker.
    mutating func openPendingSource() {
        let source = pendingSource
        pendingSource = nil
        switch source {
        case .camera: camera = true
        case .photos: photoPicker = true
        case .files: documentPicker = true
        case nil: break
        }
    }

    mutating func choose(_ source: SenkoAttachmentSource) {
        pendingSource = source
        attachmentMenu = false
    }
}

/// File previews and web pages opened from the transcript.
struct ChatPreviews {
    var image: URL?
    var gallery: GalleryPresentation?
    var video: URL?
    var audio: URL?
    var text: URL?
    var markdown: URL?
    var html: URL?
    var document: URL?
    var share: URL?
    var web: URL?
    /// The web page was opened by a guest record, not by the user's tap.
    var webFromRecord = false
    /// The chat or terminal whose record opened it.
    var webRecordScope: String?
    var fullBrowser: URL?
    /// The full browser shows a local HTML file (collapsing returns to its
    /// preview) rather than a web page.
    var fullBrowserIsLocal = false
    /// A tapped chat file that isn't there (deleted, pruned, not synced yet).
    var missingFileName: String?
    /// A file a guest record names that is there but is not opened (a link on
    /// the way, not a regular file).
    var cannotOpenFile = false

    /// The files the previews show, to delete a record's private copy once
    /// its preview closes.
    var shownFiles: [URL] { [image, video, audio, markdown, text, html, document, share].compactMap { $0 } }

    /// A web page in the preview; one a guest record opened loads apart from
    /// the browser's data (`SenkoLinkPreviewView`'s `privateData`).
    mutating func showWeb(_ url: URL, recordScope: String?) {
        webFromRecord = recordScope != nil
        webRecordScope = recordScope
        web = url
    }

    /// The preview `web` is shown in: the record's origin goes with it.
    @MainActor func webPreview(_ url: URL, browserPool: BrowserTabPool?, onExpand: ((WebViewHolder) -> Void)?) -> SenkoLinkPreviewView {
        SenkoLinkPreviewView(url: url, browserPool: browserPool, onExpand: onExpand, allowsOtherApps: !webFromRecord,
                             privateData: webFromRecord, recordScope: webRecordScope)
    }

    /// The chat or terminal whose record opened the chat page in `html`.
    var htmlRecordScope: String?

    /// The chat page preview `html` is shown in: a record's scope goes with it.
    @MainActor func htmlPreview(_ url: URL, onExpand: ((WebViewHolder) -> Void)?) -> SenkoHTMLPreviewView {
        SenkoHTMLPreviewView(fileURL: url, onExpand: onExpand, recordScope: htmlRecordScope)
    }

    mutating func show(_ kind: ChatFilePreview, _ url: URL, recordScope: String? = nil) {
        if kind == .html { htmlRecordScope = recordScope }
        switch kind {
        case .image: image = url
        case .video: video = url
        case .audio: audio = url
        case .markdown: markdown = url
        case .text: text = url
        case .html: html = url
        case .document: document = url
        case .share: share = url
        }
    }
}

/// [voice-correction §6] Context for a voice correction: recent turns from
/// the messages already on screen (never a database read on this path),
/// budgeted by `CorrectionContextBuilder`. Only real turns count — compact
/// dividers and info rows would leak UI copy into the vocabulary. An
/// assistant turn's prose lives in its text blocks; `content` is a fallback
/// (it can hold a stale fragment), and tool / thinking blocks stay out.
func voiceCorrectionContext(from messages: [ChatMessage]) -> ConversationContext {
    let turns = messages.compactMap { message -> CorrectionSourceMessage? in
        switch message.role {
        case .user:
            return CorrectionSourceMessage(role: .user, text: TypedVocabularyBuilder.stripAttachmentMarkup(message.content))
        case .assistant:
            var text = message.content
            if !message.blocks.isEmpty {
                let prose = message.blocks.filter { $0.kind == .text }.map(\.content).joined(separator: "\n")
                if !prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = prose }
            }
            return CorrectionSourceMessage(role: .assistant, text: TypedVocabularyBuilder.stripAttachmentMarkup(text))
        default:
            return nil
        }
    }
    return CorrectionContextBuilder.build(messages: turns)
}
