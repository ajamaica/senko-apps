import Foundation

// A chat with other people ("group chat" on screen; "group" alone already names a folder of chats). The shapes are the
// server's (docs/GROUP_CHAT_API.md in the backend), decoded with snake-case keys.

/// One person in one chat. A person has a different member in every chat, each with its own cat name and picture.
struct PeopleChatMember: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    /// "<tint>-<fur>", drawn by `PeopleCatPicture`.
    var cat: String
    var you: Bool?
    /// Whether they have the app open right now.
    var online: Bool?

    var isYou: Bool { you ?? false }
    var isOnline: Bool { online ?? false }
}

/// A picture or file a Senko answer carries. Name and type come from the phone that sent it: shown, never trusted.
struct PeopleChatFile: Codable, Identifiable, Equatable, Sendable {
    static let pictures: Set<String> = ["image/png", "image/jpeg", "image/webp", "image/gif", "image/heic"]

    var id: String
    var name: String
    var mime: String
    var size: Int

    /// Drawn in the answer; anything else is a tile to open.
    var isPicture: Bool { Self.pictures.contains(mime) }
}

struct PeopleChatMessage: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case text, senko, event }

    var id: String
    var seq: Int
    var kind: String
    /// A member id; nil for an event the server wrote.
    var sender: String?
    var text: String
    var createdAt: String?
    /// What a Senko answer carries. Missing from an older server.
    var files: [PeopleChatFile]?

    var known: Kind? { Kind(rawValue: kind) }
    var date: Date? { createdAt.flatMap(PeopleChatDates.parse) }
}

struct PeopleChat: Codable, Identifiable, Equatable, Sendable {
    var id: String
    var title: String?
    /// The member who made the chat (only they can remove someone).
    var createdBy: String?
    var createdAt: String?
    var members: [PeopleChatMember]
    /// People who left: their earlier messages keep a name and picture.
    var former: [PeopleChatMember]?
    var lastSeq: Int
    var readSeq: Int
    var lastMessage: PeopleChatMessage?

    var me: PeopleChatMember? { members.first(where: \.isYou) }
    var isMine: Bool { me != nil && me?.id == createdBy }
    /// How many of the other people have the app open.
    var othersOnline: Int { members.filter { !$0.isYou && $0.isOnline }.count }
    var hasUnread: Bool { lastSeq > readSeq }
    var unreadCount: Int { max(0, lastSeq - readSeq) }
    /// When something last happened here, for History's order.
    var activity: Date { lastMessage?.date ?? createdAt.flatMap(PeopleChatDates.parse) ?? .distantPast }

    func member(_ id: String?) -> PeopleChatMember? {
        guard let id else { return nil }
        return members.first { $0.id == id } ?? former?.first { $0.id == id }
    }

    /// The title, or the other people's names while it has none; nil when the caller is alone in an untitled chat.
    var shownTitle: String? {
        if let title, !title.isEmpty { return title }
        let others = members.filter { !$0.isYou }.map(\.name)
        return others.isEmpty ? nil : others.formatted(.list(type: .and, width: .narrow))
    }
}

struct PeopleChatList: Codable, Sendable { var chats: [PeopleChat] }

struct PeopleChatPage: Codable, Sendable {
    var messages: [PeopleChatMessage]
    var lastSeq: Int
}

struct PeopleChatSuggestion: Codable, Equatable, Sendable {
    var name: String
    var cat: String
}

struct PeopleChatInvite: Codable, Equatable, Sendable {
    var code: String
    var url: String
    var expiresIn: Int
}

struct PeopleChatInviteLife: Codable, Sendable { var expiresIn: Int }

/// What an invitation link shows before joining. There is no list of people.
struct PeopleChatInvitePreview: Codable, Equatable, Sendable {
    var title: String?
    var people: Int
    var invitedBy: String?
    var expiresIn: Int
    var suggestion: PeopleChatSuggestion
    var joined: Bool
}

/// One line of the live stream.
struct PeopleChatStreamEvent: Decodable, Sendable {
    var event: String
    var chat: String?
    var message: PeopleChatMessage?
    var member: String?
    var state: String?
    var online: Bool?
}

enum PeopleChatActivity: String, Sendable { case typing, senko, idle }

enum PeopleChatDates {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let whole = ISO8601DateFormatter()

    static func parse(_ text: String) -> Date? { fractional.date(from: text) ?? whole.date(from: text) }
}

/// The picture's two parts and their allowed values (the server refuses others).
enum PeopleCat {
    static let tints = ["sage", "lilac", "peach", "sand"]
    static let furs = ["white", "cream", "grey", "ginger", "black"]

    static func parts(_ cat: String) -> (tint: String, fur: String) {
        let pieces = cat.split(separator: "-", maxSplits: 1).map(String.init)
        let tint = pieces.first.flatMap { tints.contains($0) ? $0 : nil } ?? tints[0]
        let fur = pieces.count > 1 && furs.contains(pieces[1]) ? pieces[1] : furs[0]
        return (tint, fur)
    }
}

/// The code inside an invitation, however it arrived: the bare code, the web link (`…/g/<code>`) or the app link
/// (`senko://group/<code>`). Nil for anything else.
enum PeopleChatInviteCode {
    static let maxLength = 64

    /// The first invitation in `text`, which may be a whole shared message ("Join my group chat… https://…").
    static func find(in text: String) -> String? {
        text.split(whereSeparator: \.isWhitespace).lazy.compactMap { code(String($0)) }.first
    }

    private static func code(_ trimmed: String) -> String? {
        var candidate = trimmed
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() {
            let parts = url.path.split(separator: "/").map(String.init)
            if scheme == "senko" {
                guard url.host == "group", parts.count == 1 else { return nil }
                candidate = parts[0]
            } else if scheme == "https" || scheme == "http" {
                guard parts.count == 2, parts[0] == "g" else { return nil }
                candidate = parts[1]
            } else { return nil }
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        guard candidate.hasPrefix("g_"), candidate.count > 2, candidate.count <= maxLength,
              candidate.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return candidate
    }

    /// The link that opens the app on the join sheet.
    static func appLink(_ code: String) -> URL? { URL(string: "senko://group/\(code)") }
}
