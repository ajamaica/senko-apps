import Foundation
import os

/// At most two foreground cache refreshes follow each real model request.
@MainActor
final class CacheKeepAliveManager {
    static let shared = CacheKeepAliveManager()

    @MainActor private final class Pending {
        weak var model: AIChatViewModel?
        var sent = 0
        var timer: Timer?
        init(model: AIChatViewModel) { self.model = model }
        deinit { timer?.invalidate() }
    }

    private var sessions: [String: Pending] = [:]
    private let log = Logger(subsystem: "com.usesenko.app", category: "CacheKeepAlive")

    func recordRequest(sessionId: String, vm: AIChatViewModel) {
        cancelKeepAlive(sessionId: sessionId)
        let pending = Pending(model: vm)
        sessions[sessionId] = pending
        schedule(sessionId, pending)
    }

    func cancelKeepAlive(sessionId: String) {
        sessions.removeValue(forKey: sessionId)?.timer?.invalidate()
    }

    private func schedule(_ id: String, _ pending: Pending) {
        guard sessions[id] === pending, pending.sent < 2 else { return }
        pending.timer?.invalidate()
        pending.timer = Timer.scheduledTimer(withTimeInterval: 240, repeats: false) { [weak self, weak pending] _ in
            Task { @MainActor in
                guard let self, let pending, self.sessions[id] === pending else { return }
                pending.timer = nil
                await self.warm(id, pending)
            }
        }
    }

    private func warm(_ id: String, _ pending: Pending) async {
        guard let model = pending.model else { cancelKeepAlive(sessionId: id); return }
        guard pending.sent < 2 else { return }
        if model.isProcessing { schedule(id, pending); return }
        guard !model.enhancedCacheEnabled else { return }
        guard let provider = model.makeAnthropicProviderForWarmup() else { return }
        pending.sent += 1
        do {
            let usage = try await provider.sendWarmupRequest(messages: model.keepAliveHistory,
                systemPrompt: model.keepAliveSystemPrompt, tools: model.keepAliveTools)
            log.info("Cache refresh: \(usage.cacheReadInputTokens ?? 0) cached input tokens, \(usage.cacheCreationInputTokens ?? 0) newly cached tokens")
            // Cancellation or a real request may have replaced this idle period during await.
            guard sessions[id] === pending else { return }
            schedule(id, pending)
        } catch {
            log.error("Cache refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
