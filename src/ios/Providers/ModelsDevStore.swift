import Foundation

private let catalogLog = AppLogger(category: "ModelsDevAPI")

/// The lock serializes cold loading, cache publication, and refresh ownership.
/// Network requests and downloaded-file writes run outside it; catalogs are immutable.
final class ModelsDevStore: @unchecked Sendable {
    struct DiskEntry: Sendable {
        let data: Data
        let modified: Date
    }
    typealias Scheduler = @Sendable (@escaping @Sendable () async -> Void) -> Void
    private let lock = NSLock()
    private var cached: (catalog: ModelsDevCatalog, date: Date)?
    private var refreshing = false
    private let ttl: TimeInterval
    private let clock: @Sendable () -> Date
    private let disk: @Sendable () -> DiskEntry?
    private let bundle: @Sendable () -> Data?
    private let fetch: @Sendable () async throws -> Data?
    private let save: @Sendable (Data) -> Void
    private let schedule: Scheduler

    init(ttl: TimeInterval = 48 * 3600, clock: @escaping @Sendable () -> Date = { Date() },
         disk: @escaping @Sendable () -> DiskEntry?, bundle: @escaping @Sendable () -> Data?,
         fetch: @escaping @Sendable () async throws -> Data?, save: @escaping @Sendable (Data) -> Void,
         schedule: @escaping Scheduler = { work in Task.detached(priority: .utility) { await work() } }) {
        self.ttl = ttl; self.clock = clock; self.disk = disk; self.bundle = bundle
        self.fetch = fetch; self.save = save; self.schedule = schedule
    }

    func catalog() -> ModelsDevCatalog? {
        let decision: (ModelsDevCatalog?, Bool) = locked {
            let now = clock()
            var needsRefresh = false
            if cached == nil {
                if let entry = disk(), let catalog = decode(entry.data) {
                    cached = (catalog, entry.modified)
                } else if let data = bundle(), let catalog = decode(data) {
                    cached = (catalog, now)
                    needsRefresh = true
                }
            }
            if let current = cached, now.timeIntervalSince(current.date) >= ttl { needsRefresh = true }
            let start = needsRefresh && !refreshing
            if start { refreshing = true }
            return (cached?.catalog, start)
        }
        if decision.1 { schedule { await self.refresh() } }
        return decision.0
    }

    private func refresh() async {
        defer { locked { refreshing = false } }
        do {
            guard let data = try await fetch(), let catalog = decode(data) else { return }
            locked { cached = (catalog, clock()) }
            // Keep refresh ownership through the disk write so a later refresh
            // cannot publish a newer file and then have this one overwrite it.
            save(data)
        } catch {
            catalogLog.error("Failed to fetch models.dev: \(error.localizedDescription)")
        }
    }

    private func decode(_ data: Data) -> ModelsDevCatalog? {
        do { return try ModelsDevCatalog(data: data) }
        catch {
            catalogLog.error("Failed to parse models.dev JSON (\(data.count) bytes): \(error)")
            return nil
        }
    }
    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    static func live() -> ModelsDevStore {
        let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("com.usesenko.app.models-dev-cache/api.json")
        return ModelsDevStore(disk: {
            guard let data = try? Data(contentsOf: cacheURL),
                  let attributes = try? FileManager.default.attributesOfItem(atPath: cacheURL.path),
                  let modified = attributes[.modificationDate] as? Date else { return nil }
            return DiskEntry(data: data, modified: modified)
        }, bundle: {
            if let xzURL = Bundle.main.url(forResource: "models-dev-api.json", withExtension: "xz"),
               let compressed = try? Data(contentsOf: xzURL),
               let data = try? (compressed as NSData).decompressed(using: .lzma) as Data {
                return data
            }
            guard let url = Bundle.main.url(forResource: "models-dev-api", withExtension: "json"),
                  let data = try? Data(contentsOf: url) else {
                catalogLog.error("Bundled models-dev-api.json is missing or unreadable")
                return nil
            }
            return data
        }, fetch: {
            var request = URLRequest(url: URL(string: "https://models.dev/api.json")!)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                catalogLog.error("models.dev HTTP error: \((response as? HTTPURLResponse)?.statusCode ?? -1)")
                return nil
            }
            return data
        }, save: { data in
            try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheURL, options: .atomic)
        })
    }
}
