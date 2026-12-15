import Foundation

/// One refresh operation per instance. The operation persists before returning;
/// each caller can then resolve a failure against freshly loaded credentials.
@MainActor
final class OAuthRefreshSingleFlight<Token: Sendable> {
    private var pending: [String: Task<Token, Error>] = [:]
    init() {}
    func run(instanceId: String, perform: @escaping () async throws -> Token) async throws -> Token {
        if let winner = pending[instanceId] { return try await winner.value }
        let winner = Task { try await perform() }
        pending[instanceId] = winner
        defer { pending.removeValue(forKey: instanceId) }
        return try await winner.value
    }
}
