import AppIntents
import Foundation
import WidgetKit

/// Compiled into BOTH the main app and the AgentWidget extension. The widget
/// renders `Button(intent:)` with these types and the configuration UI queries
/// the entities; `perform()` for the open/stop intents runs in the app process
/// (`openAppWhenRun` / `LiveActivityIntent`), where `SenkoWidgetAppBridge`
/// installs the handler that reaches app-only types.

/// Title-only projection of recent, unlocked conversations so people can pick
/// one in the widget's configuration. Written by the app from the same lock-aware
/// projection Spotlight uses; empty while App Lock is on.
struct SenkoWidgetSessionItem: Codable, Equatable {
    let id: String
    let title: String
}

enum SenkoWidgetSessionStore {
    static let limit = 30
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.usesenko.app") }
    private static let sessionsKey = "widgetSessionsV1"
    private static let runningKey = "widgetRunningSessionsV1"

    static var sessions: [SenkoWidgetSessionItem] {
        defaults?.data(forKey: sessionsKey).flatMap { try? JSONDecoder().decode([SenkoWidgetSessionItem].self, from: $0) } ?? []
    }
    static var running: Set<String> { Set(defaults?.stringArray(forKey: runningKey) ?? []) }

    static func sync(_ items: [SenkoWidgetSessionItem]) {
        guard let data = try? JSONEncoder().encode(Array(items.prefix(limit))),
              defaults?.data(forKey: sessionsKey) != data else { return }
        defaults?.set(data, forKey: sessionsKey)
        WidgetCenter.shared.reloadTimelines(ofKind: SenkoWidgetStore.kind)
    }

    static func syncRunning(_ ids: Set<String>) {
        let sorted = ids.sorted()
        guard defaults?.stringArray(forKey: runningKey) != sorted else { return }
        defaults?.set(sorted, forKey: runningKey)
        WidgetCenter.shared.reloadTimelines(ofKind: SenkoWidgetStore.kind)
    }
}

// MARK: - Entities

struct SenkoWidgetSessionEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Conversation")
    static var defaultQuery = SenkoWidgetSessionQuery()
    let id: String
    let title: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(_ item: SenkoWidgetSessionItem) {
        id = item.id
        title = item.title
    }
}

struct SenkoWidgetSessionQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoWidgetSessionEntity] {
        let items = SenkoWidgetSessionStore.sessions
        return identifiers.compactMap { id in items.first { $0.id == id }.map(SenkoWidgetSessionEntity.init) }
    }
    func suggestedEntities() async throws -> [SenkoWidgetSessionEntity] {
        SenkoWidgetSessionStore.sessions.map(SenkoWidgetSessionEntity.init)
    }
    func entities(matching string: String) async throws -> [SenkoWidgetSessionEntity] {
        SenkoWidgetSessionStore.sessions.filter { $0.title.localizedStandardContains(string) }.map(SenkoWidgetSessionEntity.init)
    }
}

struct SenkoWidgetTaskEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task")
    static var defaultQuery = SenkoWidgetTaskQuery()
    let id: String
    let title: String
    let icon: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", image: .init(systemName: icon))
    }
    init(_ task: SenkoHomeTask) {
        id = task.id
        title = task.title
        icon = task.icon
    }
}

struct SenkoWidgetTaskQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoWidgetTaskEntity] {
        identifiers.compactMap { id in SenkoHomeTask.available.first { $0.id == id }.map(SenkoWidgetTaskEntity.init) }
    }
    func suggestedEntities() async throws -> [SenkoWidgetTaskEntity] {
        SenkoHomeTask.available.map(SenkoWidgetTaskEntity.init)
    }
}

// MARK: - Configuration

struct SenkoWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Senko"
    static var description = IntentDescription("Follow a conversation and choose which tasks to show.")

    @Parameter(title: "Conversation", description: "Shows its status with buttons to open or stop it.")
    var session: SenkoWidgetSessionEntity?

    @Parameter(title: "Tasks", description: "Up to four. Leave empty to use the tasks pinned in Senko Home.")
    var tasks: [SenkoWidgetTaskEntity]?
}

// MARK: - Actions

enum SenkoWidgetRoute: Equatable, Sendable {
    case newChat
    case voiceChat
    case task(String)
    case session(String)
    case stop(String)

    var encoded: String {
        switch self {
        case .newChat: "new_chat"
        case .voiceChat: "voice_chat"
        case .task(let id): "task:\(id)"
        case .session(let id): "session:\(id)"
        case .stop(let id): "stop:\(id)"
        }
    }

    init?(encoded: String) {
        let parts = encoded.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count == 2 ? parts[1] : nil) {
        case ("new_chat", nil): self = .newChat
        case ("voice_chat", nil): self = .voiceChat
        case ("task", let id?): self = .task(id)
        case ("session", let id?): self = .session(id)
        case ("stop", let id?): self = .stop(id)
        default: return nil
        }
    }
}

/// Holds routes that arrive before the app installs its handler (cold launch).
@MainActor
enum SenkoWidgetActionBridge {
    private static var pending: [SenkoWidgetRoute] = []
    static var handler: (@MainActor (SenkoWidgetRoute) -> Void)? {
        didSet {
            guard let handler else { return }
            let queued = pending
            pending = []
            queued.forEach(handler)
        }
    }
    static func dispatch(_ route: SenkoWidgetRoute) {
        if let handler { handler(route) } else { pending.append(route) }
    }
}

/// Opens Senko at a new chat, voice chat, task draft, or conversation.
struct OpenSenkoWidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Senko Widget Action"
    static var isDiscoverable = false
    static var openAppWhenRun = true

    @Parameter(title: "Destination")
    var destination: String

    init() {}
    init(_ route: SenkoWidgetRoute) { destination = route.encoded }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let route = SenkoWidgetRoute(encoded: destination) { SenkoWidgetActionBridge.dispatch(route) }
        return .result()
    }
}

/// Stops a conversation's running task from the widget without opening Senko.
/// `LiveActivityIntent` makes the system run `perform()` in the app process,
/// where the run lives.
struct StopSenkoWidgetTaskIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Senko Widget Task"
    static var isDiscoverable = false
    static var openAppWhenRun = false

    @Parameter(title: "Conversation ID")
    var sessionID: String

    init() {}
    init(sessionID: String) { self.sessionID = sessionID }

    @MainActor
    func perform() async throws -> some IntentResult {
        SenkoWidgetActionBridge.dispatch(.stop(sessionID))
        return .result()
    }
}

/// A key only Senko and its widgets know, kept in the App Group. The voice
/// widget's `senko://action/voice_chat` link carries it; the same link from
/// another app does not, so it opens a plain new chat instead of turning the
/// microphone on. Made once, by whichever side needs it first, and never
/// changed, so a widget already placed keeps working.
enum SenkoWidgetLinkKey {
    private static let defaultsKey = "widget.linkKey"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.usesenko.app") }

    static var value: String? {
        guard let defaults else { return nil }
        if let stored = defaults.string(forKey: defaultsKey), stored.count >= 32 { return stored }
        let made = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(made, forKey: defaultsKey)
        return made
    }

    /// The voice widget's link.
    static func voiceChatURL() -> URL {
        var components = URLComponents(string: "senko://action/voice_chat")!
        if let value { components.queryItems = [URLQueryItem(name: "key", value: value)] }
        return components.url!
    }

    static func admits(_ given: String?) -> Bool {
        guard let given, !given.isEmpty, let value else { return false }
        return given == value
    }
}
