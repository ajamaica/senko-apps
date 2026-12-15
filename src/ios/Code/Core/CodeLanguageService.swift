import Combine
import Foundation
import UIKit
import os

/// The engine's language-server and no-server actions, as the language service calls them (tests give a fake). Every
/// call blocks: never on the main thread. A refusal throws `CodeNative.BridgeError` unchanged.
protocol CodeLspBackend: AnyObject, Sendable {
    func call(_ action: CodeAction, json: Data) throws -> Data
}

/// The project's session (`CodeSession.lsp`): no session lock is held while the engine works, and SE_LSP_WAIT holds
/// none while it waits.
final class CodeSessionLspBackend: CodeLspBackend, @unchecked Sendable {
    private weak var session: CodeSession?

    init(session: CodeSession) { self.session = session }

    func call(_ action: CodeAction, json: Data) throws -> Data {
        guard let session else { throw CodeNative.BridgeError(status: CodeNative.Status.handle, message: "closed") }
        return try session.lsp(action, json: json).bytes
    }
}

/// What a start card's plan came to.
enum CodeServerPlanOutcome: Equatable, Sendable {
    case planned(CodeServerPlanned)
    case refused(CodeServerRefusal)
    /// The project closed meanwhile: nothing to show.
    case closed
}

/// A plan as the start card shows it: the plan (person only), the facts to state, the restart limit.
struct CodeServerPlanned: Equatable, Sendable {
    let plan: CodeLspPlan
    let facts: [String]
    let restartLimit: Int
}

/// What a tapped Start (or Sync and restart) came to.
enum CodeServerStartOutcome: Equatable, Sendable {
    case started(UInt64)
    /// The plan no longer matches what would run: nothing ran; the card plans again and is shown again.
    case stale
    case refused(CodeServerRefusal)
    case closed
}

/// What the status chip and the server sheet show for a language.
enum CodeServerStatus: Equatable {
    /// No server row for this language: the device's word completion and outline only.
    case noServer
    /// A row, and no build machine chosen for it.
    case notSetUp(server: String)
    /// A machine chosen, nothing started (this project open).
    case notStarted(server: String, machine: String)
    case running(server: String, machine: String, state: CodeLspState)
    case stopped(server: String, machine: String, stop: CodeLspStop, host: CodeLanguageService.HostStop?)
}

/// One project's language servers (Phase 5): the catalogue (`SE_LSP_SERVERS`), which build machine serves each language
/// (`CodeProjectSettings.serverHosts`, app data; choosing one starts nothing), the clients the person's taps started and
/// their states (one `SE_LSP_WAIT` loop on a thread of its own), and the device's fallback (word completion, outline).
///
/// Who may start what: a server starts only from the person's tap on a start card (`CodeServerStartCard`, the sheet's or a
/// conversation's), with the plan the card showed passed by value; `SE_LSP_PLAN` (which connects to the machine and runs
/// the person's login shell there) runs only when the person opens such a card. Nothing here plans or starts on its own:
/// not on project open, file open, a tool call, the model, an event or a timer. One tap covers that server for this
/// project open, the engine's crash relaunches included; the host stops it when the project closes, after the app has been
/// in the background past `backgroundLimit`, when any host key is trusted or forgotten, or when its machine is edited or
/// removed, and the next start needs a new tap.
///
/// What the engine answers about a plan (mirror, program, command, the person's `PATH`), a log and anything a server sends
/// stays here and in the cards: none of it is logged or handed to Senko's tools. Android twin: code/core/CodeLanguageService.kt.
@MainActor @Observable
final class CodeLanguageService {
    /// Why the host stopped a client (the engine reports such a stop as the person's own).
    enum HostStop: Equatable, Sendable {
        case closed, background, hostKeys, machineChanged
    }

    struct Client: Equatable {
        let id: UInt64
        let server: String
        /// The machine as it was at the tap: an edit to it stops the client.
        let machine: BuildMachine
        var state: CodeLspState
        var hostStop: HostStop?
    }

    /// The app may stay in the background this long before the project's servers stop.
    nonisolated static let backgroundLimit: Duration = .seconds(30)

    private(set) var rows: [CodeLspServerRow] = []
    private(set) var clients: [UInt64: Client] = [:]
    /// The newest client of each server row: the chip and the sheet follow it.
    private(set) var latest: [String: UInt64] = [:]
    /// Language → machine id (`CodeProjectSettings.serverHosts`).
    private(set) var hosts: [String: String] = [:]
    private(set) var closed = false

    @ObservationIgnored let project: CodeProjectID
    @ObservationIgnored let title: String
    @ObservationIgnored let backend: CodeLspBackend
    @ObservationIgnored private let settings: CodeProjectSettingsStore
    @ObservationIgnored private let machinesSource: @MainActor () -> [BuildMachine]
    @ObservationIgnored private let backgroundLimit: Duration
    /// A monotonic clock that keeps counting while the app is suspended (tests give their own).
    @ObservationIgnored private let now: () -> Duration
    nonisolated static let clockBase = ContinuousClock.now
    /// When the app went to the background (nil while in the foreground), on `now`.
    @ObservationIgnored private var backgroundSince: Duration?
    /// Asks the system for time in the background; the closure it returns ends that time (tests give their own).
    @ObservationIgnored private let holdBackground: @MainActor (@escaping @MainActor () -> Void) -> CodeBackgroundHold
    @ObservationIgnored private var hold: CodeBackgroundHold?
    /// Gives the background time back once a background stop has gone out (`stopForBackground`).
    @ObservationIgnored private var giveBack: Task<Void, Never>?
    /// SE_LSP_STOP calls sent and not yet returned.
    @ObservationIgnored private var pendingStops = 0
    /// The same, for the system's expiry handler, which must wait without the main actor's turn.
    @ObservationIgnored private let stopsInFlight = DispatchGroup()
    /// How long a background stop may wait for the engine to report its clients stopped before the time is given back.
    @ObservationIgnored private let stopGrace: Duration
    private func endHold() {
        hold?.end()
        hold = nil
    }
    @ObservationIgnored private var waitLoop: CodeLspWaitLoop?
    /// Requests waiting for their ticket's event.
    @ObservationIgnored private var pending: [UInt64: CheckedContinuation<CodeLspAnswer, Never>] = [:]
    /// Answers whose event came before the request saw its ticket (at most `earlyLimit`, oldest dropped).
    @ObservationIgnored private var answered: [UInt64: CodeLspAnswer] = [:]
    @ObservationIgnored private var answeredOrder: [UInt64] = []
    private static let earlyLimit = 64
    /// How long a request waits for its event before it answers `.failed` (the engine's own timeouts are 5 s for
    /// completion and 15 s for the rest).
    @ObservationIgnored var requestTimeout: Duration = .seconds(20)
    /// The project's diagnostics changed (a `diagnostics` event, or a server started or stopped): read them again.
    @ObservationIgnored var onDiagnosticsChanged: (@MainActor () -> Void)?
    @ObservationIgnored private var backgroundTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var machinesWatch: AnyCancellable?

    init(project: CodeProjectID, title: String, backend: CodeLspBackend, settings: CodeProjectSettingsStore,
         machines: @escaping @MainActor () -> [BuildMachine] = { BuildMachineStore.shared.machines },
         backgroundLimit: Duration = CodeLanguageService.backgroundLimit, watchStore: Bool = true,
         now: @escaping () -> Duration = { ContinuousClock.now - CodeLanguageService.clockBase },
         holdBackground: (@MainActor (@escaping @MainActor () -> Void) -> CodeBackgroundHold)? = nil,
         stopGrace: Duration = .seconds(3)) {
        self.stopGrace = stopGrace
        self.now = now
        self.holdBackground = holdBackground ?? CodeLanguageService.uiKitHold
        self.project = project
        self.title = title
        self.backend = backend
        self.settings = settings
        machinesSource = machines
        self.backgroundLimit = backgroundLimit
        hosts = settings.settings(project).serverHosts
        observers.append(NotificationCenter.default.addObserver(forName: BuildMachineStore.hostKeysChangedNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hostKeysChanged() }
        })
        if watchStore {
            machinesWatch = BuildMachineStore.shared.$machines.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.machinesChanged() }
            }
        }
    }

    // MARK: The catalogue and the host choice (no network)

    /// Reads the catalogue (`SE_LSP_SERVERS`: fast, no network, nothing starts).
    func loadServers() async {
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode([CodeLspServerRow].self, from: backend.call(.lspServers, json: Data("{}".utf8))) }
        guard !closed, case .success(let rows) = read else { return }
        self.rows = rows
    }

    /// The row that serves `language` (the engine's language id), or nil: the device's fallback only.
    func row(forLanguage language: String) -> CodeLspServerRow? {
        rows.first { $0.languages.contains(language) }
    }

    var machines: [BuildMachine] { machinesSource() }

    /// The build machine chosen for `language`, if it still exists.
    func machine(forLanguage language: String) -> BuildMachine? {
        guard let id = hosts[language].flatMap(UUID.init(uuidString:)) else { return nil }
        return machines.first { $0.id == id }
    }

    /// The person chose which machine serves `language` (nil: none). Kept in app data; nothing starts.
    func choose(_ machine: UUID?, forLanguage language: String) {
        settings.update(project) { $0.serverHosts[language] = machine?.uuidString }
        hosts = settings.settings(project).serverHosts
    }

    /// The newest client of `server`, if any.
    func client(ofServer server: String) -> Client? { latest[server].flatMap { clients[$0] } }

    func status(forLanguage language: String) -> CodeServerStatus {
        guard let row = row(forLanguage: language) else { return .noServer }
        if let client = client(ofServer: row.server) {
            let name = client.machine.name
            switch client.state {
            case .stopped(let stop): return .stopped(server: row.displayName, machine: name, stop: stop, host: client.hostStop)
            default: return .running(server: row.displayName, machine: name, state: client.state)
            }
        }
        guard let machine = machine(forLanguage: language) else { return .notSetUp(server: row.displayName) }
        return .notStarted(server: row.displayName, machine: machine.name)
    }

    /// A running client of `server` (starting, ready, indexing, restarting).
    func runningClient(ofServer server: String) -> Client? {
        guard let client = client(ofServer: server), client.state.isRunning else { return nil }
        return client
    }

    // MARK: Start cards (the person's taps only)

    /// A new start card for `language`'s server on its chosen machine (nothing is planned until the card is opened).
    /// `id`: the card's key (a conversation's card takes its tool call's host-minted key).
    func startCard(forLanguage language: String, id: String = UUID().uuidString.lowercased()) -> CodeServerStartCard? {
        guard !closed, let row = row(forLanguage: language), let machine = machine(forLanguage: language) else { return nil }
        return CodeServerStartCard(service: self, purpose: .start, server: row.server, serverName: row.displayName, machine: machine,
                                   language: language, id: id)
    }

    /// A new Sync and restart card for the running client of `language`'s server (on its own machine).
    func restartCard(forLanguage language: String) -> CodeServerStartCard? {
        guard !closed, let row = row(forLanguage: language), let client = runningClient(ofServer: row.server) else { return nil }
        return CodeServerStartCard(service: self, purpose: .syncRestart(client: client.id), server: row.server,
                                   serverName: row.displayName, machine: client.machine, language: language)
    }

    /// The machine with `machine`'s id as it is now, if it is still exactly `machine`.
    func unchanged(_ machine: BuildMachine) -> Bool { machines.first { $0.id == machine.id } == machine }

    /// `SE_LSP_PLAN` for a card the person opened: connects to the machine (host key, the device key) and runs the
    /// person's login shell there; syncs and starts nothing. Only `CodeServerStartCard.open` and `checkAgain` call it.
    func plan(server: String, machine: BuildMachine) async -> CodeServerPlanOutcome {
        guard !closed else { return .closed }
        let backend = backend
        let request: Data
        do { request = try Self.request(server: server, machine: machine, mirror: mirror()) } catch { return .refused(.other) }
        let answer = await Self.offMain { try CodeLspPlan.answer(backend.call(.lspPlan, json: request)) }
        guard !closed else { return .closed }
        switch answer {
        case .success(let planned): return .planned(CodeServerPlanned(plan: planned.plan, facts: planned.facts, restartLimit: planned.restartLimit))
        case .failure(let error): return Self.closedOr(error).map { .refused($0) } ?? .closed
        }
    }

    /// `SE_LSP_START` with the plan the card showed, unchanged: the person's tap on Start only.
    func start(server: String, machine: BuildMachine, plan: CodeLspPlan, keyEpoch: Int) async -> CodeServerStartOutcome {
        guard !closed else { return .closed }
        let backend = backend
        let request: Data
        do { request = try Self.request(server: server, machine: machine, mirror: mirror(), plan: plan) } catch { return .refused(.other) }
        let answer = await Self.offMain { try JSONDecoder().decode(Started.self, from: backend.call(.lspStart, json: request)).client }
        return started(answer, server: server, machine: machine, keyEpoch: keyEpoch)
    }

    /// `SE_LSP_SYNC_RESTART` with the plan the card showed: the person's tap on Sync and restart only. The project's
    /// files (Senko's and the person's saved changes) reach the machine now, and the server starts again.
    func syncRestart(client: UInt64, server: String, machine: BuildMachine, plan: CodeLspPlan, keyEpoch: Int) async -> CodeServerStartOutcome {
        guard !closed else { return .closed }
        let backend = backend
        let request: Data
        do { request = try Self.request(server: server, machine: machine, mirror: mirror(), plan: plan, client: client) }
        catch { return .refused(.other) }
        let answer = await Self.offMain { try JSONDecoder().decode(Started.self, from: backend.call(.lspSyncRestart, json: request)).client }
        let outcome = started(answer, server: server, machine: machine, keyEpoch: keyEpoch)
        // Once its checks passed, the old client stopped whatever came after: read what the engine says it is now.
        if case .started = outcome {} else { await refreshClients() }
        if case .started = outcome, clients[client]?.state.isRunning == true { clients[client]?.state = .stopped(CodeLspStop(kind: "user")) }
        return outcome
    }

    private struct Started: Decodable { let client: UInt64 }

    /// A start's answer. A start takes seconds to a minute (the project is synced first): if the machine was edited or
    /// removed, or a host key trusted or forgotten, while it ran, what the card showed is no longer what runs, so the new
    /// client stops at once (the card says the machine changed, or is planned and shown again).
    private func started(_ answer: Result<UInt64, Error>, server: String, machine: BuildMachine, keyEpoch: Int) -> CodeServerStartOutcome {
        switch answer {
        case .success(let id):
            guard !closed else { return .closed }
            clients[id] = Client(id: id, server: server, machine: machine, state: .starting)
            latest[server] = id
            startWaiting()
            if !unchanged(machine) {
                stop(id, host: .machineChanged)
                return .refused(.machineChanged)
            }
            if BuildMachineStore.keyEpoch != keyEpoch {
                stop(id, host: .hostKeys)
                return .stale
            }
            // Finished while the app is away: past the limit since leaving, stopped now (the stop still held awake);
            // else watched like the others, from the moment it left.
            if let since = backgroundSince, now() - since >= backgroundLimit { stopForBackground() } else { watchBackground() }
            onDiagnosticsChanged?()
            return .started(id)
        case .failure(let error):
            if let bridge = error as? CodeNative.BridgeError, bridge.code == "stale" || bridge.status == CodeNative.Status.stale {
                return closed ? .closed : .stale
            }
            return Self.closedOr(error).map { closed ? .closed : .refused($0) } ?? .closed
        }
    }

    /// A refusal, or nil when the project closed under the call (`SE_HANDLE`, "cancelled").
    nonisolated private static func closedOr(_ error: Error) -> CodeServerRefusal? {
        guard let bridge = error as? CodeNative.BridgeError else { return .other }
        if bridge.status == CodeNative.Status.handle || bridge.code == "cancelled" { return nil }
        return CodeServerRefusal(bridge)
    }

    // MARK: Stopping

    /// The person's Stop (`SE_LSP_STOP`).
    func stop(client id: UInt64) {
        stop(id, host: nil)
    }

    /// Stops `id` (marked stopped here at once). With `waitMs`, the SE_LSP_STOP call returns only once the server's
    /// connection has closed on its machine (or `waitMs` passed): the engine's `stopped` report comes before its
    /// shutdown has left, so only the call's return says the stop went out.
    private func stop(_ id: UInt64, host: HostStop?, waitMs: Int = 0) {
        guard var client = clients[id], client.state.isRunning else { return }
        client.state = .stopped(CodeLspStop(kind: "user"))
        client.hostStop = host
        clients[id] = client
        forgetAwaiting(server: client.server)
        onDiagnosticsChanged?()
        let backend = backend
        let request = Data((waitMs > 0 ? "{\"client\":\(id),\"waitMs\":\(min(waitMs, 5_000))}" : "{\"client\":\(id)}").utf8)
        pendingStops += 1
        let group = stopsInFlight
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? backend.call(.lspStop, json: request)
            group.leave()
            Task { @MainActor [weak self] in self?.pendingStops -= 1 }
        }
    }

    private func stopAll(_ host: HostStop, waitMs: Int = 0) {
        for id in clients.keys.sorted() where clients[id]?.state.isRunning == true { stop(id, host: host, waitMs: waitMs) }
    }

    /// How long a background stop waits for the machine-side close (SE_LSP_STOP `waitMs`).
    static let backgroundStopWaitMs = 3_000

    /// A host key was trusted or forgotten (any machine's): every server this project's taps started stops.
    func hostKeysChanged() {
        guard !closed else { return }
        stopAll(.hostKeys)
    }

    /// The person's build machines changed: a client whose machine was edited or removed stops.
    func machinesChanged() {
        guard !closed else { return }
        let now = machines
        for (id, client) in clients where client.state.isRunning && !now.contains(client.machine) { stop(id, host: .machineChanged) }
    }

    /// The app left (`active` false) or came back to the foreground. Past `backgroundLimit` away, the project's servers
    /// stop, and the next start needs a new tap:
    /// - while away, a timer stops them at the limit, under a background task held for that time (the system may end
    ///   that time early: then they stop at once, since nothing could watch the limit after);
    /// - iOS can suspend the app anyway, and a suspended timer never fires: so on return the time away is checked FIRST,
    ///   before the timer is cancelled and before any queued work (a wait-loop event, a reconnect) runs, and past the
    ///   limit every client is stopped right there.
    func scenePhaseChanged(active: Bool) {
        if active {
            if let since = backgroundSince, now() - since >= backgroundLimit { stopAll(.background) }
            backgroundSince = nil
            backgroundTask?.cancel()
            backgroundTask = nil
            giveBack?.cancel()
            giveBack = nil
            endHold()
            return
        }
        guard !closed, backgroundSince == nil else { return }
        backgroundSince = now()
        watchBackground()
    }

    /// While away with a client running: holds background time and stops every client at the limit (counted from
    /// leaving), or 5 s before the system takes the time back, whichever comes first. With no time at all, stops at
    /// once. Also called when a start finishes while away. Does nothing in the foreground or when already watching.
    private func watchBackground() {
        guard let since = backgroundSince, !closed, hold == nil, backgroundTask == nil,
              clients.values.contains(where: { $0.state.isRunning }) else { return }
        let held = holdBackground { [weak self] in
            // The system takes the time back: the stop goes out with what time is safely left (1 s kept for the end),
            // waited for right here, then the time is given back (the handler must end it before it returns).
            guard let self else { return }
            let left = self.hold?.remaining().map { $0 - .seconds(1) } ?? .zero
            let waitMs = max(0, min(Self.backgroundStopWaitMs, Int(left.components.seconds * 1000)
                                     + Int(left.components.attoseconds / 1_000_000_000_000_000)))
            self.stopAll(.background, waitMs: waitMs)
            if waitMs > 0 { _ = self.stopsInFlight.wait(timeout: .now() + .milliseconds(waitMs + 200)) }
            self.endHold()
        }
        hold = held
        if held.denied { return stopForBackground() }
        let limit = backgroundLimit, now = now
        backgroundTask = Task { [weak self] in
            var deadline = since + limit
            while true {
                guard let self, !Task.isCancelled else { return }
                let at = now()
                if let left = self.hold?.remaining() { deadline = min(deadline, at + left - .seconds(5)) }
                if at >= deadline { break }
                do { try await Task.sleep(for: min(deadline - at, .milliseconds(250))) } catch { return }
            }
            // Done watching: a start that finishes later while still away is watched (and stopped) anew.
            self?.backgroundTask = nil
            self?.stopForBackground()
        }
    }

    /// Stops every client for the background with `waitMs`, and gives the time back only when those SE_LSP_STOP calls
    /// have returned (the connections closed on their machines, or the wait passed): the engine's `stopped` report
    /// comes before its shutdown leaves, so it proves nothing. A safety cap of the wait plus `stopGrace`, on the
    /// service's clock, still gives the time back if a call never returns. The clients stay stopped either way.
    private func stopForBackground() {
        if hold == nil {
            hold = holdBackground { [weak self] in
                self?.stopAll(.background)
                self?.endHold()
            }
        }
        stopAll(.background, waitMs: Self.backgroundStopWaitMs)
        let cap = now() + .milliseconds(Self.backgroundStopWaitMs) + stopGrace, now = now
        giveBack?.cancel()
        giveBack = Task { [weak self] in
            while true {
                guard let self, !Task.isCancelled else { return }
                if self.pendingStops == 0 || now() >= cap { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            self?.endHold()
        }
    }

    /// The system's background time (`UIApplication.beginBackgroundTask`): denied when the system gives none.
    static func uiKitHold(_ expired: @escaping @MainActor () -> Void) -> CodeBackgroundHold {
        systemHold(begin: { handler in
            let id = UIApplication.shared.beginBackgroundTask(withName: "code.lsp.background") {
                MainActor.assumeIsolated { handler() }
            }
            return id == .invalid ? nil : id.rawValue
        }, end: { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: $0)) }, remaining: {
            let left = UIApplication.shared.backgroundTimeRemaining
            return left.isFinite && left < 86_400 ? .milliseconds(Int(left * 1000)) : nil
        }, expired: expired)
    }

    /// A hold over the system's calls (tests give their own). The task is ended exactly once, and the expiration
    /// handler always ends it itself after `expired` ran: even if the service has gone (released without `close()`),
    /// iOS never has to terminate the app for a task left running.
    static func systemHold(begin: @MainActor (@escaping @MainActor () -> Void) -> Int?, end: @escaping @MainActor (Int) -> Void,
                           remaining: @escaping @MainActor () -> Duration?,
                           expired: @escaping @MainActor () -> Void) -> CodeBackgroundHold {
        final class Once { var id: Int?; var ended = false }
        let once = Once()
        let finish: @MainActor () -> Void = {
            guard !once.ended, let id = once.id else { return }
            once.ended = true
            end(id)
        }
        once.id = begin {
            expired()
            finish()
        }
        return CodeBackgroundHold(denied: once.id == nil, remaining: remaining, end: finish)
    }

    /// The project closed: every client stops (the engine also ends them when the project closes), the wait loop ends,
    /// and a plan or start still under way comes to nothing here.
    func close() {
        guard !closed else { return }
        stopAll(.closed)
        closed = true
        awaitingPublish = [:]
        abandonedPublish = []
        for ticket in Array(pending.keys) { finish(ticket: ticket, with: .failed) }
        answered = [:]
        answeredOrder = []
        onDiagnosticsChanged = nil
        backgroundTask?.cancel()
        giveBack?.cancel()
        endHold()
        waitLoop?.stop()
        waitLoop = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        machinesWatch = nil
    }

    // MARK: Events

    private func startWaiting() {
        guard waitLoop == nil, !closed else { return }
        let loop = CodeLspWaitLoop(backend: backend) { [weak self] events in
            Task { @MainActor in self?.handle(events) }
        }
        waitLoop = loop
        loop.start()
    }

    func handle(_ events: [CodeLspEvent]) {
        guard !closed else { return }
        var diagnosticsChanged = false
        for event in events {
            switch event {
            case .state(let id, _, _, let state):
                guard var client = clients[id] else { continue }
                // One the host stopped stays stopped here, whatever was queued before its stop.
                if client.hostStop != nil, state.isRunning { clients[id] = client; continue }
                if client.state.isRunning != state.isRunning { diagnosticsChanged = true }
                // A server that stops or restarts won't report on what Senko changed: nothing waits for it.
                switch state {
                case .stopped, .restarting: forgetAwaiting(server: client.server)
                default: break
                }
                client.state = state
                clients[id] = client
            case .result(_, let ticket, let revision, let stale, let result):
                deliver(.result(result, revision: revision, stale: stale), ticket: ticket)
            case .failed(let ticket):
                deliver(.failed, ticket: ticket)
            case .diagnostics(let path, _, _, let report):
                // Only the server's own publish with a version at or after Senko's revision is its report on Senko's
                // change; the engine's shift on an edit is not. A null version never counts (the file isn't open on
                // that server). A publish the server sent without a version arrives stamped by the engine with the
                // last version it sent that server, so it can settle.
                if case .publish(let version?) = report, let waiting = awaitingPublish[path], version >= waiting.revision {
                    awaitingPublish[path] = nil
                }
                diagnosticsChanged = true
            case .other:
                break
            }
        }
        if diagnosticsChanged { onDiagnosticsChanged?() }
    }

    /// A ticket's answer to its waiting request, or kept a moment for a request that hasn't seen its ticket yet.
    private func deliver(_ answer: CodeLspAnswer, ticket: UInt64) {
        if pending[ticket] != nil { return finish(ticket: ticket, with: answer) }
        answered[ticket] = answer
        answeredOrder.append(ticket)
        while answeredOrder.count > Self.earlyLimit { answered.removeValue(forKey: answeredOrder.removeFirst()) }
    }

    /// The clients' states as the engine has them now (`SE_LSP_SERVERS`, no network).
    func refreshClients() async {
        await loadServers()
        for row in rows {
            for entry in row.clients where clients[entry.client] != nil { clients[entry.client]?.state = entry.state }
        }
    }

    // MARK: Requests to a running server (completion, signature help, hover) and diagnostics

    /// Whether `language`'s server has a client the person's tap started that runs now (starting, ready, indexing,
    /// restarting). Only then does the editor ask it anything; nothing here plans, starts or stops one.
    func serving(language: String) -> Bool {
        guard !closed, let row = row(forLanguage: language) else { return false }
        return runningClient(ofServer: row.server) != nil
    }

    /// SE_LSP_REQUEST `kind` at `pos` of `buffer` at `revision`, off the main thread; the answer comes through the wait
    /// loop's `result`/`failed` event for its ticket. A cancelled task cancels the ticket (SE_LSP_CANCEL, no event
    /// follows); the project closing, or no answer within `requestTimeout`, answers `.failed`. Asks only a server that
    /// already runs: the engine answers `noServer` otherwise, and nothing starts.
    func request(buffer: UInt64, revision: UInt64, pos: CodePos, kind: CodeLspKind) async -> CodeLspAnswer {
        guard !closed else { return .failed }
        let object: [String: Any] = ["buffer": NSNumber(value: buffer), "revision": NSNumber(value: revision),
                                     "pos": ["line": NSNumber(value: pos.line), "col": NSNumber(value: pos.col)], "kind": kind.json]
        guard let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return .failed }
        struct Ticket: Decodable { let ticket: UInt64 }
        let backend = backend
        let sent = await Self.offMain { try JSONDecoder().decode(Ticket.self, from: backend.call(.lspRequest, json: json)).ticket }
        let ticket: UInt64
        switch sent {
        case .success(let value): ticket = value
        case .failure(let error):
            guard let bridge = error as? CodeNative.BridgeError else { return .failed }
            if bridge.status == CodeNative.Status.stale { return .notCurrent(bridge.revision) }
            return .refused(bridge.code.isEmpty ? "failed" : bridge.code)
        }
        guard !closed else { return .failed }
        if let early = answered.removeValue(forKey: ticket) { return early }
        let timeout = requestTimeout
        let timer = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled else { return }
            self?.finish(ticket: ticket, with: .failed)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<CodeLspAnswer, Never>) in
                pending[ticket] = continuation
                if Task.isCancelled { cancel(ticket: ticket) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(ticket: ticket) }
        }
    }

    /// A request still waiting gets `answer` (once).
    private func finish(ticket: UInt64, with answer: CodeLspAnswer) {
        pending.removeValue(forKey: ticket)?.resume(returning: answer)
    }

    /// The ticket's task was cancelled: it answers `.failed` now and the engine forgets it (no event follows).
    private func cancel(ticket: UInt64) {
        guard pending[ticket] != nil else { return }
        finish(ticket: ticket, with: .failed)
        let backend = backend
        let json = Data("{\"ticket\":\(ticket)}".utf8)
        DispatchQueue.global(qos: .utility).async { _ = try? backend.call(.lspCancel, json: json) }
    }

    /// SE_LSP_DIAGNOSTICS for the project, or for `path` only, at `minSeverity` or worse (the engine's default: hint)
    /// (never waits for a server), off the main thread: nil with no server running or on any refusal (no error state:
    /// diagnostics are simply absent).
    func diagnostics(path: String? = nil, minSeverity: String? = nil) async -> CodeDiagnosticsAnswer? {
        guard !closed else { return nil }
        var object: [String: Any] = [:]
        if let path { object["path"] = path }
        if let minSeverity { object["minSeverity"] = minSeverity }
        guard let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode(CodeDiagnosticsAnswer.self, from: backend.call(.lspDiagnostics, json: json)) }
        guard !closed, case .success(let answer) = read else { return nil }
        return answer
    }

    // MARK: Senko's edits and the server's next report (lsp_diagnostics' `settled`, Phase 5 Task 10)

    /// A file Senko changed while a server of its language ran: the buffer revision of Senko's change, the server that
    /// should report on it, and when (on `now`).
    struct Awaiting: Equatable {
        let revision: UInt64
        let server: String
        let since: Duration
    }

    /// Files Senko changed, until their server publishes for that revision or later (fix round 1: the event's `source`
    /// and `version`; fix round 2: only a publish whose event version is not null counts). An entry also goes when that server stops or restarts, when the file closes in the editor, when
    /// the project closes, and once it has been waited for `settleTimeout` (so one file the server never reports on
    /// costs one wait, never every later call).
    private(set) var awaitingPublish: [String: Awaiting] = [:]
    /// How long lsp_diagnostics waits for those reports.
    @ObservationIgnored var settleTimeout: Duration = .seconds(5)

    /// Senko changed `path` (a file of `language`) to `revision`: if a server of that language runs, its report on that
    /// revision is waited for. Called right after the engine's edit, before the caller awaits anything.
    func senkoEdited(path: String, language: String, revision: UInt64) {
        guard !closed, let row = row(forLanguage: language), runningClient(ofServer: row.server) != nil else { return }
        awaitingPublish[path] = Awaiting(revision: revision, server: row.server, since: now())
        // This edit is waited for on its own: an older wait that was abandoned no longer speaks for it (final fix wave).
        abandonedPublish.remove(path)
    }

    /// Files whose wait ended without their server's report (tab closed, server stopped): the next wait that covers one
    /// answers not settled, once (fix round 2, N2).
    private(set) var abandonedPublish: Set<String> = []

    /// The editor closed `path`: nothing waits for a report on it (the next call says it never came).
    func fileClosed(path: String) {
        if awaitingPublish.removeValue(forKey: path) != nil { abandonedPublish.insert(path) }
    }

    private func forgetAwaiting(server: String) {
        for (path, waiting) in awaitingPublish where waiting.server == server {
            awaitingPublish[path] = nil
            abandonedPublish.insert(path)
        }
    }

    /// Waits until no file Senko changed (`path` alone, when given) waits for its server's report, each at most
    /// `settleTimeout` from when it was changed. True when none does (settled). Entries past their time are dropped,
    /// and the answer is false for them: the server hadn't reported.
    func waitForPublish(path: String?) async -> Bool {
        var settled = true
        let abandoned = abandonedPublish.filter { path == nil || $0 == path }
        if !abandoned.isEmpty {
            settled = false
            abandonedPublish.subtract(abandoned)
        }
        func relevant() -> [String] { awaitingPublish.keys.filter { path == nil || $0 == path } }
        while !relevant().isEmpty {
            guard !closed else { return false }
            let expired = relevant().filter { now() - (awaitingPublish[$0]?.since ?? .zero) >= settleTimeout }
            if !expired.isEmpty {
                settled = false
                for key in expired { awaitingPublish[key] = nil }
                continue
            }
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled { return false }
        }
        return settled
    }

    /// The running client that serves `language` (the one whose answers, and their tokens and handles, are its own).
    func servingClient(language: String) -> UInt64? {
        guard !closed, let row = row(forLanguage: language) else { return nil }
        return runningClient(ofServer: row.server)?.id
    }

    // MARK: A file outside the project (the person's tap on a location only)

    /// What reading a file outside the project came to.
    enum PeekOutcome: Equatable, Sendable {
        case read(name: String, text: String)
        /// The engine's code (`noServer`, `limit`, `notFile`, `binary`, `badRequest`, a connection's code).
        case refused(String)
        /// The project closed meanwhile: nothing to show.
        case closed
    }

    /// `SE_LSP_PEEK`: the file behind `token` (from `client`'s own definition or references answer), read on the build
    /// machine, read-only, at most 1 MiB. Slow (its own connection): off the main thread. Only the person's tap on a
    /// location calls this; the text is untrusted, never logged and never handed to Senko.
    func peek(client: UInt64, token: String) async -> PeekOutcome {
        guard !closed else { return .closed }
        guard let json = try? JSONSerialization.data(withJSONObject: ["client": NSNumber(value: client), "token": token]) else {
            return .refused("badRequest")
        }
        struct Answer: Decodable { let name: String; let untrustedText: String }
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode(Answer.self, from: backend.call(.lspPeek, json: json)) }
        guard !closed else { return .closed }
        switch read {
        case .success(let answer): return .read(name: answer.name, text: answer.untrustedText)
        case .failure(let error):
            guard let bridge = error as? CodeNative.BridgeError else { return .refused("failed") }
            if bridge.status == CodeNative.Status.handle || bridge.code == "cancelled" { return .closed }
            return .refused(bridge.code.isEmpty ? "failed" : bridge.code)
        }
    }

    // MARK: A server's edit (the person's preview, then the person's apply)

    /// `SE_LSP_PREVIEW_EDIT` of a held edit (the handle is used up): every file and change, whole. Slow (reads files):
    /// off the main thread. The person's path only: never Senko's tools or the model.
    func previewEdit(handle: String) async -> Result<CodeEditPreview, CodeEditRefusal> {
        guard !closed else { return .failure(.closed) }
        guard let json = try? JSONSerialization.data(withJSONObject: ["edit": handle]) else { return .failure(CodeEditRefusal(code: "badRequest")) }
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode(CodeEditPreview.self, from: backend.call(.lspPreviewEdit, json: json)) }
        guard !closed else { return .failure(.closed) }
        return read.mapError(CodeEditRefusal.init)
    }

    /// `SE_LSP_APPLY` of exactly what the preview `handle` showed (the handle is used up): all or nothing, or
    /// `applyIncomplete` naming what was left changed. Slow (writes files): off the main thread. The person's tap only.
    func applyEdit(preview handle: String) async -> Result<CodeApplyAnswer, CodeEditRefusal> {
        guard !closed else { return .failure(.closed) }
        guard let json = try? JSONSerialization.data(withJSONObject: ["preview": handle]) else { return .failure(CodeEditRefusal(code: "badRequest")) }
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode(CodeApplyAnswer.self, from: backend.call(.lspApply, json: json)) }
        // An apply that finished is reported even if the project is closing (the files changed).
        if case .failure(let error) = read, closed, CodeEditRefusal(error).code != "applyIncomplete" { return .failure(.closed) }
        return read.mapError(CodeEditRefusal.init)
    }

    // MARK: The log (the person's request only)

    /// The server's stderr and log messages (`SE_LSP_LOG`): untrusted, for the sheet's log view only; never logged,
    /// never given to Senko.
    func log(client id: UInt64) async -> String? {
        let backend = backend
        let request = Data("{\"client\":\(id)}".utf8)
        struct Answer: Decodable { let text: String }
        let read = await Self.offMain { try JSONDecoder().decode(Answer.self, from: backend.call(.lspLog, json: request)).text }
        guard !closed, case .success(let text) = read else { return nil }
        return text
    }

    // MARK: The device's fallback (no server)

    /// `SE_WORD_COMPLETE` at `pos` of `buffer` at `revision`: nil when it was refused (a newer revision, no buffer).
    func wordComplete(buffer: UInt64, revision: UInt64, pos: CodePos) async -> CodeWordCompletion? {
        struct Request: Encodable { let buffer: UInt64; let revision: UInt64; let pos: CodePos }
        guard !closed, let request = try? JSONEncoder().encode(Request(buffer: buffer, revision: revision, pos: pos)) else { return nil }
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode(CodeWordCompletion.self, from: backend.call(.wordComplete, json: request)) }
        guard !closed, case .success(let words) = read else { return nil }
        return words
    }

    /// `SE_OUTLINE` of `buffer` at `revision` (on demand, never per keystroke).
    func outline(buffer: UInt64, revision: UInt64) async -> CodeOutline? {
        struct Request: Encodable { let buffer: UInt64; let revision: UInt64 }
        guard !closed, let request = try? JSONEncoder().encode(Request(buffer: buffer, revision: revision)) else { return nil }
        let backend = backend
        let read = await Self.offMain { try JSONDecoder().decode(CodeOutline.self, from: backend.call(.outline, json: request)) }
        guard !closed, case .success(let outline) = read else { return nil }
        return outline
    }

    // MARK: Plumbing

    struct Mirror: Encodable, Sendable {
        struct Remote: Encodable, Sendable { let name: String; let url: String }
        let projectId: String
        let deviceId: String
        let name: String
        let remote: Remote?
    }

    /// The project's mirror, as the Run tab names it (`CodeRunController.mirror`): the same folder on the machine.
    func mirror() -> Mirror {
        let remote = settings.settings(project).remotes["origin"].map { Mirror.Remote(name: "origin", url: $0) }
        return Mirror(projectId: project.raw.uuidString.lowercased(), deviceId: DeviceIdentity.deviceId, name: title, remote: remote)
    }

    /// `{"client"?,"server","machine","mirror","plan"?}`, the plan as the engine answered it.
    nonisolated static func request(server: String, machine: BuildMachine, mirror: Mirror, plan: CodeLspPlan? = nil,
                                    client: UInt64? = nil) throws -> Data {
        var object: [String: Any] = [
            "server": server,
            "machine": try JSONSerialization.jsonObject(with: JSONEncoder().encode(machine.engineForm)),
            "mirror": try JSONSerialization.jsonObject(with: JSONEncoder().encode(mirror)),
        ]
        if let plan { object["plan"] = try JSONSerialization.jsonObject(with: plan.raw) }
        if let client { object["client"] = NSNumber(value: client) }
        return try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys])
    }

    /// A blocking engine call on a background queue (never the main thread, never the cooperative pool's threads, which
    /// a plan or start would hold for as long as the machine takes).
    nonisolated static func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: Result { try body() }) }
        }
    }

    #if DEBUG
    /// Tests: whether the wait loop runs.
    var waitingForTests: Bool { waitLoop != nil }

    /// Tests: a client of `server` that a card's start would have made (the start itself is the card's business and
    /// has its own tests), with the wait loop running.
    func adoptRunningClientForTests(_ id: UInt64, server: String, machine: BuildMachine, state: CodeLspState = .ready) {
        clients[id] = Client(id: id, server: server, machine: machine, state: state)
        latest[server] = id
        startWaiting()
        onDiagnosticsChanged?()
    }
    #endif
}

/// Time in the background the system lends the app: `denied` when it gives none; `remaining` before it takes it back
/// (nil while unknown, as right after the app leaves the foreground); `end` gives it back.
struct CodeBackgroundHold {
    let denied: Bool
    let remaining: @MainActor () -> Duration?
    let end: @MainActor () -> Void
}

/// The project's one `SE_LSP_WAIT` loop, on a thread of its own (never the main thread, the coordinator's actor or the
/// session's lock): waits up to 500 ms at a time and hands the events to the main actor. Ends when stopped or when the
/// project is gone (`SE_HANDLE`).
final class CodeLspWaitLoop: @unchecked Sendable {
    static let threadName = "code.lsp.wait"
    private static let log = Logger(subsystem: "com.usesenko.app", category: "code.lsp")
    private let backend: CodeLspBackend
    private let deliver: @Sendable ([CodeLspEvent]) -> Void
    private let lock = NSLock()
    private var stopped = false

    init(backend: CodeLspBackend, deliver: @escaping @Sendable ([CodeLspEvent]) -> Void) {
        self.backend = backend
        self.deliver = deliver
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = Self.threadName
        thread.qualityOfService = .utility
        thread.start()
    }

    func stop() { lock.withLock { stopped = true } }

    private var isStopped: Bool { lock.withLock { stopped } }

    private func run() {
        let request = Data("{\"timeoutMs\":500}".utf8)
        var failures = 0
        while !isStopped {
            do {
                let data = try backend.call(.lspWait, json: request)
                failures = 0
                guard let answer = try? JSONDecoder().decode(CodeLspWaitAnswer.self, from: data) else {
                    Thread.sleep(forTimeInterval: 0.2)
                    continue
                }
                if !answer.events.isEmpty, !isStopped { deliver(answer.events) }
            } catch let error as CodeNative.BridgeError where error.status == CodeNative.Status.handle {
                return
            } catch {
                // The kind only: no text of the engine's or a server's is logged.
                Self.log.debug("wait failed: \(String(describing: type(of: error)), privacy: .public)")
                failures += 1
                Thread.sleep(forTimeInterval: min(2, 0.2 * Double(failures)))
            }
        }
    }
}
