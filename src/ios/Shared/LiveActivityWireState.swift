#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation

struct LiveSessionSnapshot: Codable, Hashable {
    var sessionId: String
    var title: String
    var toolIcon: String
    var toolStatus: String
    var loopIteration: Int
    var isCompleted: Bool = false
    var lastMessage: String = ""
}

struct AgentActivityAttributes {
    var startDate: Date

    struct ContentState: Codable, Hashable {
        var activeSessionCount: Int
        var sessions: [LiveSessionSnapshot]
        var carouselIndex: Int
        var soulName: String
        var latestToolIcon: String = ""
        var minimalShowsTool: Bool = false
        var allCompleted: Bool = false
        var isAudioPlaying: Bool = false
        var isAudioLoaded: Bool = false
        var audioTitle: String = ""
        var finishedAt: Date? = nil
        var privacyMode: Bool = false
    }
}

#if !targetEnvironment(macCatalyst)
extension AgentActivityAttributes: ActivityAttributes {}
#endif

extension LiveSessionSnapshot {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = (try? values.decode(String.self, forKey: .sessionId)) ?? ""
        title = (try? values.decode(String.self, forKey: .title)) ?? ""
        toolIcon = (try? values.decode(String.self, forKey: .toolIcon)) ?? ""
        toolStatus = (try? values.decode(String.self, forKey: .toolStatus)) ?? ""
        loopIteration = (try? values.decode(Int.self, forKey: .loopIteration)) ?? 0
        isCompleted = (try? values.decode(Bool.self, forKey: .isCompleted)) ?? false
        lastMessage = (try? values.decode(String.self, forKey: .lastMessage)) ?? ""
    }
}

private struct ReadableSessionEntry: Decodable {
    let snapshot: LiveSessionSnapshot?
    init(from decoder: Decoder) throws { snapshot = try? LiveSessionSnapshot(from: decoder) }
}

@available(iOS 16.2, *)
extension AgentActivityAttributes.ContentState {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        activeSessionCount = (try? values.decode(Int.self, forKey: .activeSessionCount)) ?? 0
        // One unreadable entry (null, a string) is skipped; the rest of the carousel is kept.
        sessions = ((try? values.decode([ReadableSessionEntry].self, forKey: .sessions)) ?? []).compactMap(\.snapshot)
        carouselIndex = (try? values.decode(Int.self, forKey: .carouselIndex)) ?? 0
        soulName = (try? values.decode(String.self, forKey: .soulName)) ?? ""
        latestToolIcon = (try? values.decode(String.self, forKey: .latestToolIcon)) ?? ""
        minimalShowsTool = (try? values.decode(Bool.self, forKey: .minimalShowsTool)) ?? false
        allCompleted = (try? values.decode(Bool.self, forKey: .allCompleted)) ?? false
        isAudioPlaying = (try? values.decode(Bool.self, forKey: .isAudioPlaying)) ?? false
        isAudioLoaded = (try? values.decode(Bool.self, forKey: .isAudioLoaded)) ?? false
        audioTitle = (try? values.decode(String.self, forKey: .audioTitle)) ?? ""
        finishedAt = (try? values.decode(Date.self, forKey: .finishedAt))
        privacyMode = (try? values.decode(Bool.self, forKey: .privacyMode)) ?? false
    }
}
