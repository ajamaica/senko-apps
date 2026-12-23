import UIKit

enum LaunchWindowDecision: Equatable { case keep, adopt, dismiss }

/// What the launch sweep needs to know about one scene session.
struct LaunchSession: Equatable {
    var id: String
    /// A normal app window, not an external display or CarPlay scene.
    var isAppWindow: Bool
    var isConnected: Bool
}

/// Decides what each window does at launch, so a full close does not bring back every old window.
///
/// The first window restored from an earlier run becomes the main window; later ones close.
/// A window created during this run always stays. Decisions are remembered per window so a
/// remount (`.id(language)`) never turns a kept or adopted window into a dismissed one.
struct LaunchWindowPolicy {
    var mainClaimed = false
    private var swept = false
    private var decisions: [UUID: LaunchWindowDecision] = [:]

    mutating func decide(route: SenkoWindowRoute?, supportsMultipleWindows: Bool) -> LaunchWindowDecision {
        guard supportsMultipleWindows else { return .keep }
        guard let route else {
            mainClaimed = true
            return .keep
        }
        if route.launchId == SenkoWindowRoute.currentLaunch { return .keep }
        if let made = decisions[route.id] { return made }
        let decision: LaunchWindowDecision = mainClaimed ? .dismiss : .adopt
        mainClaimed = true
        decisions[route.id] = decision
        return decision
    }

    /// The restored windows that never connected (on iPad, those in other spaces), so they can't
    /// close themselves. Answers once per run, at launch: later, a window with no scene may be one
    /// this run just made. Connected windows stay, and with none connected nothing closes.
    mutating func sessionsToClose(_ sessions: [LaunchSession], supportsMultipleWindows: Bool) -> [String] {
        guard supportsMultipleWindows, !swept else { return [] }
        swept = true
        let windows = sessions.filter(\.isAppWindow)
        guard windows.contains(where: \.isConnected) else { return [] }
        return windows.filter { !$0.isConnected }.map(\.id)
    }

    /// iPad and Mac only: Info.plist turns multiple scenes on, so `supportsMultipleScenes` is also
    /// true on iPhone and the fold, which show one window.
    static func supportsMultipleWindows(idiom: UIUserInterfaceIdiom, scenesEnabled: Bool) -> Bool {
        (idiom == .pad || idiom == .mac) && scenesEnabled
    }

    /// Last check before a window is dismissed: with no other kept window it adopts instead, so the app never ends up with none.
    func finalize(_ decision: LaunchWindowDecision, keptWindowExists: Bool) -> LaunchWindowDecision {
        decision == .dismiss && !keptWindowExists ? .adopt : decision
    }

    /// The route a window shows. Where one window is all there is, a chat-only route (saved while the
    /// phone still offered "Open in new window") becomes a plain main window, so Home stays reachable.
    static func shown(_ route: SenkoWindowRoute?, supportsMultipleWindows: Bool) -> SenkoWindowRoute? {
        guard let route, !supportsMultipleWindows, route.chatOnly == true else { return route }
        return adopted(route)
    }

    /// The restored window as a plain main window: Launch Session chooses what shows.
    static func adopted(_ route: SenkoWindowRoute) -> SenkoWindowRoute {
        SenkoWindowRoute(id: route.id, sessionId: nil, chatOnly: nil)
    }
}
