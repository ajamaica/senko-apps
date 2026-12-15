import Foundation

private let mirrorLog = AppLogger(category: "Mirrors")

/// Mirror selection, speed tests and applying mirrors to the guest config files (§9).
/// One per process: boot, reset and the terminal all go through `shared`.
@MainActor
final class MirrorSpeedTestViewModel: ObservableObject {
    static let shared = MirrorSpeedTestViewModel()

    static let freshInstallKey = "rootfs.freshInstall"
    nonisolated static let requestTimeout: TimeInterval = 8

    /// Selected mirror id per category (persisted as the mirror's base URL).
    @Published var selectedMirrorId: [MirrorCategory: String] = [:]
    @Published var useCustomMirror: [MirrorCategory: Bool] = [:]
    /// Latest results per category, sorted. In memory only.
    @Published var results: [MirrorCategory: [MirrorTestResult]] = [:]
    @Published private(set) var isTesting = false
    @Published private(set) var testProgress: Double = 0
    /// While true, a pick would be replaced by auto-detect's result, so the UI offers none.
    @Published private(set) var isAutoDetecting = false

    private let defaults: UserDefaults
    private let session: URLSession
    private let writer: MirrorConfigWriter
    private var run: Task<Void, Never>?
    private var runID = 0
    /// The `mirror.selected.*` values this object last read or wrote. A config write changes the
    /// key behind it, so a difference means the stored value is newer than `selectedMirrorId`.
    private var storedSelection: [MirrorCategory: String] = [:]

    init(defaults: UserDefaults = .standard, session: URLSession = .shared, writer: MirrorConfigWriter = .live) {
        self.defaults = defaults
        self.session = session
        self.writer = writer
        for category in MirrorCategory.allCases {
            storedSelection[category] = defaults.string(forKey: category.selectedKey)
            selectedMirrorId[category] = Self.selection(from: storedSelection[category], in: category)
            useCustomMirror[category] = defaults.bool(forKey: category.useCustomKey)
        }
    }

    // MARK: Selection

    private static func selection(from stored: String?, in category: MirrorCategory) -> String? {
        guard let stored, let entry = MirrorEntry.find(baseURL: stored), entry.category == category else { return nil }
        return entry.id
    }

    /// Picks up `rootfs-mirror.<category>` config writes. Only a stored value that changed replaces
    /// the selection.
    func refreshStoredSelections() {
        for category in MirrorCategory.allCases { refreshStoredSelection(category) }
    }

    private func refreshStoredSelection(_ category: MirrorCategory) {
        let stored = defaults.string(forKey: category.selectedKey)
        guard stored != storedSelection[category] else { return }
        storedSelection[category] = stored
        selectedMirrorId[category] = Self.selection(from: stored, in: category)
    }

    func selectedMirror(for category: MirrorCategory) -> MirrorEntry? {
        selectedMirrorId[category].flatMap(MirrorEntry.find(id:)).flatMap { $0.category == category ? $0 : nil }
    }

    /// Custom on and a mirror selected.
    func isActive(for category: MirrorCategory) -> Bool {
        useCustomMirror[category] == true && selectedMirror(for: category) != nil
    }

    func fastestResult(for category: MirrorCategory) -> MirrorTestResult? {
        results[category]?.first { $0.latencyMs != nil }
    }

    func hasResults(for category: MirrorCategory) -> Bool {
        results[category]?.isEmpty == false
    }

    /// The speed results when there are any, otherwise the catalog with nothing measured.
    func rows(for category: MirrorCategory) -> [MirrorTestResult] {
        if hasResults(for: category), let results = results[category] { return results }
        return MirrorEntry.mirrors(for: category).map { MirrorTestResult(mirror: $0, latencyMs: nil, error: nil) }
    }

    /// Persists the choice and, when custom is on, applies it at once.
    func selectMirror(_ entry: MirrorEntry) {
        selectedMirrorId[entry.category] = entry.id
        persist(entry.category)
        if isActive(for: entry.category) { apply(entry.category) }
    }

    /// Turning custom on applies the selection; turning it off restores the original file.
    func setUseCustom(_ on: Bool, for category: MirrorCategory) {
        refreshStoredSelection(category)
        useCustomMirror[category] = on
        persist(category)
        if on {
            if isActive(for: category) { apply(category) }
        } else {
            writer.restore(category)
        }
    }

    /// Never removes a selection key: an unknown stored value stays as it was written.
    private func persist(_ category: MirrorCategory) {
        if let entry = selectedMirror(for: category) {
            defaults.set(entry.baseURL, forKey: category.selectedKey)
            storedSelection[category] = entry.baseURL
        }
        defaults.set(useCustomMirror[category] == true, forKey: category.useCustomKey)
    }

    // MARK: Applying

    /// Re-applies every active category; boot and reset restore the bundled files.
    func applyAllActiveMirrors() {
        refreshStoredSelections()
        for category in MirrorCategory.allCases where isActive(for: category) { apply(category) }
    }

    private func apply(_ category: MirrorCategory) {
        guard let entry = selectedMirror(for: category) else { return }
        writer.apply(entry)
    }

    // MARK: Speed tests

    /// Tests one category. Does not change the selection.
    func runTest(for category: MirrorCategory) {
        start(MirrorEntry.mirrors(for: category), testsEverything: false)
    }

    /// Tests every category, then selects the fastest mirror for categories with no selection
    /// (without turning custom on).
    func runAllTests() {
        start(MirrorEntry.allMirrors, testsEverything: true)
    }

    /// After a fresh install (or reset), once: test everything and switch each category whose
    /// fastest mirror is not the official one to that mirror. The flag is gone before the first
    /// request, so nothing may cancel this run: other test requests are ignored until it ends.
    func autoDetectOnceIfNeeded() {
        guard !isAutoDetecting, defaults.bool(forKey: Self.freshInstallKey) else { return }
        defaults.removeObject(forKey: Self.freshInstallKey)
        start(MirrorEntry.allMirrors, testsEverything: true) { [weak self] in
            guard let self else { return }
            for category in MirrorCategory.allCases {
                guard let fastest = fastestResult(for: category)?.mirror, !fastest.isOfficial else { continue }
                selectedMirrorId[category] = fastest.id
                useCustomMirror[category] = true
                persist(category)
                apply(category)
            }
        }
        isAutoDetecting = true
    }

    /// A newer run replaces the current one, and only the current run may end `isTesting`.
    private func start(_ mirrors: [MirrorEntry], testsEverything: Bool, then completion: (() -> Void)? = nil) {
        guard !isAutoDetecting else { return }
        run?.cancel()
        runID &+= 1
        let id = runID
        isTesting = true
        testProgress = 0
        if testsEverything { results = [:] }
        let session = session
        run = Task { [weak self] in
            var collected: [MirrorTestResult] = []
            await withTaskGroup(of: MirrorTestResult.self) { group in
                for mirror in mirrors { group.addTask { await Self.measure(mirror, session: session) } }
                for await result in group {
                    collected.append(result)
                    guard let self, !Task.isCancelled, self.runID == id else { continue }
                    self.testProgress = Double(collected.count) / Double(max(mirrors.count, 1))
                }
            }
            guard let self, !Task.isCancelled, self.runID == id else { return }
            self.publish(collected, selectFastestWhereUnset: testsEverything)
            completion?()
            self.isAutoDetecting = false
            self.isTesting = false
        }
    }

    private func publish(_ collected: [MirrorTestResult], selectFastestWhereUnset: Bool) {
        let tested = Set(collected.map(\.mirror.category))
        for category in MirrorCategory.allCases where tested.contains(category) {
            results[category] = MirrorTestResult.sorted(collected.filter { $0.mirror.category == category })
            guard selectFastestWhereUnset, selectedMirror(for: category) == nil else { continue }
            refreshStoredSelection(category)
            if selectedMirror(for: category) == nil, let fastest = fastestResult(for: category) {
                selectedMirrorId[category] = fastest.mirror.id
                persist(category)
            }
        }
    }

    /// `HEAD` to the test URL; latency is wall time in whole milliseconds.
    nonisolated static func measure(_ mirror: MirrorEntry, session: URLSession) async -> MirrorTestResult {
        guard let url = URL(string: mirror.testURL) else {
            return MirrorTestResult(mirror: mirror, latencyMs: nil, error: AppLocalized("Invalid address"))
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
        request.httpMethod = "HEAD"
        let started = ContinuousClock.now
        do {
            let (_, response) = try await session.data(for: request)
            let elapsed = started.duration(to: .now)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                return MirrorTestResult(mirror: mirror, latencyMs: nil, error: "HTTP \(http.statusCode)")
            }
            let ms = elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000
            return MirrorTestResult(mirror: mirror, latencyMs: Int(clamping: max(0, ms)), error: nil)
        } catch {
            return MirrorTestResult(mirror: mirror, latencyMs: nil, error: SecretRedaction.errorText(error.localizedDescription, cap: 300))
        }
    }
}

/// Writes and restores the guest config files on one serial utility queue. Errors are logged.
struct MirrorConfigWriter: Sendable {
    let write: @Sendable (_ path: String, _ contents: String) throws -> Void
    let restoreFile: @Sendable (_ path: String) throws -> Void
    private static let queue = DispatchQueue(label: "senko.mirrors.apply", qos: .utility)

    func apply(_ entry: MirrorEntry) {
        let path = "/" + entry.category.configPath
        let contents = entry.configContents
        Self.queue.async {
            do { try write(path, contents) } catch {
                mirrorLog.error("Applying \(entry.id) failed: \(error.localizedDescription)")
            }
        }
    }

    func restore(_ category: MirrorCategory) {
        let path = "/" + category.configPath
        Self.queue.async {
            do { try restoreFile(path) } catch {
                mirrorLog.error("Restoring \(path) failed: \(error.localizedDescription)")
            }
        }
    }

    /// Before the first write the original is kept as `<file>.bak`; restoring copies it back and
    /// keeps the backup. Writes are atomic: a partial `.bak` would be trusted from then on. Whether
    /// a backup exists is asked of the name itself, so a link with a missing target still counts.
    static let live = MirrorConfigWriter(
        write: { path, contents in
            try SandboxKernel.shared.withFiles(writing: true) { files in
                let backup = path + ".bak"
                if (try? files.stat(backup, follow: false)) == nil, (try? files.stat(path)) != nil {
                    let original = try Data(contentsOf: files.path(path))
                    try original.write(to: files.path(backup, writing: true), options: .atomic)
                }
                try files.mkdir((path as NSString).deletingLastPathComponent)
                try Data(contents.utf8).write(to: files.path(path, writing: true), options: .atomic)
            }
        },
        restoreFile: { path in
            try SandboxKernel.shared.withFiles(writing: true) { files in
                let backup = path + ".bak"
                guard (try? files.stat(backup, follow: false)) != nil else { return }
                let original = try Data(contentsOf: files.path(backup))
                try original.write(to: files.path(path, writing: true), options: .atomic)
            }
        })
}
