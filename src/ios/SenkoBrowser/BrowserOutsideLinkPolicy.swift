import Foundation

/// Whether a link the browser cannot load (a wallet's `alipays://`) may open the app it names.
///
/// Only for the person using the page: a real touch ended on the web view within `tapWindow`
/// (`UserTapTracker`), the link takes the main frame, and the browser tool is not driving the tab. The
/// navigation type is no help: the tool's own click (`el.click()`) reports `.linkActivated` too.
enum BrowserOutsideLinkPolicy {
    /// Longer than a preview's: a checkout asks its server for the payment before it goes to the wallet.
    static let tapWindow: TimeInterval = 5

    /// Never handed to the system: what the browser loads itself, the app's own schemes and `file`
    /// (`PreviewNavigationPolicy.ownSchemes`), and schemes that carry their own content or script.
    private static let refused = BrowserUseManager.allowedSchemes
        .union(PreviewNavigationPolicy.ownSchemes)
        .union(["file", "javascript", "data"])

    static func opensApp(scheme: String, isMainFrame: Bool, recentTap: Bool, agentDriving: Bool) -> Bool {
        guard isMainFrame, recentTap, !agentDriving, !scheme.isEmpty else { return false }
        return !refused.contains(scheme.lowercased())
    }

    /// Whether the browser tool drives a tab: while an action runs on it, and for `grace` seconds after the last one
    /// ended, unless the person has touched the page since. The page can still act on what the tool did, so a touch
    /// from before the end does not count.
    static func agentDriving(running: Bool, lastEnded: Date?, lastTouch: Date?, grace: TimeInterval, now: Date) -> Bool {
        if running { return true }
        guard let lastEnded else { return false }
        if let lastTouch, lastTouch > lastEnded { return false }
        return now.timeIntervalSince(lastEnded) < grace
    }
}

/// The browser tool's actions on one tab. `inUse` cannot stand in for it: it stays set through the grace period.
struct BrowserAgentWork {
    private(set) var running = 0
    private(set) var lastEnded: Date?
    /// Counts the hand-overs, so the end of an action from before one is not counted again.
    private(set) var handOvers = 0

    /// The person took the tab: actions that only waited on it no longer drive it.
    mutating func handOver(at time: Date = Date()) {
        handOvers += 1
        if running > 0 { lastEnded = time }
        running = 0
    }

    mutating func began() { running += 1 }
    mutating func ended(at time: Date = Date()) {
        running = max(running - 1, 0)
        lastEnded = time
    }
}
