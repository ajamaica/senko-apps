import Foundation
import UIKit

/// `senko-code`: the main chat's way to Senko Code. It lists the projects, opens one on Senko's panel, and hands a task to
/// Senko inside the project's own conversation (the project's chat-list row), where the person reviews each change. It
/// gives the main chat nothing of the project but its name, path and the card: it never runs anything in the project,
/// passes no environment, files or attachments, and the task meets Code's classifier, approvals and diff cards like any
/// message typed there. A Code conversation's own shell never reaches it (`NativeToolGate`). Registered only while
/// `CodeFeature` is on (`NativeToolCatalog.names(code:)`). Android twin: code/senko/CodeOffloadHandler.kt (Task 10).
enum CodeAgentTool {
    static let name = "senko-code"
    // l10n-ok: model-only help.
    static let help = """
    senko-code — Senko Code projects in /var/senko/shared/Code
      list
      open <project>
      ask <project> --task <text>
    A project is a name from list. ask opens the project in Senko Code and gives the task
    to Senko there, in that project's own conversation, where the user reviews the changes.
    Don't edit project files from this chat. Requires the Code permission. Paste the returned card.
    """

    static func run(_ call: NativeToolCall) -> Int32 {
        if let refused = DocsTool.refuseInBackgroundCheck(call, label: name) { return refused }
        let result = CodeOffloadBridge.run(args: Array(call.argv.dropFirst()), fsContext: DocsTool.fsContext)
        if let help = result["help"] as? String { return call.help(help) }
        return DocsTool.output(call, result)
    }
}

/// The work behind `senko-code`, on the main actor.
@MainActor
enum CodeOffloadBridge {
    nonisolated static let tool = CodeAgentTool.name
    /// The longest task `ask` takes, in characters.
    static let maxTaskCharacters = 8_000
    /// What the project's chat stores before the task, so the person (and Senko) can see where it came from.
    static let handOffPrefix = "From the main chat: " // l10n-ok: stored as the message's text, read by the model.
    /// The bookmarked folder's path in `list`: the runtime can't see it.
    static let outsidePath = "(outside Senko's Linux runtime)" // l10n-ok: model-only.

    /// Where projects come from and how one is shown; tests swap it.
    struct Environment {
        var coordinator: CodeCoordinator
        var store: CodeStore
        var isForeground: @MainActor () -> Bool
        /// Shows a project folder in the window of the chat `session` (nil: the app's library route).
        var show: (@MainActor (URL, String?) -> Void)?
        /// How long `ask` waits for the project's chat to attach.
        var attachTimeout: Duration

        static var live: Environment {
            Environment(coordinator: .shared, store: CodeStore.applicationStore(),
                        isForeground: { UIApplication.shared.applicationState == .active },
                        show: nil, attachTimeout: .seconds(15))
        }
    }

    static var environment = Environment.live

    /// One invocation from the guest thread (as ImagesOffloadBridge.run): the work hops to the main actor, and the
    /// guest thread waits, at most for the permission decision.
    nonisolated static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        let runtime = RustNativeInvocation.current
        if wantsHelp(args) { return ["exit": 0, "help": CodeAgentTool.help] }
        let session = runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for: fsContext)
        let invocation = DocsOffloadBridge.Invocation(timeout: DocsOffloadBridge.decisionTimeout)
        Task { @MainActor in
            invocation.finish(await execute(args, session: session,
                                            proceed: { runtime?.isCancelled != true && invocation.proceed() },
                                            remaining: { invocation.remainingTime }))
        }
        return invocation.wait() ?? failure(args.first ?? "unknown", "authorization_denied",
                                            "Code permission request timed out; nothing was opened or sent.", exit: 4)
    }

    /// `args` without argv[0]; `session` is the calling chat's. `proceed` is asked once, after the permission check.
    static func execute(_ args: [String], session: String?, proceed: () -> Bool = { true },
                        remaining: () -> TimeInterval = { 30 }) async -> NSDictionary {
        if wantsHelp(args) { return ["exit": 0, "help": CodeAgentTool.help] }
        let env = environment
        let action = args[0]
        guard let parsed = Arguments(Array(args.dropFirst())) else { return failure(action, "invalid_args", CodeAgentTool.help) }
        let recents: [CodeRecent]
        do { recents = try await env.coordinator.recents() } catch {
            return failure(action, "internal_error", "Code's projects couldn't be read.")
        }
        switch action {
        case "list":
            guard parsed.positional.isEmpty, parsed.flags.isEmpty else { return failure(action, "invalid_args", CodeAgentTool.help) }
            var projects: [[String: Any]] = []
            for recent in recents {
                let hasChat = await ChatStore.shared.newestSession(for: documentRef(recent)) != nil
                projects.append(["name": recent.title, "path": guestPath(recent) ?? outsidePath,
                                 "lastOpened": NativeTool.format(recent.lastOpened), "hasChat": hasChat])
            }
            return ["exit": 0, "json": NativeTool.envelope(tool, action, ["projects": projects])]
        case "open", "ask":
            break
        default:
            return failure(action, "invalid_args", CodeAgentTool.help)
        }

        // open <project> | ask <project> --task <text>
        guard parsed.positional.count == 1 else { return failure(action, "invalid_args", CodeAgentTool.help) }
        var task: String?
        if action == "ask" {
            guard Set(parsed.flags.keys) == ["task"], let text = parsed.flags["task"],
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return failure(action, "invalid_args", "ask needs --task <text>.\n" + CodeAgentTool.help)
            }
            guard text.count <= maxTaskCharacters else {
                return failure(action, "invalid_args", "The task is over \(maxTaskCharacters) characters. Shorten it; nothing was sent.")
            }
            task = text
        } else {
            guard parsed.flags.isEmpty else { return failure(action, "invalid_args", CodeAgentTool.help) }
        }
        guard let recent = find(parsed.positional[0], in: recents) else {
            let names = recents.map(\.title).joined(separator: ", ")
            return failure(action, "not_found", "No Code project is named \"\(parsed.positional[0])\". Projects: \(names.isEmpty ? "none" : names).")
        }

        // A checked write: Ask Once, as the other project tools.
        let permission = await OffloadPermissionManager.shared.checkPermission(
            for: tool, sessionId: session, fullCommand: ([tool] + args).joined(separator: " "), timeout: remaining())
        if case .denied(let message) = permission { return failure(action, "authorization_denied", message, exit: 4) }
        guard proceed() else { return failure(action, "cancelled", "Command cancelled. Nothing was opened or sent.") }
        guard env.isForeground() else {
            return failure(action, "busy", "Bring Senko to the foreground before opening a Code project. Nothing was sent.")
        }

        let ref = documentRef(recent)
        let show: (URL) -> Void = { url in
            if let custom = env.show { custom(url, session) } else { DeepLinkCoordinator.shared.requestCodeProject(url, from: session) }
        }
        guard let task else {
            guard CodeEditorDocuments.open(ref, store: env.store, show: show) else { return notOpened(action) }
            return success(action, recent, task: nil, status: "opened")
        }
        // The project opens first, so the task is sent with its host attached (Code's tools, shell and approvals).
        guard CodeEditorDocuments.open(ref, store: env.store, show: show) else { return notOpened(action) }
        guard let host = await CodeEditorDocuments.awaitAttached(recent.id, timeout: env.attachTimeout),
              let vm = host.chat.vm, vm.editorHost === host else {
            // l10n-ok: model-only.
            return failure(action, "unavailable",
                           "Code opened the project, but its chat wasn't ready in time, so the task wasn't sent. Try ask again.")
        }
        switch vm.handOffFromMainChat(handOffPrefix + task) {
        case .sent: return success(action, recent, task: task, status: "sent")
        case .queued: return success(action, recent, task: task, status: "queued")
        case .refused(let why): return failure(action, "busy", why)
        }
    }

    // MARK: Helpers

    /// Help: no arguments, `help`, or `--help` anywhere except as `--task`'s value (a task can be any text, `--help`
    /// included).
    nonisolated static func wantsHelp(_ args: [String]) -> Bool {
        if args.isEmpty || args.first == "help" { return true }
        var i = 0
        while i < args.count {
            if args[i] == "--task" { i += 2; continue }
            if args[i] == "--help" { return true }
            i += 1
        }
        return false
    }

    static func documentRef(_ recent: CodeRecent) -> DocumentRef {
        DocumentRef(kind: CodeEditorHost.kind, id: recent.id.raw.uuidString, name: recent.title)
    }

    static func guestPath(_ recent: CodeRecent) -> String? {
        guard case .library(let name) = recent.location else { return nil }
        return CodeProject.guestLibrary + name
    }

    /// A name from `list` (the newest of several with that name), else the one name that matches ignoring case.
    private static func find(_ name: String, in recents: [CodeRecent]) -> CodeRecent? {
        if let exact = recents.filter({ $0.title == name }).max(by: { $0.lastOpened < $1.lastOpened }) { return exact }
        let loose = recents.filter { $0.title.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        return loose.count == 1 ? loose[0] : nil
    }

    private static func success(_ action: String, _ recent: CodeRecent, task: String?, status: String) -> NSDictionary {
        var data: [String: Any] = ["id": recent.id.raw.uuidString, "name": recent.title, "status": status,
                                   "card": CodeProjectCard.fence(id: recent.id.raw.uuidString, name: recent.title, task: task)]
        if let task { data["task"] = task }
        return ["exit": 0, "json": NativeTool.envelope(tool, action, data)]
    }

    private static func notOpened(_ action: String) -> NSDictionary {
        failure(action, "unavailable", "Senko couldn't open that project in Code (it may no longer be there). Nothing was sent.")
    }

    nonisolated static func failure(_ action: String, _ code: String, _ message: String, exit: Int = 1) -> NSDictionary {
        ["exit": exit, "json": NativeTool.failure(tool, action, code: code, message)]
    }

    /// `<positional> --flag value`: a flag takes the next argument as its value, even one starting with `-`, so a task
    /// can begin with a dash. A repeated or valueless flag is invalid.
    struct Arguments {
        var positional: [String] = []
        var flags: [String: String] = [:]

        init?(_ args: [String]) {
            var i = 0
            while i < args.count {
                let arg = args[i]
                if arg.hasPrefix("--"), arg.count > 2 {
                    let key = String(arg.dropFirst(2))
                    guard i + 1 < args.count, flags[key] == nil else { return nil }
                    flags[key] = args[i + 1]
                    i += 2
                } else {
                    positional.append(arg)
                    i += 1
                }
            }
        }
    }
}

/// How the project's chat took a hand-off.
enum CodeHandOff: Equatable {
    case sent, queued
    case refused(String)
}

extension AIChatViewModel {
    /// The main chat's task as a user message in this (a Code project's) chat, by the ordinary send path: sent now, or
    /// queued behind the running turn as a prompt typed while it runs. The person's own draft and attachments in this
    /// chat stay where they are, and nothing else rides along. Nothing is logged of the text.
    func handOffFromMainChat(_ text: String) -> CodeHandOff {
        if isProcessing {
            let prompt = QueuedPrompt(text: text, attachments: [])
            promptQueue.append(prompt)
            let bubble = ChatMessage(role: .user, content: text, isQueued: true)
            bubble.queuedPromptId = prompt.id
            messages.append(bubble)
            scrollToBottomSignal.send()
            return .queued
        }
        guard editingMessageIndex == nil else {
            // l10n-ok: model-only.
            return .refused("The person is editing a message in that project's chat. Nothing was sent; try again later.")
        }
        guard !showCompactBeforeSendPrompt, !isCompacting else {
            // l10n-ok: model-only.
            return .refused("That project's chat is waiting on the person (its history is being compacted). Nothing was sent; try again later.")
        }
        if pendingSendText != nil {
            // A parked send whose question went away without an answer: an earlier hand-off is dropped (this one takes
            // its place); the person's own parked message is theirs and stays.
            guard pendingSendIsHandOff else {
                // l10n-ok: model-only.
                return .refused("That project's chat holds a message of the person's waiting to be sent. Nothing was sent; try again later.")
            }
            pendingSendIsHandOff = false
            pendingSendText = nil
            pendingSendAttachments = []
            pendingSendSourceNote = nil
            pendingSendAnswersTap = nil
        }
        // The chat's own composer state stays the person's: draft, attachments, card notes and source note.
        let draft = inputText, files = attachments, notes = pendingCardActionNotes, source = pendingTurnSourceNote
        attachments = []
        pendingCardActionNotes = []
        pendingTurnSourceNote = nil
        inputText = text
        send()
        // Parked for a compaction (asked, or automatic and queued behind it): it is sent later, so it is held, not sent.
        let held = showCompactBeforeSendPrompt || pendingSendText != nil || promptQueue.contains { $0.text == text }
        // A send parked behind the compaction question is the main chat's, not the person's (Cancel drops it). Nothing
        // was parked before this send, so a parked send now is this one.
        if pendingSendText != nil { pendingSendIsHandOff = true }
        let running = isProcessing && inputText != text
        inputText = draft
        attachments = files
        pendingCardActionNotes = notes + pendingCardActionNotes
        pendingTurnSourceNote = source
        if held { return .queued }
        if running { return .sent }
        // l10n-ok: model-only.
        return .refused("That project's chat can't take a message right now. Nothing was sent; try again later.")
    }
}
