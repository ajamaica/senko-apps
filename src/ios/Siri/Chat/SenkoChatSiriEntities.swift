import AppIntents
import CoreTransferable
import Foundation
import GeoToolbox
import LinkPresentation

// Senko's chats in Siri's messages vocabulary: a chat is a conversation between the person and Senko,
// and each turn is a message. That lets Siri find a chat, read back what was said, and send into one.

@AppEnum(schema: .messages.conversationAttribute)
enum SenkoConversationAttribute: String {
    case pinned
    case running

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .pinned: "Pinned",
        .running: "Working",
    ]
}

@AppEnum(schema: .messages.messageAttribute)
enum SenkoMessageAttribute: String {
    case failed

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .failed: "Failed"
    ]
}

@AppEnum(schema: .messages.messageEffect)
enum SenkoMessageEffect: String {
    case none

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .none: "None"
    ]
}

@AppEnum(schema: .messages.messageType)
enum SenkoMessageType: String {
    case unspecified

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .unspecified: "Unspecified"
    ]
}

@AppEnum(schema: .messages.customReaction)
enum SenkoTapback: String {
    case none

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .none: "None"
    ]
}

@UnionValue
enum SenkoReadReaction {
    case customReaction(SenkoTapback)
    case attributedString(AttributedString)
}

@UnionValue
enum SenkoMessageDestination {
    case people([IntentPerson])
    case messagePerson(SenkoMessagePerson)
    case messagePeople([SenkoMessagePerson])
}

// MARK: - People

/// The two sides of every Senko chat.
@AppEntity(schema: .messages.messagePerson)
struct SenkoMessagePerson {
    static let defaultQuery = SenkoMessagePersonQuery()
    static let assistantID = "senko"
    static let meID = "me"

    let id: String

    var person: IntentPerson

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(id == Self.meID ? AppLocalized("You") : "Senko")")
    }

    init(id: String) {
        self.id = id
        let mine = id == Self.meID
        self.person = IntentPerson(identifier: .applicationDefined(id),
                                   name: .displayName(mine ? AppLocalized("You") : "Senko"),
                                   handle: nil, isMe: mine)
    }

    static var assistant: SenkoMessagePerson { .init(id: assistantID) }
    static var me: SenkoMessagePerson { .init(id: meID) }

    struct SenkoMessagePersonQuery: EntityStringQuery {
        func entities(for identifiers: [String]) async throws -> [SenkoMessagePerson] {
            identifiers.filter { $0 == SenkoMessagePerson.assistantID || $0 == SenkoMessagePerson.meID }
                .map(SenkoMessagePerson.init(id:))
        }
        func suggestedEntities() async throws -> [SenkoMessagePerson] { [.assistant] }
        /// Senko is the only one to write to, whatever name Siri heard.
        func entities(matching string: String) async throws -> [SenkoMessagePerson] { [.assistant] }
    }
}

extension SenkoMessagePerson: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        IntentValueRepresentation(exporting: \.person)
    }
}

// MARK: - Conversations

@AppEntity(schema: .messages.conversation)
struct SenkoConversationEntity {
    static let defaultQuery = SenkoConversationEntityQuery()

    let id: String

    var recipients: [SenkoMessagePerson]
    var displayName: String
    var previewText: AttributedString
    var conversationName: String?
    var isRead: Bool
    var attributes: Set<SenkoConversationAttribute>
    var dateLastActive: Date?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(displayName)")
    }

    /// `showsPreview` is false for a locked chat: its title stays, as in the chat list, but not what was said.
    @MainActor
    init(session: ChatSession, showsPreview: Bool) {
        id = session.id
        let title = session.title ?? AppLocalized("Untitled")
        recipients = [.assistant]
        displayName = title
        previewText = AttributedString(showsPreview ? (session.lastMessage ?? "") : "")
        conversationName = session.title
        isRead = true
        var flags: Set<SenkoConversationAttribute> = []
        if session.isPinned { flags.insert(.pinned) }
        if SessionActivityTracker.shared.isActive(session.id) { flags.insert(.running) }
        attributes = flags
        dateLastActive = session.updatedAt
    }

    @MainActor
    static func make(_ session: ChatSession) -> SenkoConversationEntity {
        SenkoConversationEntity(session: session, showsPreview: SenkoChatSiriAccess.canRead(session.id))
    }

    struct SenkoConversationEntityQuery: EntityStringQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SenkoConversationEntity] {
            var found: [SenkoConversationEntity] = []
            for id in identifiers {
                if let session = await ChatStore.shared.getSession(id) { found.append(.make(session)) }
            }
            return found
        }
        @MainActor
        func suggestedEntities() async throws -> [SenkoConversationEntity] {
            await ChatStore.shared.listSessions().prefix(50).map { SenkoConversationEntity.make($0) }
        }
        @MainActor
        func entities(matching string: String) async throws -> [SenkoConversationEntity] {
            SessionEntityQuery.rank(await ChatStore.shared.listSessions(), matching: string)
                .map { SenkoConversationEntity.make($0) }
        }
    }
}

// MARK: - Messages

@AppEntity(schema: .messages.customAttachment)
struct SenkoMessageCustomAttachment {
    static let defaultQuery = SenkoMessageCustomAttachmentQuery()

    let id: String

    var sourceName: AttributedString?
    var description: AttributedString?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(String((sourceName ?? AttributedString("Senko")).characters))")
    }

    struct SenkoMessageCustomAttachmentQuery: EntityQuery {
        // Senko's messages carry no custom attachments; nothing resolves.
        func entities(for identifiers: [String]) async throws -> [SenkoMessageCustomAttachment] { [] }
    }
}

@AppEntity(schema: .messages.message)
struct SenkoMessageEntity {
    static let defaultQuery = SenkoMessageEntityQuery()
    private static let separator: Character = "#"

    let id: String

    var messageType: SenkoMessageType
    var author: SenkoMessagePerson
    var isRead: Bool
    var attributes: Set<SenkoMessageAttribute>
    var conversation: SenkoConversationEntity
    var date: Date
    var subject: AttributedString?
    var body: AttributedString?
    var attachments: [IntentFile]
    var audioMessage: IntentFile?
    var customAttachments: [SenkoMessageCustomAttachment]
    var locations: [GeoToolbox.PlaceDescriptor]
    var links: [LinkPresentation.LinkMetadata]
    var messageEffect: SenkoMessageEffect?
    var reaction: SenkoReadReaction?
    var referencedMessage: SenkoMessageEntity?
    var notificationIdentifier: String?

    var displayRepresentation: DisplayRepresentation {
        let text = body.map { String($0.characters.prefix(80)) } ?? ""
        return DisplayRepresentation(title: "\(text)", subtitle: "\(conversation.displayName)")
    }

    static func identifier(session: String, message: String) -> String { session + String(separator) + message }

    static func split(_ identifier: String) -> (session: String, message: String)? {
        guard let index = identifier.firstIndex(of: separator) else { return nil }
        let session = String(identifier[..<index]), message = String(identifier[identifier.index(after: index)...])
        return session.isEmpty || message.isEmpty ? nil : (session, message)
    }

    /// The words of a stored turn, as the chat shows them; nil for turns with nothing to read (tool traffic).
    static func text(of message: RawMessage) -> String? {
        guard !message.isInternalBridge, !message.isToolResultOnly else { return nil }
        let text = message.parts.compactMap { part -> String? in
            if case .text(let value) = part { return value }
            return nil
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    init(message: RawMessage, text: String, conversation: SenkoConversationEntity) {
        id = Self.identifier(session: message.sessionId, message: message.id)
        messageType = .unspecified
        author = message.role == .user ? .me : .assistant
        isRead = true
        attributes = message.errorInfo == nil ? [] : [.failed]
        self.conversation = conversation
        date = message.createdAt
        subject = nil
        body = AttributedString(text)
        attachments = []
        audioMessage = nil
        customAttachments = []
        locations = []
        links = []
        messageEffect = nil
        reaction = nil
        referencedMessage = nil
        notificationIdentifier = nil
    }

    struct SenkoMessageEntityQuery: EntityQuery {
        @MainActor
        func entities(for identifiers: [String]) async throws -> [SenkoMessageEntity] {
            var wanted: [String: Set<String>] = [:]
            for identifier in identifiers {
                guard let parts = SenkoMessageEntity.split(identifier) else { continue }
                wanted[parts.session, default: []].insert(parts.message)
            }
            var found: [String: SenkoMessageEntity] = [:]
            for (sessionID, messageIDs) in wanted {
                guard SenkoChatSiriAccess.canRead(sessionID),
                      let session = await ChatStore.shared.getSession(sessionID) else { continue }
                let conversation = SenkoConversationEntity.make(session)
                for message in await ChatStore.shared.loadMessages(sessionId: sessionID) where messageIDs.contains(message.id) {
                    guard let text = SenkoMessageEntity.text(of: message) else { continue }
                    let entity = SenkoMessageEntity(message: message, text: text, conversation: conversation)
                    found[entity.id] = entity
                }
            }
            return identifiers.compactMap { found[$0] }
        }
    }
}

/// What Siri may read from a chat: nothing while the app or that chat is locked.
@MainActor
enum SenkoChatSiriAccess {
    static func canRead(_ sessionID: String) -> Bool {
        let locks = SessionLockStore.shared
        return !locks.appLockEnabled && !locks.isLocked(sessionID)
    }
}
