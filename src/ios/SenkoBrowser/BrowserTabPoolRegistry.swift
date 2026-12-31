import UIKit

/// Process-wide view of every tab pool: caps live tabs across all sessions,
/// frees slots by evicting or preempting tabs in other pools, and sheds idle
/// tabs on memory warnings (browser-automation spec §5.9, §11).
@MainActor
final class BrowserTabPoolRegistry {
    static let shared = BrowserTabPoolRegistry()

    /// Live tabs allowed across the process.
    static let globalTabCap = 8

    struct TabSnapshot {
        let sessionId: String
        let tabId: Int
        let url: String
        let title: String
        let isLoading: Bool
        let inUse: Bool
        let lastActivityAgo: Double
    }

    private final class WeakPool {
        weak var pool: BrowserTabPool?
        init(_ pool: BrowserTabPool) { self.pool = pool }
    }

    private var entries: [WeakPool] = []

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        }
        BrowserResourceMonitor.shared.livenessProbe = { [weak self] tabId in
            MainActor.assumeIsolated { self?.liveness(tabId: tabId) }
        }
    }

    // MARK: - Membership

    /// Live pools, dropping the ones that went away.
    private var pools: [BrowserTabPool] {
        entries.removeAll { $0.pool == nil }
        return entries.compactMap(\.pool)
    }

    func register(_ pool: BrowserTabPool) {
        guard !pools.contains(where: { $0 === pool }) else { return }
        entries.append(WeakPool(pool))
    }

    func totalLiveTabs() -> Int {
        pools.reduce(0) { $0 + $1.tabs.count }
    }

    // MARK: - Slots

    /// Whether `pool` may open one more tab. At the cap, the longest-idle tab
    /// not in use in another pool is evicted; failing that, the longest-idle
    /// tab in use elsewhere is preempted. The requesting pool is never a
    /// victim, nor is a tab the person is on (`BrowserTabPool.isPersonOn`).
    func requestSlot(for pool: BrowserTabPool) -> Bool {
        let all = pools
        guard all.reduce(0, { $0 + $1.tabs.count }) >= Self.globalTabCap else { return true }
        let others = all.filter { $0 !== pool }
        func oldest(inUse: Bool) -> (BrowserTabPool, Int)? {
            others.flatMap { p in p.tabs.filter { $0.inUse == inUse && !p.isPersonOn($0) }.map { (p, $0.id, $0.lastUsed) } }
                .min { $0.2 < $1.2 }
                .map { ($0.0, $0.1) }
        }
        if let (victim, id) = oldest(inUse: false) {
            victim.evictIdleTab(id: id)
            return true
        }
        if let (victim, id) = oldest(inUse: true) {
            victim.preemptTab(id: id)
            return true
        }
        return false
    }

    private func memoryWarning() {
        for pool in pools { _ = pool.evictAllIdleForMemoryWarning() }
    }

    // MARK: - Diagnostics

    func allTabSnapshots() -> [TabSnapshot] {
        let now = Date()
        return pools.flatMap { pool in
            let sid = pool.sessionId.map { String($0.prefix(8)) } ?? "unknown"
            return pool.tabs.map { tab in
                TabSnapshot(sessionId: sid, tabId: tab.id, url: String(tab.manager.currentURL.prefix(100)),
                            title: String(tab.manager.pageTitle.prefix(100)), isLoading: tab.manager.isLoading,
                            inUse: tab.inUse, lastActivityAgo: max(now.timeIntervalSince(tab.lastActivity), 0))
            }
        }
    }

    /// Whether the live web view of tab `tabId` has a URL and a title. Tab
    /// ids repeat across pools; a tab in use (the one an action is running
    /// on) is preferred. Nil for an unknown id.
    private func liveness(tabId: Int) -> BrowserResourceMonitor.WebContentLiveness? {
        let matches = pools.flatMap { $0.tabs.filter { $0.id == tabId } }
        guard let tab = matches.first(where: \.inUse) ?? matches.first else { return nil }
        let view = tab.manager.webView
        return BrowserResourceMonitor.WebContentLiveness(hasURL: view.url != nil,
                                                         hasTitle: !(view.title ?? "").isEmpty)
    }
}
