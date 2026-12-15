import Foundation

// Per-tab serialisation and per-session tab persistence for the tab pool
// (browser-automation spec §5.4 step 7, §5.8).

// MARK: - Serial gate

/// One waiter's place in a tab's queue. `release` is idempotent and may come
/// before or after anyone starts waiting on it.
final class BrowserSerialLink: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private var waiters: [() -> Void] = []

    var isReleased: Bool {
        lock.lock(); defer { lock.unlock() }
        return released
    }

    func release() {
        lock.lock()
        guard !released else { lock.unlock(); return }
        released = true
        let run = waiters
        waiters = []
        lock.unlock()
        run.forEach { $0() }
    }

    /// Runs `body` once this link is released (at once if it already is).
    func whenReleased(_ body: @escaping () -> Void) {
        lock.lock()
        if released { lock.unlock(); body(); return }
        waiters.append(body)
        lock.unlock()
    }
}

/// FIFO queues, one per tab id. A caller links behind the current tail and
/// waits for it with a wall-clock limit.
@MainActor
final class BrowserSerialGate {
    private var tails: [Int: BrowserSerialLink] = [:]

    enum Entry {
        /// The slot is held; release `link` when the action ends.
        case acquired(BrowserSerialLink)
        /// The predecessor did not finish in time.
        case timedOut
    }

    /// Waits up to `seconds` for the actions ahead on `tabId`.
    ///
    /// On timeout the caller does not run. Its link is released only when its
    /// predecessor releases, so later callers stay behind the stuck action
    /// instead of running beside it.
    func enter(_ tabId: Int, waitingUpTo seconds: TimeInterval) async -> Entry {
        let link = BrowserSerialLink()
        let previous = tails[tabId]
        tails[tabId] = link
        guard let previous, !previous.isReleased else { return .acquired(link) }
        let box = BrowserOnce<Bool>()
        let ready = (try? await box.wait { box in
            previous.whenReleased { box.finish(.success(true)) }
            BrowserClock.after(seconds) { box.finish(.success(false)) }
        }) ?? false
        if ready { return .acquired(link) }
        previous.whenReleased { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.release(link, tabId: tabId) } }
        }
        return .timedOut
    }

    /// Ends a slot. The tab's queue entry goes away when this was the tail.
    func release(_ link: BrowserSerialLink, tabId: Int) {
        link.release()
        if tails[tabId] === link { tails[tabId] = nil }
    }
}

// MARK: - Persistence

/// What a session remembers about its tabs.
struct BrowserTabState: Codable, Equatable {
    /// Tab id (decimal string) → URL.
    var tabURLs: [String: String]
    var selectedTabId: Int
    var sessionViewportWidth: Int?
    var sessionViewportHeight: Int?
}

enum BrowserTabStore {
    /// `Application Support/SenkoChat/browser_tabs/<sessionId>.json`; nil for
    /// an id that is not a plain file name.
    static func fileURL(for sessionId: String) -> URL? {
        guard !sessionId.isEmpty, sessionId.count <= 200, !sessionId.contains("/"), !sessionId.contains("\\"),
              !sessionId.contains("\0"), sessionId != ".", sessionId != "..", !sessionId.hasPrefix(".") else { return nil }
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return support.appendingPathComponent("SenkoChat/browser_tabs", isDirectory: true)
            .appendingPathComponent("\(sessionId).json", isDirectory: false)
    }

    static func load(_ sessionId: String) -> BrowserTabState? {
        guard let url = fileURL(for: sessionId), let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(BrowserTabState.self, from: data)
        } catch {
            AppLogger(category: "BrowserTabs").warning("Ignoring unreadable tab state for a session: \(error.localizedDescription)")
            return nil
        }
    }

    /// Writes atomically; an empty state (no URLs, no override) deletes the
    /// file instead.
    static func save(_ state: BrowserTabState, for sessionId: String) {
        guard let url = fileURL(for: sessionId) else { return }
        if state.tabURLs.isEmpty, state.sessionViewportWidth == nil, state.sessionViewportHeight == nil {
            try? FileManager.default.removeItem(at: url)
            return
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: url, options: .atomic)
        } catch {
            AppLogger(category: "BrowserTabs").warning("Could not save tab state: \(error.localizedDescription)")
        }
    }

    static func delete(_ sessionId: String) {
        guard let url = fileURL(for: sessionId) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
