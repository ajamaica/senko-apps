import Foundation

/// `senko-publish`: puts an app folder from the chat's files on the web, and manages published apps.
/// The contract both platforms follow is `src/shared/publish/README.md`.
///
/// The guest only names a folder and reads the result. Packing, the consent sheet and every backend
/// call happen here on the host, so the agent can neither answer the sheet nor see the access token.
enum PublishTool {
    static let name = "senko-publish"

    static let help = """
        senko-publish - Put an app folder on the web and manage published apps

        USAGE:
          senko-publish deploy <folder> [--name NAME] [--app ID] [--delete-class NAME]...
          senko-publish list
          senko-publish status <app>
          senko-publish errors <app>
          senko-publish pause <app>
          senko-publish resume <app>
          senko-publish delete <app>

        ARGUMENTS:
          <folder>         One app folder below /var/senko/workspace, attachments, shared or a
                           mounted folder, with an index.html at its top level. No part of its
                           path may be a link. At most 20 MB and 1,000 files; dot-files and
                           links inside it are skipped.
          <app>            An app id or its URL

        OPTIONS:
          --name NAME          Name of the app (default: "name" in senko.app.json, else the folder's name)
          --app ID             Replace an app published from another folder or device
          --delete-class NAME  Allow removing a Durable Object class and its stored data (repeatable)
          --help, -h           Show this help message
          --compact            Minimize JSON output
          -q, --quiet          Output only data field

        The first deploy of a folder, deploy --app, and delete ask the person in a sheet you cannot
        answer, and every deploy needs the person there. Exit 3 (needs_user) means nobody is: say
        the app is ready to publish. Exit 4 (cancelled) means the person said no: do not try again
        unless they ask.

        Later deploys of the same folder update the same address without a sheet. The folder must
        be one app's own folder, not workspace itself and not a whole mount.

        SERVER PART (optional, for data kept on the server and shared between visitors):
          Add worker.js and senko.app.json, e.g. {"name":"Counter","durable_objects":["Counter"]}.
          worker.js is one ES module of at most 1 MB. Its default export handles requests under
          /api/; every other path serves the folder's files. Each class in durable_objects must be
          exported and extend DurableObject, is bound as env.<ClassName> (so it cannot be named
          ASSETS), and stores data with this.ctx.storage.sql:

            import { DurableObject } from "cloudflare:workers";
            export class Counter extends DurableObject {
              constructor(ctx, env) { super(ctx, env); ctx.storage.sql.exec("CREATE TABLE IF NOT EXISTS hits (n INTEGER)"); }
              add() { this.ctx.storage.sql.exec("INSERT INTO hits VALUES (1)"); return this.ctx.storage.sql.exec("SELECT COUNT(*) AS c FROM hits").one().c; }
            }
            export default { async fetch(request, env) { return Response.json({ hits: await env.Counter.get(env.Counter.idFromName("main")).add() }); } };

          worker.js may contain the word `import` only as that single first line, nowhere else, not
          even in comments or strings. Server code cannot call other sites (no fetch to the
          internet from the Worker or a Durable Object; the page in the browser still can).
          The server part cannot run on this phone, so test it published: deploy, open the URL
          with browser_use, read `senko-publish errors <app>`, fix and deploy again.
          --delete-class NAME removes a Durable Object class together with its stored data, so
          ask the person first.

        EXAMPLES:
          senko-publish deploy /var/senko/workspace/trip
          senko-publish errors https://trip-planner-abc234.example
          senko-publish list --compact

        """

    /// Everything a run touches outside its arguments; the fixture tests replace all of it.
    struct Environment: Sendable {
        var chat: String
        /// The guest folder the command was run from, for a folder named by a relative path.
        var cwd = "/"
        /// The host folder behind one of the chat's roots (`/var/senko/workspace`, `attachments`,
        /// `shared`, or one mount), from the app's own records. Everything below a root is walked
        /// here, link by link refused, so the guest file system never decides what gets packed.
        var root: @Sendable (String) -> URL?
        /// Packs the folder open at this descriptor; the second argument names it when it has no manifest.
        var pack: @Sendable (Int32, String) throws -> PublishPackage
        var backend: PublishBackend
        /// Whether a person is looking at Senko right now. Asked before anything changes what a
        /// public address serves, with or without a sheet.
        var attended: @Sendable () async -> Bool
        var ask: @Sendable (PublishConsentRequest) async -> PublishConsentAnswer
        var links: PublishedAppLinks
    }

    /// What a run prints and returns.
    struct Outcome: @unchecked Sendable {
        let action: String
        let exit: Int32
        let data: [String: Any]?
        let error: PublishError?

        static func failure(_ action: String, _ error: PublishError) -> Outcome {
            Outcome(action: action, exit: PublishTool.exit(for: error), data: nil, error: error)
        }
    }

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        // The invocation belongs to this thread; the work below runs elsewhere and carries it along.
        let environment = Environment.live(RustNativeInvocation.current)
        let argv = call.argv
        let outcome = NativeTool.run(seconds: runLimit) { await perform(argv: argv, environment: environment) }
            ?? .failure(call.subcommand ?? "unknown", NativeTool.isCancelled
                ? PublishError(code: "cancelled", message: "The command was stopped.")
                : PublishError(code: "publish_failed", message: "Publishing took too long. Run `senko-publish list` to see what was published."))
        call.write(render(outcome, tool: call.tool, compact: call.compact, quiet: call.quiet), to: call.stdout)
        return outcome.exit
    }

    /// Longer than the slowest path, so the limits inside decide first: a deploy to an app that is
    /// gone (130 s), the list (30 s), the sheet (300 s), the terms (30 s) and the deploy again (130 s).
    private static let runLimit: TimeInterval = 900

    static func perform(argv: [String], environment: Environment) async -> Outcome {
        let arguments: Arguments
        do { arguments = try Arguments(argv) } catch {
            return .failure("unknown", error as? PublishError ?? usage("Use --help for usage."))
        }
        do {
            return Outcome(action: arguments.subcommand, exit: NativeTool.Exit.success,
                           data: try await data(for: arguments, environment), error: nil)
        } catch let error as PublishError {
            return .failure(arguments.subcommand, error)
        } catch {
            return .failure(arguments.subcommand, PublishError(code: "publish_failed", message: "Publishing failed on this device."))
        }
    }

    /// The exit status for an error (README, "Exit status and error codes").
    static func exit(for error: PublishError) -> Int32 {
        switch error.code {
        case "usage": return 2
        case "needs_user": return 3
        case "cancelled": return 4
        case "unavailable": return 5
        case "subscription_required", "terms_required", "blocked", "app_limit", "not_found": return 6
        case "deploy_in_progress": return 8
        // The device's own refusals of a folder carry no HTTP status.
        case "missing_index", "too_large", "too_many_files", "folder_changed": return 7
        default: return (400..<500).contains(error.status) ? 7 : 9
        }
    }

    /// The tools' usual envelope. Slashes stay as they are so a URL can be copied from the output.
    static func render(_ outcome: Outcome, tool: String, compact: Bool, quiet: Bool) -> String {
        let envelope: [String: Any]
        if let error = outcome.error {
            envelope = NativeTool.failure(tool, outcome.action, code: error.code, error.message)
        } else {
            envelope = NativeTool.envelope(tool, outcome.action, outcome.data)
        }
        let value: Any = quiet ? (envelope[outcome.error == nil ? "data" : "error"] ?? [String: Any]()) : envelope
        var options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
        if !compact { options.formUnion([.prettyPrinted, .sortedKeys]) }
        guard JSONSerialization.isValidJSONObject([value]),
              let data = try? JSONSerialization.data(withJSONObject: value, options: options),
              let text = String(data: data, encoding: .utf8) else { return "{\"error\":\"json_serialization_failed\"}" }
        return text
    }

    // MARK: Arguments

    private struct Arguments {
        var subcommand = "unknown"
        var positionals: [String] = []
        var name: String?
        var app: String?
        var deleteClasses: [String] = []

        /// `argv[0]` is the command's own name.
        init(_ argv: [String]) throws {
            var bare: [String] = []
            var index = 1
            while index < argv.count {
                let token = argv[index]
                index += 1
                guard token.hasPrefix("-"), token.count > 1 else {
                    bare.append(token)
                    continue
                }
                if ["--compact", "-q", "--quiet", "--help", "-h"].contains(token) { continue }
                var option = token
                var value: String?
                if let equals = token.firstIndex(of: "=") {
                    option = String(token[..<equals])
                    value = String(token[token.index(after: equals)...])
                }
                guard ["--name", "--app", "--delete-class"].contains(option) else {
                    throw PublishTool.usage("Unknown option \(token). Use --help for usage.")
                }
                if value == nil, index < argv.count {
                    value = argv[index]
                    index += 1
                }
                guard let given = value else { throw PublishTool.usage("\(option) needs a value.") }
                if option == "--delete-class" {
                    deleteClasses.append(given)
                    continue
                }
                let trimmed = given.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { throw PublishTool.usage("\(option) needs a value.") }
                if option == "--name" { name = trimmed } else { app = trimmed }
            }
            guard let first = bare.first else {
                throw PublishTool.usage("No subcommand. Use --help for usage.")
            }
            subcommand = first
            positionals = Array(bare.dropFirst())

            let takesOne = ["deploy", "status", "errors", "pause", "resume", "delete"]
            guard subcommand == "list" || takesOne.contains(subcommand) else {
                subcommand = "unknown"
                throw PublishTool.usage("Unknown subcommand \(first). Use --help for usage.")
            }
            if subcommand != "deploy", name != nil || app != nil || !deleteClasses.isEmpty {
                throw PublishTool.usage("--name, --app and --delete-class only apply to deploy.")
            }
            let wanted = subcommand == "list" ? 0 : 1
            guard positionals.count == wanted else {
                let what = subcommand == "deploy" ? "one folder" : wanted == 0 ? "no arguments" : "one app id or URL"
                throw PublishTool.usage("\(subcommand) takes \(what).")
            }
        }
    }

    private static func usage(_ message: String) -> PublishError { PublishError(code: "usage", message: message) }

    // MARK: Subcommands

    private static func data(for arguments: Arguments, _ environment: Environment) async throws -> [String: Any] {
        let backend = environment.backend
        switch arguments.subcommand {
        case "deploy":
            return try await deploy(arguments, environment)
        case "list":
            let list = try await backend.list()
            return ["apps": list.apps.map { describe($0, environment) }, "limit": list.limit, "can_publish": list.canPublish]
        case "status":
            return describe(try find(arguments.positionals[0], in: try await backend.list().apps), environment)
        case "errors":
            return ["errors": try await backend.errors(try await appID(arguments.positionals[0], environment)).entries]
        case "pause":
            // No sheet, but pausing and resuming change what the public sees: someone has to be there.
            guard await environment.attended() else { throw PublishFlow.needsUser }
            let paused = try await backend.pause(try await appID(arguments.positionals[0], environment))
            PublishFlow.noteChange()
            return describe(paused, environment)
        case "resume":
            guard await environment.attended() else { throw PublishFlow.needsUser }
            let resumed = try await backend.resume(try await appID(arguments.positionals[0], environment))
            PublishFlow.noteChange()
            return describe(resumed, environment)
        default:
            return try await delete(arguments.positionals[0], environment)
        }
    }

    private static func deploy(_ arguments: Arguments, _ environment: Environment) async throws -> [String: Any] {
        let argument = arguments.positionals[0]
        guard let path = PublishFolder.parse(argument, cwd: environment.cwd) else {
            throw usage("\(argument) cannot be published. Name one app folder below /var/senko/workspace, /var/senko/attachments, /var/senko/shared or a mounted folder, without `..`.")
        }
        let done: PublishFlow.Deployed
        do {
            done = try await PublishFlow.deploy(
                path, options: .init(name: arguments.name, app: arguments.app, deleteClasses: arguments.deleteClasses),
                environment: environment)
        } catch PublishFlow.FolderProblem.notAFolder {
            throw usage("\(argument) is not a folder in this chat's files, or part of its path is a link.")
        }
        return ["id": done.app.id, "url": orNull(done.app.url), "status": done.app.status, "files": done.files,
                "bytes": done.bytes, "skipped": done.skipped, "created": done.created]
    }

    private static func delete(_ argument: String, _ environment: Environment) async throws -> [String: Any] {
        guard await environment.attended() else { throw PublishFlow.needsUser }
        let app = try find(argument, in: try await environment.backend.list().apps)
        try await PublishFlow.delete(app, environment: environment)
        return ["deleted": true]
    }

    /// The app an id or URL names, among the owner's own.
    static func find(_ argument: String, in apps: [PublishedApp]) throws -> PublishedApp {
        if let app = apps.first(where: { $0.id == argument }) { return app }
        let wanted = host(argument)
        guard !wanted.isEmpty, let app = apps.first(where: { $0.url.map(host) == wanted }) else {
            throw PublishBackend.notFound
        }
        return app
    }

    /// `https://Name.example/page` and `name.example` are the same app.
    private static func host(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let scheme = text.range(of: "://") { text = String(text[scheme.upperBound...]) }
        return String(text.prefix { $0 != "/" && $0 != "?" && $0 != "#" })
    }

    /// Anything shaped like an id is sent as given; a URL is looked up in the owner's list first.
    private static func appID(_ argument: String, _ environment: Environment) async throws -> String {
        let plain = argument.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
        if plain, (1...64).contains(argument.count) { return argument }
        return try find(argument, in: try await environment.backend.list().apps).id
    }

    private static func describe(_ app: PublishedApp, _ environment: Environment) -> [String: Any] {
        ["id": app.id, "name": orNull(app.name), "url": orNull(app.url), "status": app.status,
         "paused_reason": orNull(app.pausedReason), "updated_at": orNull(app.updatedAt),
         "folder": orNull(environment.links.folder(for: app.id, chat: environment.chat))]
    }

    private static func orNull(_ value: String?) -> Any { value.map { $0 as Any } ?? NSNull() }
}

extension PublishTool.Environment {
    /// The running command's chat, files and backend.
    static func live(_ invocation: RustNativeInvocation?) -> PublishTool.Environment {
        PublishTool.Environment(
            chat: invocation?.sessionID ?? "",
            cwd: invocation?.workingDirectory ?? "/",
            root: { invocation?.mountSource($0) },
            pack: { try PublishPacker.pack(directory: $0, fallbackName: $1) },
            backend: PublishBackend(dependencies: .live),
            attended: {
                // A run started by Siri, Shortcuts, the Watch or a background check has nobody watching
                // the screen, even when Senko happens to be in front.
                guard let invocation, invocation.runID == nil, !invocation.backgroundCheck else { return false }
                return await MainActor.run { PublishConsentCoordinator.someoneCanAnswer() }
            },
            ask: { await PublishConsentCoordinator.shared.ask($0) },
            links: .shared)
    }
}

/// An app folder named by the agent, found on the host without following a single link.
///
/// The guest can make any folder a link (to memory, to another chat's files). Resolving the path
/// through the guest file system would follow it, and the sheet would name one folder while another
/// was packed. So only the root comes from the app, and each folder below it is opened by hand.
enum PublishFolder {
    struct Path: Equatable {
        /// `/var/senko/workspace`, `attachments`, `shared`, or one mount.
        let root: String
        /// The folders below the root, at least one.
        let below: [String]
        /// The guest path as the sheet shows it and the record keeps it.
        var folder: String { root + "/" + below.joined(separator: "/") }
    }

    /// Keeps the folder open until the pack is done, so a rename cannot swap it for another.
    final class Opened: @unchecked Sendable {
        let descriptor: Int32
        init(descriptor: Int32) { self.descriptor = descriptor }
        deinit { close(descriptor) }
    }

    /// The path as written, minus `.` segments and extra slashes. Nil for a root itself, a whole
    /// mount, a path with `..`, or anything outside the chat's files: too wide, or not publishable.
    static func parse(_ argument: String, cwd: String) -> Path? {
        let written = argument.hasPrefix("/") ? argument : cwd + "/" + argument
        let parts = written.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.contains(".."), parts.count >= 4, parts[0] == "var", parts[1] == "senko" else { return nil }
        let prefix = ["workspace", "attachments", "shared"].contains(parts[2]) ? 3 : parts[2] == "mounts" ? 4 : 0
        guard prefix > 0, parts.count > prefix else { return nil }
        return Path(root: "/" + parts[..<prefix].joined(separator: "/"), below: Array(parts[prefix...]))
    }

    /// Opens `below` under the host folder `root`, one folder at a time. Nil when any of them is
    /// missing, is not a folder, or is a link.
    static func open(root: URL, below: [String]) -> Opened? {
        var current = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard current >= 0 else { return nil }
        for part in below {
            let next = openat(current, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(current)
            guard next >= 0 else { return nil }
            current = next
        }
        return Opened(descriptor: current)
    }
}
