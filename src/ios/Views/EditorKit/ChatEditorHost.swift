import Foundation
import SwiftUI

/// A document an editor chat belongs to. Identity is kind + id; the name is
/// display-only.
struct DocumentRef: Codable, Hashable {
    var kind: String
    var id: String
    var name: String

    init(kind: String, id: String, name: String) {
        self.kind = kind; self.id = id; self.name = name
    }

    static func == (a: DocumentRef, b: DocumentRef) -> Bool { a.kind == b.kind && a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(kind); hasher.combine(id) }

    /// `{"kind":…,"id":…,"name":…}` with keys in that order. Written by hand
    /// because `JSONEncoder` doesn't guarantee key order and Android must match.
    var json: String {
        "{\"kind\":\(Self.quote(kind)),\"id\":\(Self.quote(id)),\"name\":\(Self.quote(name))}"
    }

    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["kind"] as? String, let id = obj["id"] as? String,
              let name = obj["name"] as? String else { return nil }
        self.init(kind: kind, id: id, name: name)
    }

    private static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }
}

/// How an editor message's run ended.
enum EditorMessageOutcome { case completed, stopped, failed, limit }

struct EditorHostToolResult {
    var text: String
    var success: Bool
    var imagePNG: Data?
    /// What `imagePNG` really holds: PNG unless the host says otherwise (Photos' look is a JPEG).
    var imageMIME = "image/png"

    /// Added to a result whose picture the chat's model can't take, so it works from the text and never guesses.
    static let unseenNote = "You can't see this picture: the chosen model doesn't take pictures." // l10n-ok: said to the model
}

/// An open editor that the chat engine drives: its tools, prompt text,
/// per-message context note and tool execution.
@MainActor
protocol ChatEditorHost: AnyObject {
    var documentRef: DocumentRef { get }
    var tools: [AgentToolDefinition] { get }
    var promptSection: String { get }
    func contextNote() async -> String
    func handle(name: String, argumentsJSON: String) async -> EditorHostToolResult
    /// Called before the first host tool call of a user message.
    func beginMessage()
    /// Called once when that message's run ends.
    func endMessage(_ outcome: EditorMessageOutcome)
    /// Built-in tools whose calls go to `handle` instead of the chat's own runner, and whose definitions the host's
    /// `tools` replace (same names, so history stays valid). Only `file_read`, `file_write` and `file_edit` can be
    /// replaced; any other name is ignored. A replaced name goes to the host even with Apple's compact prompt, where the
    /// rest of the editor surface is hidden. Default: none.
    var replacesBuiltInTools: Set<String> { get }
    /// How `shell_execute` runs while this host is attached. Nil (the default): the chat's own shell, as in any chat.
    var shellPolicy: EditorShellPolicy? { get }
    /// The calls of one reply run one at a time instead of concurrently (Code: what was checked before a command is
    /// what runs). Default false.
    var runsToolsOneAtATime: Bool { get }
    /// The chat let go of this host (the panel closed, the app went to the background, the editor closed), whether or
    /// not a run was going: anything the host waits on for that chat ends now. Default: nothing.
    func chatDetached()
}

// Declared in the protocol above so calls through `any ChatEditorHost` see a host's own values; these are the defaults,
// which keep every other editor exactly as before.
extension ChatEditorHost {
    var replacesBuiltInTools: Set<String> { [] }
    var shellPolicy: EditorShellPolicy? { nil }
    var runsToolsOneAtATime: Bool { false }
    func chatDetached() {}
}

/// A host's hold on `shell_execute` (Code's project shell). The chat keeps its own runner (live output, delay, the
/// offload permission check, Senko URL markers); the host decides whether a command runs and where.
struct EditorShellPolicy {
    /// Where the command runs and what environment it gets. Nil: the conversation has no shell (the preflight says why).
    var scope: ShellScope?
    /// After the offload permission check and any delay, before anything runs. A non-nil answer is the tool's output and
    /// nothing runs.
    var preflight: @MainActor (_ command: String, _ toolUseID: String) async -> String?
    /// After a command that ran, whatever its outcome (also after a Stop). `exitCode`: the process's, nil when it never
    /// finished (an error, a Stop).
    var finished: @MainActor (_ command: String, _ toolUseID: String, _ output: String, _ succeeded: Bool,
                              _ exitCode: Int?) async -> Void
}

/// A host that draws some of its tool rows itself (Code's diff, command and approval cards). The chat's rows ask it
/// before drawing today's tool row; nil, or no host attached, keeps today's row. A host builds a card only from its own
/// record of what ran, never from the model's text. Provider tool-use ids can repeat across turns (some servers number
/// every reply's calls from `call_0`), so a row is named by its id, its kind family (`EditorToolCardLookup.family`) and
/// `rank`: how many later rows of the conversation carry the same id and family (0 for the newest). The host keys its
/// records per call and answers the call at that rank. No other editor conforms, so their rows are unchanged. Android
/// twin: EditorToolCards in ChatEditorHost.kt.
@MainActor
protocol EditorToolCards: AnyObject {
    func card(toolUseID: String, family: String, rank: Int) -> AnyView?
}

/// What a transcript row asks for its card: the attached host's, looked up when the row draws (the chat's host can come
/// and go while rows stay on screen). Set by the message list on every row.
struct EditorToolCardLookup {
    let messages: @MainActor () -> [ChatMessage]
    let host: @MainActor () -> (any EditorToolCards)?

    /// The card the attached host draws for `block`, if it draws cards at all.
    @MainActor
    func find(_ block: AssistantBlock) -> AnyView? {
        guard let id = block.toolUseId, let host = host() else { return nil }
        let (family, rank) = Self.rank(of: block, in: messages())
        return host.card(toolUseID: id, family: family, rank: rank)
    }

    /// `vm`'s attached host, and its messages. Holds `vm` weakly.
    @MainActor
    static func of(_ vm: AIChatViewModel) -> EditorToolCardLookup {
        EditorToolCardLookup(messages: { [weak vm] in vm?.messages ?? [] },
                             host: { [weak vm] in vm?.editorHost as? EditorToolCards })
    }

    /// The kind family a row and a tool name share (a host's `file_search` row draws as a read, `file_delete` as an edit).
    static func family(_ kind: AssistantBlockKind) -> String {
        switch kind {
        case .shellTool: "shell"
        case .fileReadTool: "read"
        case .fileWriteTool: "write"
        case .fileEditTool: "edit"
        case .browserTool: "browser"
        case .readImageTool: "image"
        case .memoryTool: "memory"
        case .text, .thinking, .info: ""
        }
    }

    static func family(toolName: String) -> String { family(StreamEventReducer.placeholderKind(for: toolName)) }

    /// `block`'s family, and how many rows after it in `messages` carry the same tool-use id and family (0 when it is
    /// the newest, or isn't in `messages`).
    static func rank(of block: AssistantBlock, in messages: [ChatMessage]) -> (family: String, rank: Int) {
        let family = family(block.kind)
        guard let id = block.toolUseId else { return (family, 0) }
        var later = 0, seen = false
        for message in messages where message.role == .assistant {
            for other in message.blocks where other.toolUseId == id && Self.family(other.kind) == family {
                if other === block { seen = true } else if seen { later += 1 }
            }
        }
        return (family, seen ? later : 0)
    }
}

extension EnvironmentValues {
    /// Nil outside the message list: every row is today's.
    @Entry var editorToolCards: EditorToolCardLookup? = nil
}

extension Notification.Name {
    /// A host card changed what it draws (`object`: the tool-use id): its row is measured again. The user info goes on
    /// to `messageListBlockResized` (`MessageListBlockResize`).
    static let editorToolCardChanged = Notification.Name("editorToolCardChanged")
}

/// The tool call an editor host is handling: set around `handle` and a shell policy's steps, so a host can bind what it
/// shows (an approval, a card) to the tool row. Nil outside a tool call.
enum EditorToolCall {
    @TaskLocal static var id: String?
}

/// Registry that lets a chat reopen its document and still list its tools
/// when the editor isn't open.
@MainActor
enum EditorDocumentCatalog {
    private struct Entry {
        let stubTools: [AgentToolDefinition]
        let stubText: String?
        let ownsShell: Bool
        let open: (DocumentRef) -> Bool
    }
    private static var entries: [String: Entry] = [:]

    /// `stubText` is what a stub tool call answers while the editor is closed (nil: the chat's generic "isn't open").
    /// `ownsShell`: the kind's chats run commands only in the shell their open editor gives them (Code); with no editor
    /// attached they have none, and never the chat's own.
    static func register(kind: String, stubTools: [AgentToolDefinition], stubText: String? = nil, ownsShell: Bool = false,
                         open: @escaping (DocumentRef) -> Bool) {
        entries[kind] = Entry(stubTools: stubTools, stubText: stubText, ownsShell: ownsShell, open: open)
        if ownsShell { ShellScopeRegistry.addOwningKind(kind) }
    }

    /// A registered kind that owns its shell, or one that always does (`code`, also with its feature off).
    static func ownsShell(_ kind: String) -> Bool { entries[kind]?.ownsShell ?? ShellScopeRegistry.kindOwnsShell(kind) }

    static func stubTools(for kind: String) -> [AgentToolDefinition] { entries[kind]?.stubTools ?? [] }

    /// The registered stub answer for the editor tool `name`, if its kind has one.
    static func stubText(forTool name: String) -> String? {
        entries.values.first { $0.stubTools.contains { $0.name == name } }?.stubText
    }

    /// The registered stub answer for `kind`, if it has one.
    static func stubText(forKind kind: String) -> String? { entries[kind]?.stubText }

    /// Forgets every registration. For tests.
    static func reset() { entries.removeAll() }

    /// False when no resolver is registered for the kind or the document is gone.
    static func open(_ ref: DocumentRef) -> Bool { entries[ref.kind]?.open(ref) ?? false }
}

/// How a document session looks in the main chat list: the owning app's
/// symbol and name stand in for a plain conversation.
enum DocumentSessionRow {
    static func symbol(for kind: String) -> String {
        switch kind {
        case "sheets": return "tablecells"
        case "slides": return "rectangle.on.rectangle"
        case "docs": return "doc.text"
        case "photos": return "photo"
        case "videos": return "film"
        // Code's icon (docs/design/code/icons.md). Not behind CodeFeature: a chat synced from an internal build must
        // not read as Docs.
        case "code": return "chevron.left.forwardslash.chevron.right"
        case "browser": return "globe"
        default: return "doc"
        }
    }

    static func appName(for kind: String) -> LocalizedStringResource {
        switch kind {
        case "sheets": return "Sheets"
        case "slides": return "Slides"
        case "photos": return "Photos"
        case "videos": return "Videos"
        case "code": return "Code (app name)"
        case "browser": return "Browser"
        default: return "Docs"
        }
    }
}
