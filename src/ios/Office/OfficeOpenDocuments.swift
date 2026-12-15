import Foundation
import UIKit

/// The documents open in a Senko editor (SPEC.md "Agent tool and Draft with Senko" F):
/// `senko-docs` reads and edits these through their editor and never writes their files.
/// Models register when they open and leave on Done, delete or release; entries are weak.
@MainActor
enum OfficeOpenDocuments {
    private final class Entry {
        weak var model: OfficeEditorModel?
        init(_ model: OfficeEditorModel) { self.model = model }
    }

    /// Oldest first, so `current` is the editor opened last.
    private static var entries: [Entry] = []

    static func register(_ model: OfficeEditorModel) {
        unregister(model)
        entries.append(Entry(model))
    }

    static func unregister(_ model: OfficeEditorModel) {
        entries.removeAll { $0.model == nil || $0.model === model }
    }

    /// The editor showing `url`'s file, comparing standardized, symlink-resolved paths of each
    /// session's current URL (so a rename is followed and every spelling of the file matches).
    /// Names are compared ignoring case and Unicode normalization, as the Documents volume does.
    static func model(for url: URL) -> OfficeEditorModel? {
        let key = Self.key(url)
        return live.last { Self.key($0.session.url) == key }
    }

    /// The editor opened last that is still open.
    static var current: OfficeEditorModel? { live.last }

    /// Spreadsheets open in a Sheets screen, by token (one per screen) → file key. One writer per
    /// file: a second window asking for an open spreadsheet is refused (Android: `registerSheet`),
    /// so two windows never save over each other. `senko-docs open` doesn't show a document over one.
    private static var sheets: [UUID: String] = [:]

    static var openSheets: Int { sheets.count }

    /// Claims `url` for a Sheets screen; nil when another screen has it open.
    static func claimSheet(_ url: URL) -> UUID? {
        let key = key(url)
        guard !sheets.values.contains(key) else { return nil }
        let token = UUID()
        sheets[token] = key
        return token
    }

    static func releaseSheet(_ token: UUID) {
        sheets[token] = nil
        sheetScenes[token] = nil
        sheetModels[token] = nil
    }

    /// The workbook each claim's screen shows, once it opened (`senko-sheets` routes through it).
    private static var sheetModels: [UUID: WeakSheet] = [:]

    private final class WeakSheet {
        weak var model: SheetsDocumentModel?
        init(_ model: SheetsDocumentModel) { self.model = model }
    }

    /// The claim's screen shows `model`; a sheet a card asked for while it opened shows now.
    static func registerSheetModel(_ model: SheetsDocumentModel, claim token: UUID) {
        guard sheets[token] != nil else { return }
        sheetModels[token] = WeakSheet(model)
        if let name = takeRequestedSheet(for: model.url) { model.show(sheetNamed: name) }
    }

    /// The open workbook showing `url`, if a Sheets screen has one (not while it opens or closes).
    static func sheetModel(for url: URL) -> SheetsDocumentModel? {
        let key = key(url)
        guard let token = sheets.first(where: { $0.value == key })?.key, let model = sheetModels[token]?.model,
              model.isOpen else { return nil }
        return model
    }

    /// A card's Open asks for a sheet by name: an open workbook shows it now, a workbook still to
    /// open shows it once it does (`takeRequestedSheet`).
    private static var requestedSheets: [String: String] = [:]

    static func requestSheet(_ name: String, for url: URL) {
        if let model = sheetModel(for: url) {
            model.show(sheetNamed: name)
        } else {
            requestedSheets[key(url)] = name
        }
    }

    static func takeRequestedSheet(for url: URL) -> String? {
        requestedSheets.removeValue(forKey: key(url))
    }

    /// The window (scene session id) each claim's screen is in.
    private static var sheetScenes: [UUID: String] = [:]

    /// The claim's screen is in this window.
    static func sheetScene(_ token: UUID, session: String) {
        if sheets[token] != nil { sheetScenes[token] = session }
    }

    /// The window showing `url` in a Sheets screen, if Senko knows it.
    static func sceneSession(holding url: URL) -> UISceneSession? {
        let key = key(url)
        guard let token = sheets.first(where: { $0.value == key })?.key, let id = sheetScenes[token] else { return nil }
        return UIApplication.shared.openSessions.first { $0.persistentIdentifier == id }
    }

    /// Asks the system to bring the window showing `url` forward (iPad), unless it is `except`.
    /// True when asked; `failed` runs on the main actor if the system refuses.
    @discardableResult
    static func raiseSheet(_ url: URL, except current: String?, failed: @escaping @MainActor (Error) -> Void = { _ in }) -> Bool {
        guard let session = sceneSession(holding: url), session.persistentIdentifier != current else { return false }
        let request = UISceneSessionActivationRequest(session: session)
        UIApplication.shared.activateSceneSession(for: request) { error in
            Task { @MainActor in failed(error) }
        }
        return true
    }

    /// The screen's file was renamed.
    static func sheetMoved(_ token: UUID, to url: URL) {
        if sheets[token] != nil { sheets[token] = key(url) }
    }

    static func isSheetOpen(_ url: URL) -> Bool { sheets.values.contains(key(url)) }

    // MARK: Headless agent writes (agent.md "How an edit runs", "The file's claim")

    /// A headless `senko-sheets` write's claim on a file (Android: `SheetsSaves.claim`).
    struct AgentClaim: Equatable {
        fileprivate let key: String
        fileprivate let id = UUID()
    }

    /// The claims on each file, in the order they were taken: the first one writes.
    private static var agentClaims: [String: [UUID]] = [:]

    /// One wait on a file's claims: woken when a claim is released, when its task is cancelled, or
    /// when its deadline passes (R4f review M5).
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Never>
        let timer: Task<Void, Never>?
    }

    /// Everyone waiting on a file's claims, woken each time one is released.
    private static var agentWaiters: [String: [Waiter]] = [:]

    /// A Sheets screen gave up waiting for a headless edit that didn't finish (a hung engine call).
    struct AgentWriteTimedOut: LocalizedError {
        var errorDescription: String? {
            AppLocalized("Senko is still changing this spreadsheet. Close it and try again in a moment.")
        }
    }

    /// How long a Sheets screen waits for a headless edit before it says so (R4f review M5).
    nonisolated static let agentWriteWait: Duration = .seconds(60)

    /// Claims `url` for a headless edit. Take it in the same main-actor step as the check that no
    /// Sheets screen holds the file, so a screen either opened first or waits for this edit.
    static func claimForAgent(_ url: URL) -> AgentClaim {
        let claim = AgentClaim(key: key(url))
        agentClaims[claim.key, default: []].append(claim.id)
        return claim
    }

    /// Waits until the claims taken before `claim` are released: one headless write at a time.
    /// Throws `CancellationError` at once when its task is cancelled (the caller still releases).
    static func turn(_ claim: AgentClaim) async throws {
        while let first = agentClaims[claim.key]?.first, first != claim.id {
            try Task.checkCancellation()
            await wait(on: claim.key, until: nil)
        }
        try Task.checkCancellation()
    }

    static func release(_ claim: AgentClaim) {
        agentClaims[claim.key]?.removeAll { $0 == claim.id }
        if agentClaims[claim.key]?.isEmpty == true { agentClaims[claim.key] = nil }
        for waiter in agentWaiters.removeValue(forKey: claim.key) ?? [] {
            waiter.timer?.cancel()
            waiter.continuation.resume()
        }
    }

    /// Whether a headless edit holds `url` now.
    static func isClaimedForAgent(_ url: URL) -> Bool { agentClaims[key(url)] != nil }

    #if DEBUG
    /// Test hook: how many headless edits hold or wait for `url`.
    static func agentClaimCount(_ url: URL) -> Int { agentClaims[key(url)]?.count ?? 0 }
    #endif

    /// A Sheets screen's open waits here until no headless edit holds the file, so it reads the
    /// edited bytes and its saves never land over them. Cancel on the opening spinner ends the wait at
    /// once (`CancellationError`); after `timeout` it gives up with `AgentWriteTimedOut`, so a hung
    /// engine call can't hold the file forever.
    static func waitForAgentWrites(_ url: URL, timeout: Duration = agentWriteWait) async throws {
        let key = key(url)
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while agentClaims[key] != nil {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw AgentWriteTimedOut() }
            await wait(on: key, until: deadline)
        }
        try Task.checkCancellation()
    }

    /// One wait on `key`'s claims, ended by a release, the task's cancellation or the deadline.
    private static func wait(on key: String, until deadline: ContinuousClock.Instant?) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                guard !Task.isCancelled else { return continuation.resume() }
                let timer = deadline.map { deadline in
                    Task { @MainActor in
                        try? await Task.sleep(until: deadline, clock: .continuous)
                        if !Task.isCancelled { wake(key, id) }
                    }
                }
                agentWaiters[key, default: []].append(Waiter(id: id, continuation: continuation, timer: timer))
            }
        } onCancel: {
            Task { @MainActor in wake(key, id) }
        }
    }

    private static func wake(_ key: String, _ id: UUID) {
        guard let index = agentWaiters[key]?.firstIndex(where: { $0.id == id }) else { return }
        let waiter = agentWaiters[key]!.remove(at: index)
        if agentWaiters[key]?.isEmpty == true { agentWaiters[key] = nil }
        waiter.timer?.cancel()
        waiter.continuation.resume()
    }

    /// R4f review M6: whether the Sheets screen holding `url` is closing (its last save is running,
    /// or it closed and hasn't let go of the file yet). A headless edit waits for it, as on Android.
    static func isSheetClosing(_ url: URL) -> Bool {
        let key = key(url)
        guard let token = sheets.first(where: { $0.value == key })?.key, let entry = sheetModels[token] else { return false }
        guard let model = entry.model else { return true }
        // Open but held by Ask Senko isn't closing: other senko-sheets calls still reach it.
        return !model.isOpen
    }

    private static var live: [OfficeEditorModel] {
        entries.removeAll { $0.model == nil }
        return entries.compactMap(\.model)
    }

    private static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping.lowercased()
    }
}
