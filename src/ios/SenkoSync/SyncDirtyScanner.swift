import Foundation

private let scannerLogger = AppLogger(category: "iCloud")

/// Catches file changes that bypass the stores (icloud-sync spec §7.3): skill
/// folders, the provider and env config files, the MCP file and the memory
/// files. Every 180 s it compares modification times with the baselines it
/// saw earlier in this process and marks what moved forward.
///
/// Baselines are per process, so a change made while the app was closed is
/// not detected (the MCP file excepted: it is rescanned on first sighting).
final class SyncDirtyScanner: @unchecked Sendable {
    static let shared = SyncDirtyScanner()

    nonisolated static let interval: TimeInterval = 180
    nonisolated static let dailyWindowDays = 30

    struct Environment: @unchecked Sendable {
        var skillsDirectory: URL
        var memoryDirectory: URL
        var providerConfigURL: URL
        var envVarsURL: URL
        var mcpFileURL: URL
        var isExcludedDirectory: (String) -> Bool
        var now: () -> Date
        var mark: (_ type: String, _ id: String) async -> Void
        /// Skill ids the store knows.
        var knownSkillIds: () async -> Set<String>
        var reconcileOrphanSkill: (String) async -> Void
        var scanMCP: () async -> Void

        static func live() -> Environment {
            let chat = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
                .appendingPathComponent("SenkoChat", isDirectory: true)
            return Environment(
                skillsDirectory: AIChatViewModel.senkoSkillsPersistentDir,
                memoryDirectory: AIChatViewModel.senkoMemoryPersistentDir,
                providerConfigURL: chat.appendingPathComponent("provider-config.json"),
                envVarsURL: chat.appendingPathComponent("env-vars.json"),
                mcpFileURL: MCPStore.syncFileURL,
                isExcludedDirectory: { SkillStore.isExcludedDir($0) },
                now: Date.init,
                mark: { type, id in await ChatStore.shared.markDirty(recordType: type, recordId: id) },
                knownSkillIds: { await MainActor.run { Set(SkillStore.shared.skills.map(\.id)) } },
                reconcileOrphanSkill: { id in await MainActor.run { _ = SkillStore.shared.reconcileOrphanSkill(id: id) } },
                scanMCP: { await MainActor.run { MCPStore.shared.scanExternalChanges() } })
        }
    }

    private let env: Environment
    private let lock = NSLock()
    private var scanning = false
    private var started = false
    private var timer: DispatchSourceTimer?
    /// Baselines by key: `skill:<id>`, `config:<type>`, `mcp`, `memory:<id>`.
    private var baselines: [String: Date] = [:]

    init(environment: Environment = .live()) {
        env = environment
    }

    /// Scans now, then every 180 s. Idempotent.
    func start() {
        let first = lock.withLock { () -> Bool in
            guard !started else { return false }
            started = true
            return true
        }
        guard first else { return }
        Task.detached(priority: .utility) { [weak self] in await self?.scanOnce() }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + Self.interval, repeating: Self.interval)
        timer.setEventHandler { [weak self] in
            Task.detached(priority: .utility) { await self?.scanOnce() }
        }
        timer.resume()
        lock.withLock { self.timer = timer }
    }

    func stop() {
        lock.withLock {
            timer?.cancel()
            timer = nil
            started = false
        }
    }

    /// One scan; skipped when another is still running. Returns whether it ran.
    @discardableResult
    func scanOnce() async -> Bool {
        let claimed = lock.withLock { () -> Bool in
            guard !scanning else { return false }
            scanning = true
            return true
        }
        guard claimed else { return false }
        defer { lock.withLock { scanning = false } }
        await scanSkills()
        await scanConfigFiles()
        await scanMemory()
        return true
    }

    // MARK: - Baselines

    /// First sighting records a baseline and returns false; a later, newer
    /// mtime moves the baseline and returns true; an older one just moves
    /// the baseline back.
    private func advanced(_ key: String, to mtime: Date) -> Bool {
        lock.withLock {
            guard let previous = baselines[key] else {
                baselines[key] = mtime
                return false
            }
            baselines[key] = mtime
            return mtime > previous
        }
    }

    private func forget(prefix: String, keeping: Set<String>) {
        lock.withLock {
            for key in baselines.keys where key.hasPrefix(prefix) && !keeping.contains(key) {
                baselines[key] = nil
            }
        }
    }

    private static func mtime(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: - Skills

    private func scanSkills() async {
        let fm = FileManager.default
        // Hidden folders (e.g. `.backup`) are never skills.
        guard let entries = try? fm.contentsOfDirectory(at: env.skillsDirectory, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles]) else {
            return
        }
        let known = await env.knownSkillIds()
        var seen: Set<String> = []
        for dir in entries where (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            guard fm.fileExists(atPath: dir.appendingPathComponent("SKILL.md").path) else { continue }
            let id = dir.lastPathComponent
            if !known.contains(id) { await env.reconcileOrphanSkill(id) }
            guard let newest = newestFileMtime(in: dir) else { continue }
            let key = "skill:\(id)"
            seen.insert(key)
            if advanced(key, to: newest) { await env.mark("Skill", id) }
        }
        forget(prefix: "skill:", keeping: seen)
    }

    /// Newest mtime of the regular, non-hidden files under `dir`, skipping
    /// the skill store's excluded folders.
    private func newestFileMtime(in dir: URL) -> Date? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { return nil }
        var newest: Date?
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isDirectory == true {
                if env.isExcludedDirectory(url.lastPathComponent) { walker.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, let date = values.contentModificationDate else { continue }
            if newest.map({ date > $0 }) ?? true { newest = date }
        }
        return newest
    }

    // MARK: - Config files

    private func scanConfigFiles() async {
        for (url, type, id) in [(env.providerConfigURL, "ProviderConfig", "provider-config"),
                                (env.envVarsURL, "EnvVar", "env-vars")] {
            guard let date = Self.mtime(url) else { continue }
            if advanced("config:\(type)", to: date) { await env.mark(type, id) }
        }
        if let date = Self.mtime(env.mcpFileURL) {
            let firstSighting = lock.withLock { baselines["mcp"] == nil }
            if advanced("mcp", to: date) || firstSighting { await env.scanMCP() }
        }
    }

    // MARK: - Memory

    private func scanMemory() async {
        let global = env.memoryDirectory.appendingPathComponent("GLOBAL.md")
        if let date = Self.mtime(global), advanced("memory:memory-global", to: date) {
            await env.mark("MemoryGlobalV2", "memory-global")
        }
        for date in Self.recentDailyKeys(now: env.now()) {
            let url = env.memoryDirectory.appendingPathComponent("\(date).md")
            guard let mtime = Self.mtime(url) else { continue }
            if advanced("memory:\(date)", to: mtime) { await env.mark("MemoryDailyV2", date) }
        }
    }

    /// `yyyy-MM-dd` for today and the 30 days before it (local calendar).
    static func recentDailyKeys(now: Date, days: Int = dailyWindowDays) -> [String] {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let calendar = Calendar.current
        return (0...days).compactMap { offset in
            calendar.date(byAdding: .day, value: -offset, to: now).map { formatter.string(from: $0) }
        }
    }
}
