import Foundation
import UIKit

/// What the terminal screen needs from the runtime. `live` is the app's
/// `SandboxKernel`; tests substitute their own.
struct TerminalRuntime: Sendable {
    /// Reserves a terminal request; a newer one cancels an older shell and silences it.
    var prepare: @Sendable () -> UInt64
    var isActive: @Sendable (UInt64) -> Bool
    var setOutput: @Sendable (_ output: (@Sendable (Data) -> Void)?, _ request: UInt64) -> Void
    /// Copies the user's custom environment variables into the next shell.
    var snapshotEnvironment: @Sendable () -> Void
    /// Boots the runtime if needed; returns a failure reason, or nil when booted.
    var ensureBooted: @MainActor @Sendable () async -> String?
    /// Starts the login shell for a session (blocking; called off the main thread).
    var start: @Sendable (_ sessionID: String?, _ request: UInt64) throws -> Void
    var stop: @Sendable (_ request: UInt64) -> Void
    var send: @Sendable (Data) -> Void
    var setSize: @Sendable (_ columns: Int32, _ rows: Int32) -> Void
    /// Runs once the shell is up (mirror auto-detection after a fresh install).
    var didStart: @MainActor @Sendable () -> Void

    static let live = TerminalRuntime(
        prepare: { SandboxKernel.shared.prepareTerminal() },
        isActive: { SandboxKernel.shared.isTerminalRequestActive($0) },
        setOutput: { output, request in SandboxKernel.shared.setTerminalOutput(output, request: request) },
        snapshotEnvironment: { SandboxKernel.shared.customEnvironment = EnvVarStore.shared.allAsDict() },
        ensureBooted: {
            await RuntimeBoot.ensureBooted() ? nil : (RuntimeBoot.lastFailure ?? AppLocalized("The device environment did not start."))
        },
        start: { sessionID, request in try SandboxKernel.shared.startTerminal(sessionID: sessionID, request: request) },
        stop: { SandboxKernel.shared.stopTerminal(request: $0) },
        send: { SandboxKernel.shared.sendInput($0) },
        setSize: { SandboxKernel.shared.setTerminalSize($0, rows: $1) },
        didStart: { MirrorSpeedTestViewModel.shared.autoDetectOnceIfNeeded() })
}

/// State and runtime wiring for one terminal screen.
@MainActor
final class LinuxTerminalViewModel: ObservableObject {
    enum Sheet: Identifiable, Equatable {
        case files
        case environment
        /// `recordScope`: a guest record offered it (from that chat or terminal), so it loads apart from the browser's data.
        case link(URL, recordScope: String? = nil)

        var id: String {
            switch self {
            case .files: "files"
            case .environment: "environment"
            case .link(let url, let scope): (scope != nil ? "record:" : "link:") + url.absoluteString
            }
        }

        /// The preview a link sheet shows: the record's origin goes with it.
        @MainActor func previewView() -> SenkoLinkPreviewView? {
            guard case .link(let url, let scope) = self else { return nil }
            return SenkoLinkPreviewView(url: url, browserPool: nil, privateData: scope != nil, recordScope: scope)
        }
    }

    static let sessionDirectoryCommand = "cd /var/senko && clear\n"

    let emulator: TerminalEmulator
    let sessionId: String?
    let initCommand: String?

    @Published var ctrlActive = false
    /// The capture view should hold keyboard focus (starts on).
    @Published var keyboardActive = true
    @Published private(set) var softwareKeyboardVisible = false
    @Published var activeSheet: Sheet?
    /// Bumped to take focus again without a change of `keyboardActive`.
    @Published private(set) var focusRequest = 0

    private let runtime: TerminalRuntime
    private nonisolated let ownership: RequestOwnership
    private(set) var hasStarted = false

    /// The request this screen owns and the start-up working for it. Read
    /// from `deinit`, hence the lock.
    final class RequestOwnership: @unchecked Sendable {
        private let lock = NSLock()
        private var value: UInt64?
        private var task: Task<Void, Never>?
        var request: UInt64? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
        var startTask: Task<Void, Never>? {
            get { lock.withLock { task } }
            set { lock.withLock { task = newValue } }
        }
    }

    /// `answersEmulator` is false for a kept terminal: its session answers the
    /// emulator's queries itself, so they are still answered after this screen closes.
    init(sessionId: String?, initCommand: String?, runtime: TerminalRuntime = .live,
         emulator: TerminalEmulator = TerminalEmulator(), answersEmulator: Bool = true) {
        self.sessionId = sessionId
        self.initCommand = initCommand
        self.runtime = runtime
        self.emulator = emulator
        ownership = RequestOwnership()
        guard answersEmulator else { return }
        emulator.onResponse = { [weak self] data in
            MainActor.assumeIsolated { self?.send(data) }
        }
    }

    deinit {
        ownership.startTask?.cancel()
        // Only this screen's shell: a newer screen's must never be stopped here.
        if let request = ownership.request, runtime.isActive(request) {
            runtime.stop(request)
        }
    }

    /// Whether the capture view should be first responder.
    var wantsKeyboardFocus: Bool { keyboardActive && activeSheet == nil }

    // MARK: Start-up

    /// Starts the shell once. After a failure a later call retries. The work
    /// holds this model only weakly, so a closed screen can go away while the
    /// runtime is still booting.
    func startIfNeeded() {
        guard !hasStarted, ownership.startTask == nil else { return }
        let runtime = runtime
        let request = runtime.prepare()
        ownership.request = request
        let relay = Self.makeRelay(runtime: runtime, request: request, emulator: WeakEmulator(emulator))
        runtime.setOutput({ relay.append($0) }, request)
        runtime.snapshotEnvironment()

        let ownership = ownership
        let sessionId = sessionId
        let initCommand = initCommand
        ownership.startTask = Task { [weak self] in
            /// The screen, if it is still waiting for this request.
            func screen() -> LinuxTerminalViewModel? {
                !Task.isCancelled && runtime.isActive(request) ? self : nil
            }
            defer { if !Task.isCancelled { ownership.startTask = nil } }

            if let failure = await runtime.ensureBooted() {
                screen()?.showStartFailure(failure)
                return
            }
            guard screen() != nil else { return }
            do {
                try await Task.detached(priority: .userInitiated) {
                    // The screen can close between the check above and here.
                    guard runtime.isActive(request) else { throw CancellationError() }
                    try runtime.start(sessionId, request)
                }.value
            } catch {
                // Replaced by a newer screen in the meantime: stop silently.
                guard !(error is CancellationError) else { return }
                screen()?.showStartFailure(error.localizedDescription)
                return
            }
            // Decided before the shell shows: a Code conversation's link types nothing (typedInitCommand).
            var allowed: String?
            if let initCommand { allowed = await Self.typedInitCommand(initCommand, sessionId: sessionId) }
            screen()?.shellDidStart(typing: allowed)
        }
    }

    /// Runs start-up to its end. `startIfNeeded` is the entry point for screens.
    func start() async {
        startIfNeeded()
        await ownership.startTask?.value
    }

    /// The screen went away. A shell that is still starting is cancelled, so
    /// nothing launches or is sent for a closed screen; a later appearance
    /// starts over. A running shell stays until the screen is released.
    func cancelStartup() {
        guard let task = ownership.startTask else { return }
        task.cancel()
        ownership.startTask = nil
        if let request = ownership.request, runtime.isActive(request) { runtime.stop(request) }
        ownership.request = nil
    }

    /// What an `init_command` types into a terminal for `sessionId`. A Code project's conversation (by its stored kind,
    /// a store error counting as Code, also before its project opens after a relaunch) types nothing at all: its text
    /// came from the agent. Every other terminal, a chat's or none (a link from outside), types it as given;
    /// TerminalPrefill then cleans every route's text where it is typed, so it is never run.
    nonisolated static func typedInitCommand(_ command: String, sessionId: String?) async -> String? {
        guard !command.isEmpty else { return nil }
        // A terminal of no chat: main's TerminalPrefill makes it one cleaned line, never run.
        guard let sessionId else { return command }
        return await ShellScopeRegistry.owns(sessionId) ? nil : command
    }

    /// `typing`: the init command as `typedInitCommand` allowed it (nil: nothing to type).
    private func shellDidStart(typing allowed: String?) {
        hasStarted = true
        runtime.didStart()
        if sessionId != nil { send(Self.sessionDirectoryCommand) }
        // Typed, never run: one cleaned line with no terminator (TerminalPrefill). The user presses Return.
        if let typed = TerminalPrefill.input(allowed, bracketedPaste: emulator.bracketedPaste) {
            send(typed)
        }
    }

    /// Nonisolated on purpose: the relay calls `active` on the worker that
    /// appends output, and a closure formed in main-actor code would trap there.
    private nonisolated static func makeRelay(runtime: TerminalRuntime, request: UInt64,
                                              emulator: WeakEmulator) -> RuntimeTerminalOutput {
        RuntimeTerminalOutput(active: { runtime.isActive(request) },
                              receive: { data in MainActor.assumeIsolated { emulator.feed(data) } })
    }

    /// Lets the relay outlive the screen without keeping its emulator.
    private final class WeakEmulator: @unchecked Sendable {
        private weak var emulator: TerminalEmulator?
        init(_ emulator: TerminalEmulator) { self.emulator = emulator }
        @MainActor func feed(_ data: Data) { emulator?.feed(data) }
    }

    /// Printed into the screen, not sent to the shell.
    private func showStartFailure(_ reason: String) {
        let message = AppLocalized("The terminal couldn't start: \(reason)")
        emulator.feed(Data((message + "\r\n").utf8))
    }

    // MARK: Input and size

    func send(_ data: Data) {
        guard !data.isEmpty else { return }
        runtime.send(data)
    }

    func send(_ text: String) {
        send(Data(text.utf8))
    }

    /// Pastes whose lines were joined into one because the program has not
    /// turned paste brackets on; each one shows the note once.
    @Published private(set) var joinedPastes = 0

    static var joinedPasteNote: String { AppLocalized("Pasted as one line — this shell does not support multi-line paste") }

    func pastePasteboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        paste(text)
    }

    /// A paste (the Paste key, or a keyboard inserting several characters with a
    /// line break or control character in them) is filtered the same way
    /// whatever the program asked for: every escape and other control character
    /// (C0, DEL, C1) but tab and the line breaks is dropped, so nothing in it
    /// reaches the program as a key or a sequence, and no end bracket can be
    /// built from the text, however it is nested. U+2028 and U+2029 count as
    /// line breaks. When the program turned paste brackets on, the text goes
    /// inside them with its line breaks (as line feeds and carriage returns),
    /// which are then text, not Return. When it did not, each run of line breaks
    /// is one space, so nothing is submitted: the user presses Return.
    func paste(_ text: String) {
        let bracketed = emulator.bracketedPaste
        var kept = String.UnicodeScalarView()
        var pendingSpace = false
        var joined = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x0A, 0x0D, 0x2028, 0x2029:
                if bracketed { kept.append(scalar.value == 0x0D ? scalar : "\n") } else { pendingSpace = true; joined = true }
            case 0x09:
                if pendingSpace { kept.append(" "); pendingSpace = false }
                kept.append(scalar)
            case 0x00...0x1F, 0x7F...0x9F: continue
            default:
                if pendingSpace { kept.append(" "); pendingSpace = false }
                kept.append(scalar)
            }
        }
        if pendingSpace { kept.append(" ") }
        // The user is told once for this paste (`joinedPastes`, a note in the terminal's bar).
        if joined { joinedPastes += 1 }
        guard bracketed else { send(String(kept)); return }
        send("\u{1B}[200~" + String(kept) + "\u{1B}[201~")
    }

    func resize(cols: Int, rows: Int) {
        emulator.resize(cols: cols, rows: rows)
        // The emulator clamps; report what it actually uses.
        runtime.setSize(Int32(emulator.cols), Int32(emulator.rows))
    }

    /// Sends `clear` and empties the active buffer's scrollback.
    func clearScreen() {
        send("clear\n")
        emulator.activeBuffer.clearScrollback()
        emulator.scrollOffset = 0
        // An empty feed bumps the version so the renderer redraws now.
        emulator.feed(Data())
    }

    // MARK: Keyboard focus

    func toggleKeyboard() {
        TerminalKeyboardFocus.toggle(active: keyboardActive, softwareKeyboardVisible: softwareKeyboardVisible) {
            [weak self] in self?.keyboardActive = $0
        }
    }

    func keyboardWillShow() {
        softwareKeyboardVisible = true
        if activeSheet == nil { keyboardActive = true }
    }

    /// Only marks the keyboard hidden: a hardware keyboard keeps working.
    func keyboardWillHide() {
        softwareKeyboardVisible = false
    }

    func appDidBecomeActive() {
        guard activeSheet == nil else { return }
        keyboardActive = true
        focusRequest &+= 1
    }

    // MARK: Links

    /// A URL offered while the terminal is up: web links open in a preview
    /// sheet (unless already shown). Every offer is consumed.
    func handleOfferedURL(_ offer: SenkoOpenURLBroker.Offer?) {
        guard let offer else { return }
        let broker = SenkoOpenURLBroker.shared
        let sheet = Sheet.link(offer.url, recordScope: offer.recordScope)
        if SenkoOpenURLBroker.isWebScheme(offer.url.scheme), activeSheet != sheet {
            activeSheet = sheet
        }
        broker.consume()
    }
}
