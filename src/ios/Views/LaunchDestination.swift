import Foundation

/// Where the app opens on launch. Explicit intent comes first — a deep
/// link, this window's restored chat, a tapped notification — then anything
/// already in flight (a notification just handled, a Home Screen quick
/// action, a share), then crash-loop recovery, and only then the Launch
/// Session setting.
enum LaunchDestination: Equatable {
    /// A deep link's chat (clear the link once opened).
    case deepLink(String)
    /// Opened without animation: a restored window, a notification, or the setting.
    case open(String)
    /// A new chat, without animation.
    case newChat
    /// A cold-launch share: a new chat it is aimed at.
    case newChatForShare
    /// The last two launches crashed: stay on the list and clear the flag.
    case recoverFromCrashLoop
    /// Something else is opening a chat, or the setting is Home.
    case stay

    struct Signals {
        /// A deep link's chat, when this window receives navigation.
        var deepLinkTarget: String?
        /// This window's restored chat when it still exists (or is a draft),
        /// with multiple windows supported and no crash loop.
        var windowTarget: String?
        var notificationHandledRecently = false
        var quickActionPending = false
        var shareAlreadyHandled = false
        var hasPendingShare = false
        var crashLoop = false
        /// 0 Auto, 1 Last Session, 2 New Chat, 3 Home; anything else acts as Auto.
        var launchScreen = 3
        /// The newest chat, when there is one.
        var latest: (id: String, updatedAt: Date)?
        var isWideLayout = false
        var now = Date()
    }

    /// Auto opens a new chat after this long away, else the latest chat on a
    /// wide layout, else stays.
    static let autoNewChatAfter: TimeInterval = 15 * 60

    /// `takeNotification` is asked only when nothing before it applies; it consumes the tap.
    static func resolve(_ s: Signals, takeNotification: () -> String?) -> LaunchDestination {
        if let target = s.deepLinkTarget { return .deepLink(target) }
        if let target = s.windowTarget { return .open(target) }
        if let target = takeNotification() { return .open(target) }
        if s.notificationHandledRecently || s.quickActionPending || s.shareAlreadyHandled { return .stay }
        if s.hasPendingShare { return .newChatForShare }
        if s.crashLoop { return .recoverFromCrashLoop }
        switch s.launchScreen {
        case 1: return s.latest.map { .open($0.id) } ?? .stay
        case 2: return .newChat
        case 3: return .stay
        default:
            guard let latest = s.latest else { return .stay }
            if s.now.timeIntervalSince(latest.updatedAt) > autoNewChatAfter { return .newChat }
            return s.isWideLayout ? .open(latest.id) : .stay
        }
    }

}
