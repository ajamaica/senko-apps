import Combine
import Foundation

@MainActor final class ProviderSetupSession: ObservableObject {
    struct Services: Sendable {
        var existing: @MainActor @Sendable () -> [ProviderInstance]
        var login: @MainActor @Sendable (ProviderType, String) async throws -> String?
        var token: @MainActor @Sendable (ProviderType, String) -> String?
        var discard: @MainActor @Sendable (String) -> Void
        var save: @MainActor @Sendable (ProviderSetupDraft.Save) -> Void
    }
    struct DeviceLogin: Identifiable { let id: String }
    @Published var draft: ProviderSetupDraft
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    @Published private(set) var authenticatedAt: Date?
    @Published private(set) var maskedToken: String?
    @Published private(set) var added: ProviderInstance?
    @Published var deviceLogin: DeviceLogin?
    private(set) var pendingID = UUID().uuidString
    private let services: Services
    private var job: Task<Void, Never>?
    private var committed = false

    init(connectOpenAI: Bool = false, services: Services) {
        self.services = services
        draft = .init(connectOpenAI: connectOpenAI)
        if connectOpenAI { draft.name = ProviderSetupDraft.defaultName(.openAI, existing: services.existing()) }
    }
    var dirty: Bool { draft.dirty || busy || authenticatedAt != nil || deviceLogin != nil }
    var canSave: Bool {
        !busy && added == nil && draft.prepare(id: pendingID,
            authenticated: authenticatedAt != nil, existing: services.existing()) != nil
    }
    func choose(_ type: ProviderType) { draft.choose(type, existing: services.existing()) }
    func back() { abandon(); draft.back() }
    func save() {
        guard canSave, let plan = draft.prepare(id: pendingID,
            authenticated: authenticatedAt != nil, existing: services.existing()) else { return }
        // Claim the ID before publishing persistence changes or leaving the form.
        committed = true; added = plan.instance
        services.save(plan)
    }
    func acceptApple(_ instance: ProviderInstance) { committed = true; added = instance }
    func signIn() {
        guard !busy, authenticatedAt == nil, added == nil, let type = draft.type,
              draft.credential == .oauth else { return }
        error = nil
        if type == .kimiCode { deviceLogin = .init(id: pendingID); return }
        busy = true
        let id = pendingID
        let effects = services
        job = Task { @MainActor [weak self] in
            do {
                let token = try await effects.login(type, id)
                guard !Task.isCancelled, let self, self.pendingID == id, self.added == nil else {
                    effects.discard(id); return
                }
                self.maskedToken = token; self.authenticatedAt = Date(); self.busy = false; self.job = nil
            } catch {
                guard !Task.isCancelled, let self, self.pendingID == id else { effects.discard(id); return }
                effects.discard(id)
                self.busy = false; self.job = nil
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }
    func deviceCompleted(id: String, success: Bool) {
        if added?.id == id { return }
        guard id == pendingID, added == nil else { services.discard(id); return }
        if success { maskedToken = services.token(.kimiCode, id); authenticatedAt = Date() }
    }
    func abandon() {
        guard added == nil else { return }
        let old = pendingID
        pendingID = UUID().uuidString
        job?.cancel(); job = nil; busy = false; deviceLogin = nil
        authenticatedAt = nil; maskedToken = nil; error = nil
        services.discard(old)
    }
    deinit {
        job?.cancel()
        if !committed {
            let id = pendingID, discard = services.discard
            Task { @MainActor in discard(id) }
        }
    }
}
