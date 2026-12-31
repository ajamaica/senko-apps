import Foundation

/// Whether a link the browser cannot load (a wallet's `alipays://`) may open the app it names.
///
/// Only for the person using the page: a real touch ended on the web view within the last second
/// (`UserTapTracker`), the link takes the main frame, and the browser tool is not working in the tab. The
/// navigation type is no help: the tool's own click (`el.click()`) reports `.linkActivated` too.
enum BrowserOutsideLinkPolicy {
    /// Never handed to the system: what the browser loads itself, the app's own schemes and `file`
    /// (`PreviewNavigationPolicy.ownSchemes`), and schemes that carry their own content or script.
    private static let refused = BrowserUseManager.allowedSchemes
        .union(PreviewNavigationPolicy.ownSchemes)
        .union(["file", "javascript", "data"])

    static func opensApp(scheme: String, isMainFrame: Bool, recentTap: Bool, agentDriving: Bool) -> Bool {
        guard isMainFrame, recentTap, !agentDriving, !scheme.isEmpty else { return false }
        return !refused.contains(scheme.lowercased())
    }
}
