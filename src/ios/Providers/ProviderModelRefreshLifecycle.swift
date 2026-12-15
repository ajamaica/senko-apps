import Foundation

/// Owns in-flight catalog writes. A request may publish only while its provider
/// and fetch configuration still exist and no newer request has taken ownership.
@MainActor
final class ProviderModelRefreshLifecycle {
    enum Reason {
        case manual, daily
        var operation: String { self == .manual ? "refreshModels (MANUAL)" : "autoRefreshModels (DAILY)" }
        var caller: String { self == .manual ? "refreshModels(manual)" : "autoRefreshModels(daily)" }
    }
    enum LogLevel { case info, warning, error }
    typealias Log = (LogLevel, String) -> Void

    private struct Configuration: Equatable {
        let createdAt: Date
        let provider: ProviderType
        let credential: ProviderCredential
        let baseURL: String?
        let appendV1: Bool
        let userAgent: String?

        init(_ instance: ProviderInstance) {
            createdAt = instance.createdAt
            provider = instance.providerType
            credential = instance.credentialType
            baseURL = instance.effectiveCustomBaseURL
            let compatible: Set<ProviderType> = [.openAI, .openAIResponses, .anthropic, .xAI, .kimiCode]
            appendV1 = compatible.contains(provider) && instance.appendV1Suffix
            userAgent = compatible.contains(provider) && instance.supportsCustomUserAgent
                ? instance.effectiveCustomUserAgent : nil
        }
    }
    private final class Request {
        let configuration: Configuration
        init(_ instance: ProviderInstance) { configuration = Configuration(instance) }
    }
    private var requests: [String: Request] = [:]
    private let managedInstanceID: String

    init(managedInstanceID: String) { self.managedInstanceID = managedInstanceID }

    /// Observe every config transition, including deletion followed by re-adding
    /// the same ID, or changing an endpoint away and back before a reply arrives.
    func reconcileInstances(_ instances: [ProviderInstance]) {
        guard !requests.isEmpty else { return }
        var current: [String: Configuration] = [:]
        for instance in instances where current[instance.id] == nil {
            current[instance.id] = Configuration(instance)
        }
        requests = requests.filter { current[$0.key] == $0.value.configuration }
    }

    func refresh(
        _ instance: ProviderInstance,
        reason: Reason,
        currentInstance: () -> ProviderInstance?,
        hasCustomModels: () -> Bool,
        fetch: (ProviderInstance) async throws -> ProviderModelLoader.FetchResult,
        apply: ([LLMModel], String) -> Void,
        log: Log
    ) async throws -> ProviderModelLoader.FetchResult? {
        if reason == .manual && instance.id == managedInstanceID { return nil }
        let prefix = "[ModelList] \(reason.operation): instance=\(instance.label)"
        guard let current = currentInstance(), Configuration(current) == Configuration(instance) else {
            log(.info, "\(prefix) SKIP — provider removed or fetch configuration changed")
            return nil
        }
        if reason == .daily && hasCustomModels() {
            log(.info, "\(prefix) SKIP — user has custom models")
            return nil
        }
        guard !Task.isCancelled else { return nil }
        let request = Request(instance)
        requests[instance.id] = request
        defer {
            if requests[instance.id] === request { requests[instance.id] = nil }
        }
        func isCurrent() -> Bool {
            guard !Task.isCancelled, requests[instance.id] === request,
                  let current = currentInstance() else { return false }
            return Configuration(current) == request.configuration
        }
        log(.info, "\(prefix) starting fetch")
        do {
            let result = try await fetch(instance)
            guard isCurrent() else {
                log(.info, "\(prefix) DISCARD — request cancelled, superseded, or provider changed")
                return nil
            }
            apply(result.models, reason.caller)
            log(.info, "\(prefix) source=\(result.source) count=\(result.models.count)")
            if reason == .manual {
                for warning in result.warnings { log(.warning, "⚠️ \(warning)") }
            }
            return result
        } catch {
            guard isCurrent() else {
                log(.info, "\(prefix) DISCARD — failure belongs to an outdated request")
                return nil
            }
            log(.error, "\(prefix) FAILED — \(error)")
            throw error
        }
    }

    static func dailyInstances(
        _ instances: [ProviderInstance], preferences: UserDefaults,
        now: Date = Date(), calendar: Calendar = .current, log: Log
    ) -> [ProviderInstance] {
        let key = "lastModelsRefreshDate"
        let last = preferences.object(forKey: key) as? Date
        let stamp = last.map { ISO8601DateFormatter().string(from: $0) } ?? "nil"
        if let last, calendar.isDate(last, inSameDayAs: now) {
            log(.info, "[ModelList] refreshAllModelsIfNeeded: SKIP — already refreshed today (lastRefresh=\(stamp))")
            return []
        }
        let enabled = instances.filter(\.isEnabled)
        guard !enabled.isEmpty else {
            log(.info, "[ModelList] refreshAllModelsIfNeeded: SKIP — no enabled instances")
            return []
        }
        log(.info, "[ModelList] refreshAllModelsIfNeeded: FIRE — lastRefresh=\(stamp) instanceCount=\(enabled.count) instances=[\(enabled.map { $0.label }.joined(separator: ","))]")
        preferences.set(now, forKey: key)
        return enabled
    }

    static func migrationInstances(
        _ instances: [ProviderInstance], preferences: UserDefaults,
        isThirdParty: (ProviderInstance) -> Bool, log: Log
    ) -> [ProviderInstance] {
        let key = "voiceModalityMigration.v1.done"
        guard !preferences.bool(forKey: key) else { return [] }
        preferences.set(true, forKey: key)
        let affected = instances.filter {
            $0.isEnabled && ($0.providerType == .openAI || $0.providerType == .openAIResponses) && isThirdParty($0)
        }
        if affected.isEmpty {
            log(.info, "[VoiceMigrate] one-time refresh: no affected third-party OpenAI-compat instances")
        } else {
            log(.info, "[VoiceMigrate] one-time refresh: FIRE for \(affected.count) instance(s): [\(affected.map { $0.label }.joined(separator: ","))]")
        }
        return affected
    }
}
