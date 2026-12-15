import Foundation

/// The owner's published apps for Home. Home shows what was last known at once, with no network,
/// and this catches up behind it: when Home appears (at most once a minute) and whenever this
/// device publishes, pauses, resumes or deletes an app. A failed refresh keeps what it had; Home
/// never shows loading or an error for this.
@MainActor
final class PublishedAppsHomeStore: ObservableObject {
    static let shared = PublishedAppsHomeStore()

    struct Dependencies {
        var list: () async throws -> [PublishedApp]
        var defaults: UserDefaults
        var now: () -> Date

        @MainActor static var live: Dependencies {
            Dependencies(list: { try await PublishBackend(dependencies: .live).list().apps }, defaults: .standard, now: Date.init)
        }
    }

    static let cacheKey = "publishedAppsHomeV1"
    static let refreshInterval: TimeInterval = 60

    /// Apps that have an address, in the backend's order (newest first).
    @Published private(set) var apps: [PublishedApp]

    private let dependencies: Dependencies
    private var lastAttempt: Date?
    private var running: Task<Void, Never>?
    private var again = false
    /// Changes when the account does, so an answer asked for before is not used.
    private var account = 0
    private var observer: NSObjectProtocol?

    init(dependencies given: Dependencies? = nil) {
        let dependencies = given ?? .live
        self.dependencies = dependencies
        apps = Self.cached(dependencies.defaults)
        observer = NotificationCenter.default.addObserver(forName: PublishFlow.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.refresh(force: true) }
        }
    }

    #if DEBUG
    /// Fixed apps for the debug gallery; never refreshed.
    init(preview apps: [PublishedApp]) {
        dependencies = Dependencies(list: { apps }, defaults: UserDefaults(suiteName: "publishGallery") ?? .standard, now: Date.init)
        self.apps = apps
        lastAttempt = .distantFuture
    }
    #endif

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Asks the backend, unless it was asked less than a minute ago. `force` asks anyway, and a
    /// forced call that arrives while one is running makes it ask once more when it ends: the
    /// answer on its way may have been made before the change.
    func refresh(force: Bool = false) async {
        if let running {
            if force { again = true }
            await running.value
            return
        }
        let now = dependencies.now()
        if !force, let lastAttempt, now.timeIntervalSince(lastAttempt) < Self.refreshInterval { return }
        lastAttempt = now
        let task = Task { [weak self] in
            repeat {
                self?.again = false
                await self?.load()
            } while self?.again == true
        }
        running = task
        await task.value
        running = nil
    }

    /// The session ended or another account took its place. The rows belong to the account that
    /// was there: they leave Home and the device at once, and the next visit asks afresh.
    func accountChanged() {
        account += 1
        lastAttempt = nil
        if !apps.isEmpty { apps = [] }
        Self.save([], dependencies.defaults)
    }

    private func load() async {
        let asker = account
        guard let listed = try? await dependencies.list(), asker == account else { return }
        let shown = listed.filter { !($0.url ?? "").isEmpty }
        if shown != apps { apps = shown }
        Self.save(shown, dependencies.defaults)
    }

    // MARK: What is kept between launches: only what a row shows.

    private static func cached(_ defaults: UserDefaults) -> [PublishedApp] {
        guard let data = defaults.data(forKey: cacheKey),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return rows.compactMap { PublishedApp(json: $0) }.filter { !($0.url ?? "").isEmpty }
    }

    private static func save(_ apps: [PublishedApp], _ defaults: UserDefaults) {
        guard !apps.isEmpty else { return defaults.removeObject(forKey: cacheKey) }
        let rows: [[String: Any]] = apps.map { app in
            var row: [String: Any] = ["id": app.id, "status": app.status]
            row["name"] = app.name
            row["url"] = app.url
            row["paused_reason"] = app.pausedReason
            return row
        }
        defaults.set(try? JSONSerialization.data(withJSONObject: rows), forKey: cacheKey)
    }
}

extension PublishedApp {
    /// The address without its scheme: what a row shows under the name.
    var host: String? {
        guard let url, let parsed = URL(string: url), let host = parsed.host else { return url }
        return host
    }
}
