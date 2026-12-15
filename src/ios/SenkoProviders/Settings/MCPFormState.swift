import Foundation
import Combine
#if canImport(UIKit)
import UIKit
#endif

@MainActor final class MCPFormState: ObservableObject {
    @Published var draft: MCPDraft
    @Published private(set) var isAuthorizing = false
    @Published private(set) var isAuthorized = false
    @Published private(set) var errorText: String?
    @Published private(set) var copiedToast = false
    @Published var shareURL: URL?
    private var exportDirectory: URL?
    private var loaded = false
    private var active = true
    private var submitted = false
    private var generation = UUID()
    private var authorization: Task<Void, Never>?
    private var toast: Task<Void, Never>?
    init(server: MCPServerConfig? = nil) { draft = MCPDraft(server: server) }
    var canAuthorize: Bool {
        draft.transport != .stdio && draft.authMode == .oauthStatic && draft.canSave &&
        !draft.oauthClientId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isAuthorizing
    }
    func appear() {
        active = true
        guard !loaded else { return }
        loaded = true
        guard let server = draft.original, server.isHTTP, server.oauth != nil else { return }
        MCPOAuthController.importPendingSecretIfAny(server: server.id)
        draft.oauthClientSecret = MCPOAuthController.clientSecret(server: server.id) ?? ""
        isAuthorized = MCPOAuthController.isAuthorized(server: server.id)
    }
    func save() -> Bool {
        guard active, !submitted, !isAuthorizing, draft.canSave else { return false }
        submitted = true
        draft.save(persist: MCPStore.shared.add, secret: { MCPOAuthController.setClientSecret($0, server: $1) },
                   bridge: { MCPOAuthController.refreshBridgeIfAuthorized(server: $0, oauth: $1) })
        return true
    }
    func authorize() {
        guard active, canAuthorize else { return }
        isAuthorizing = true; errorText = nil
        let snapshot = draft, token = generation
        authorization = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                try await snapshot.authorize(persist: MCPStore.shared.add,
                    secret: { MCPOAuthController.setClientSecret($0, server: $1) },
                    authorize: { try await MCPOAuthController.shared.authorize(server: $0, oauth: $1) })
                guard let self, self.active, self.generation == token, !Task.isCancelled else { return }
                self.isAuthorized = true
            } catch {
                guard let self, self.active, self.generation == token, !Task.isCancelled else { return }
                if !(error is CancellationError) { self.errorText = error.localizedDescription }
            }
            guard let self, self.generation == token else { return }
            self.isAuthorizing = false; self.authorization = nil
        }
    }
    func signOut() {
        guard !isAuthorizing else { return }
        MCPOAuthController.signOut(server: draft.name.trimmingCharacters(in: .whitespaces))
        isAuthorized = false
    }
    func copyJSON() {
        guard active, draft.canSave, let json = MCPStore.shared.exportServerJSON(draft.config()) else { return }
        UIPasteboard.general.string = json
        copiedToast = true
        toast?.cancel()
        toast = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            self?.copiedToast = false
        }
    }
    func shareJSON() {
        guard active, draft.canSave, let json = MCPStore.shared.exportServerJSON(draft.config()) else { return }
        cleanupShare()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("senko-mcp-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            exportDirectory = directory
            let file = directory.appendingPathComponent("service.json")
            try Data(json.utf8).write(to: file, options: .atomic)
            shareURL = file
        } catch {
            cleanupShare()
            errorText = error.localizedDescription
        }
    }
    func cleanupShare() {
        shareURL = nil
        if let directory = exportDirectory { try? FileManager.default.removeItem(at: directory) }
        exportDirectory = nil
    }
    func cancel() {
        active = false; generation = UUID()
        authorization?.cancel(); authorization = nil; isAuthorizing = false
        toast?.cancel(); toast = nil; copiedToast = false
        cleanupShare()
    }
}
