import Foundation
import Combine

@MainActor final class MCPListState: ObservableObject {
    enum Presentation: Identifiable {
        /// `review` holds the entry it shows, so what is approved is what was read.
        case add, importJSON, edit(String), tools(String), review(MCPServerConfig)
        var id: String {
            switch self {
            case .add: return "add"
            case .importJSON: return "import"
            case .edit(let id): return "edit:" + id
            case .tools(let id): return "tools:" + id
            case .review(let server): return "review:" + server.id
            }
        }
    }
    @Published var presentation: Presentation?
    private let initialEditServerId: String?
    private let store: MCPStore
    private var consumed = false
    private var pending: Task<Void, Never>?
    init(initialEditServerId: String? = nil, store: MCPStore = .shared) {
        self.initialEditServerId = initialEditServerId
        self.store = store
    }
    func appear() {
        store.load()
        guard !consumed else { return }
        consumed = true
        guard let id = initialEditServerId, store.userServers.contains(where: { $0.id == id }) else { return }
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard let self, !Task.isCancelled, self.presentation == nil,
                  self.store.userServers.contains(where: { $0.id == id }) else { return }
            self.presentation = .edit(id)
        }
    }
    func cancel() { pending?.cancel(); pending = nil }
}

@MainActor final class MCPSessionState: ObservableObject {
    @Published var searchQuery = ""
    @Published private(set) var resolvedSessionId: String?
    private let store: MCPStore
    private let ensureSessionId: (() async -> String)?
    private var pending: [(ids: [String], enabled: Bool)] = []
    private var work: Task<Void, Never>?
    private var generation = UUID()
    private var active = true
    init(sessionId: String?, ensureSessionId: (() async -> String)? = nil, store: MCPStore = .shared) {
        resolvedSessionId = sessionId
        self.ensureSessionId = ensureSessionId
        self.store = store
    }
    var filteredServers: [MCPServerConfig] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.userServers.filter {
            query.isEmpty || $0.id.lowercased().contains(query) || ($0.note ?? "").lowercased().contains(query)
        }
    }
    func isEnabled(_ server: MCPServerConfig) -> Bool {
        guard let id = resolvedSessionId else { return server.enabled }
        return store.isEnabledForSession(server.id, sessionId: id)
    }
    func setOverride(_ server: MCPServerConfig, _ enabled: Bool) { applyToAll([server], enabled: enabled) }
    func applyToAll(_ scope: [MCPServerConfig], enabled: Bool) {
        guard active, !scope.isEmpty else { return }
        pending.append((scope.map(\.id), enabled))
        if let id = resolvedSessionId { flush(to: id); return }
        guard work == nil else { return }
        guard let ensureSessionId else { pending.removeAll(); return }
        let token = generation
        work = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let id = await ensureSessionId()
            guard let self, self.active, self.generation == token, !Task.isCancelled else { return }
            self.resolvedSessionId = id
            self.flush(to: id)
            self.work = nil
        }
    }
    private func flush(to session: String) {
        let valid = Set(store.userServers.map(\.id))
        let writes = pending
        pending.removeAll()
        for item in writes {
            for id in item.ids where valid.contains(id) {
                store.setSessionOverride(serverId: id, sessionId: session, enabled: item.enabled)
            }
        }
    }
    func activate() { active = true }
    func cancel() {
        active = false
        generation = UUID()
        work?.cancel(); work = nil
        pending.removeAll()
    }
}

@MainActor final class MCPToolsState: ObservableObject {
    let serverName: String
    var refreshTools: (String) async throws -> [MCPStore.MCPToolInfo]
    @Published private(set) var tools: [MCPStore.MCPToolInfo] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorText: String?
    private var generation = UUID()
    init(serverName: String, refreshTools: @escaping (String) async throws -> [MCPStore.MCPToolInfo]) {
        self.serverName = serverName; self.refreshTools = refreshTools
    }
    func refresh() async {
        guard !isLoading, !Task.isCancelled else { return }
        let token = UUID(); generation = token
        isLoading = true; errorText = nil
        defer { if generation == token { isLoading = false } }
        do {
            let result = try await refreshTools(serverName)
            guard generation == token, !Task.isCancelled else { return }
            tools = result
        } catch {
            guard generation == token, !Task.isCancelled else { return }
            errorText = error.localizedDescription
        }
    }
    func cancel() { generation = UUID(); isLoading = false }
}
