import Combine
import UIKit

/// The Ask Senko panel's hold on a document's chat. `open()` finds the document's one chat view model
/// (`ViewModelCache.vm(for:)`) and attaches the editor to it; `close()` detaches it, which stops a running turn (the
/// editor's message ends `.stopped`) and releases a draft nobody sent from, so opening and closing leaves no session.
/// The app going to the background closes it too (spec §4.2: stop). The editor owns the session; the panel shows it.
/// In `.toolsOnly` mode (a chat-opened browser) the chat stays a normal chat: `close()` detaches without stopping its
/// run.
@MainActor
final class EditorChatSession: ObservableObject {
    let ref: DocumentRef
    /// How `open()` attaches the editor.
    let mode: EditorAttachMode
    /// Weak: the editor is usually the host and owns this session.
    private weak var host: ChatEditorHost?
    /// The chat after the first `open()`. It stays after `close()` (detached) so the panel can finish disappearing.
    @Published private(set) var vm: AIChatViewModel?
    /// Between `open()` and `close()`.
    @Published private(set) var isOpen = false
    /// Fires once per close of an open session, or of an `open()` still loading: the panel calls its `onClose` so the
    /// editor takes it away, even when the close came before the chat was attached.
    let closed = PassthroughSubject<Void, Never>()

    /// Where the view model comes from: the cache, or a scripted one in tests.
    private let loadVM: (DocumentRef) async -> AIChatViewModel
    /// Bumped by every `open()` that starts loading and by every `close()`: the latest call wins, so a load attaches
    /// only if nothing was called since it began.
    private var generation = 0
    /// The generation of the `open()` still loading, if any.
    private var pendingOpen: Int?
    private var background: AnyCancellable?

    /// `loadVM` is for tests (a scripted view model); the app leaves it to the cache.
    init(ref: DocumentRef, host: ChatEditorHost, mode: EditorAttachMode = .embedded,
         loadVM: @escaping (DocumentRef) async -> AIChatViewModel = { await ViewModelCache.shared.vm(for: $0) }) {
        self.ref = ref
        self.host = host
        self.mode = mode
        self.loadVM = loadVM
        background = NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
    }

    /// Attaches the editor to the document's chat. Does nothing while open. A later `open()` or `close()` during the
    /// load supersedes this one (latest call wins).
    func open() async {
        guard !isOpen, let host else { return }
        generation += 1
        let mine = generation
        pendingOpen = mine
        let vm = await loadVM(ref)
        guard mine == generation else { return }
        pendingOpen = nil
        // The editor may have gone while the cache looked.
        guard let current = self.host, current === host else { return }
        vm.attach(host, mode: mode)
        self.vm = vm
        isOpen = true
    }

    /// Detaches the editor from the chat (stopping its run only when embedded), or cancels an `open()` still loading.
    /// Idempotent.
    func close() {
        let cancelsLoad = pendingOpen != nil
        pendingOpen = nil
        generation += 1
        if isOpen {
            isOpen = false
            // Only our own attachment: another editor may hold this chat since.
            if let vm, vm.editorHost == nil || vm.editorHost === host { vm.detach() }
        } else if !cancelsLoad {
            return
        }
        closed.send()
    }
}

/// An editor's watch on its Ask session for the minimized panel (Docs, Sheets, Slides, Photos, Videos): `working`
/// follows the attached chat's turn (false with no chat yet), and `closed` fires on every close of the session (✕, Stop,
/// Done, the app going to the background), so a minimized panel whose chat let go stops being minimized. The editor
/// keeps it as long as the session.
@MainActor
final class EditorAskWatch {
    private var chat: AnyCancellable?
    private var turn: AnyCancellable?
    private var closing: AnyCancellable?
    private let working: @MainActor (Bool) -> Void

    init(session: EditorChatSession, working: @escaping @MainActor (Bool) -> Void,
         closed: @escaping @MainActor () -> Void) {
        self.working = working
        chat = session.$vm.sink { [weak self] vm in MainActor.assumeIsolated { self?.follow(vm) } }
        closing = session.closed.sink { _ in MainActor.assumeIsolated { closed() } }
    }

    private func follow(_ vm: AIChatViewModel?) {
        guard let vm else {
            turn = nil
            working(false)
            return
        }
        turn = vm.$isProcessing.removeDuplicates()
            .sink { [weak self] busy in MainActor.assumeIsolated { self?.working(busy) } }
    }
}
