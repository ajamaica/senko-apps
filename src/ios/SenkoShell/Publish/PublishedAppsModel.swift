import Foundation

/// The owner's published apps for Settings: the list from the backend, and pause, resume and
/// delete on a row. Delete goes through the same sheet as everywhere else.
@MainActor
final class PublishedAppsModel: ObservableObject {
    enum State: Equatable {
        case loading
        /// Publishing is switched off, or the backend cannot be reached.
        case unavailable
        /// Nothing published and no plan to publish with.
        case noSubscription
        case loaded(apps: [PublishedApp], limit: Int)
    }

    @Published private(set) var state = State.loading
    /// Rows with an action running.
    @Published private(set) var busy: Set<String> = []
    /// Why the last action on a row failed.
    @Published private(set) var rowError: [String: String] = [:]
    /// False when the plan has ended: the apps are still listed, and can still be paused or deleted.
    @Published private(set) var canPublish = true

    private let environment: PublishTool.Environment

    init(environment: PublishTool.Environment = .tapped(chat: "")) {
        self.environment = environment
    }

    func load() async {
        if case .loaded = state {} else { state = .loading }
        do {
            let list = try await environment.backend.list()
            canPublish = list.canPublish
            // Errors belong to the rows as they were; a fresh list starts clean.
            rowError = rowError.filter { entry in list.apps.contains { $0.id == entry.key } }
            state = list.apps.isEmpty && !list.canPublish ? .noSubscription : .loaded(apps: list.apps, limit: list.limit)
        } catch {
            state = .unavailable
        }
    }

    func pause(_ id: String) async {
        await change(id) { try await self.environment.backend.pause(id) }
    }

    func resume(_ id: String) async {
        await change(id) { try await self.environment.backend.resume(id) }
    }

    func delete(_ id: String) async {
        guard let app = app(id), busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        rowError[id] = nil
        do {
            try await PublishFlow.delete(app, environment: environment)
            replace(id, with: nil)
        } catch let error as PublishError where error.code == "cancelled" {
            // The person closed the sheet: the row stays as it was, with nothing to say.
        } catch {
            rowError[id] = PublishMessages.text(for: error)
        }
    }

    /// Runs one action on a row. The row changes only when the backend says it did, so a failure
    /// leaves it exactly as it was, with the reason under it.
    private func change(_ id: String, _ action: () async throws -> PublishedApp) async {
        guard app(id) != nil, busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        rowError[id] = nil
        do {
            replace(id, with: try await action())
            PublishFlow.noteChange()
        } catch {
            rowError[id] = PublishMessages.text(for: error)
        }
    }

    private func app(_ id: String) -> PublishedApp? {
        guard case .loaded(let apps, _) = state else { return nil }
        return apps.first { $0.id == id }
    }

    private func replace(_ id: String, with updated: PublishedApp?) {
        guard case .loaded(var apps, let limit) = state, let index = apps.firstIndex(where: { $0.id == id }) else { return }
        if let updated { apps[index] = updated } else { apps.remove(at: index) }
        state = .loaded(apps: apps, limit: limit)
    }
}

extension PublishedApp {
    enum Standing: Equatable { case live, paused, pausedPlanEnded, takenDown }

    var standing: Standing {
        switch status {
        case "blocked": return .takenDown
        case "paused": return pausedReason == "plan" ? .pausedPlanEnded : .paused
        default: return .live
        }
    }
}
