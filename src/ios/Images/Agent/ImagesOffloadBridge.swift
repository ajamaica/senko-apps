import Foundation
import UIKit

/// Guest-shell transport for the same actor that owns manual editing sessions.
@objc public final class ImagesOffloadBridge: NSObject {
    static let tool = "senko-images"
    static let help = """
    senko-images — editable PhotoCraft projects in /var/senko/shared/Images
      list
      create --name <title> --width <pixels> --height <pixels>
      import --file <guest-path>
      inspect <project-path>
      inspect <project-path> --contents <JSON-array-of-layer-paths>
      commands <project-path>
      edit <project-path> --ops <json-file> --revision <revision> --version <version>
      place <project-path> --file <guest-path> --revision <revision> --version <version>
      export <project-path> --format png|jpg|webp|tiff|psd --out <guest-path>
      open <project-path>
    Write ops with file_write first. An ops file is a JSON array of {id,params}
    commands from `commands`. Read inspect before edits, use its revision and version, and
    re-read after stale errors. Edits share the live editor and are one Senko Edit
    undo step. Writes require the Images permission. Paste the returned card.
    Inspect includes top-to-bottom layerPath indices. Use params.layerPath instead
    of params.layer when targeting contents. --contents '[[0],[1,2]]' reads nested
    embedded Smart Objects without changing the user's canvas. For an edit, open
    those contents with layer.smartObjects.editContents steps, then edit the
    returned layerPath; nested contents save back automatically in the batch.
    """
    @MainActor private static var permissionQueue: Task<Void, Never>?
    @objc public static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        let runtime = RustNativeInvocation.current
        let args = args.map { argument in
            guard runtime == nil, argument.hasPrefix("/") else { return argument }
            return SenkoFsRouter.shared.guestPath(forHost:argument) ?? argument
        }
        if args.isEmpty || args.contains("--help") || args.first == "help" { return ["exit":0, "help":help] }
        let session = runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for:fsContext)
        let invocation = DocsOffloadBridge.Invocation(timeout:DocsOffloadBridge.decisionTimeout)
        Task { @MainActor in
            let action = args.first ?? "unknown"
            if ["create", "import", "edit", "place", "export"].contains(action) {
                let previous = permissionQueue
                let check = Task { @MainActor in
                    await previous?.value
                    guard !invocation.isAbandoned, runtime?.isCancelled != true else { return PermissionResult.denied("Permission request expired. Nothing was written.") }
                    return await OffloadPermissionManager.shared.checkPermission(for:tool, sessionId:session,
                        fullCommand:([tool]+args).joined(separator:" "), timeout:invocation.remainingTime)
                }
                permissionQueue = Task { _ = await check.value }
                if case .denied(let message) = await check.value {
                    invocation.finish(failure(action, "authorization_denied", message, exit:4)); return
                }
            }
            guard runtime?.isCancelled != true, invocation.proceed() else { invocation.finish(failure(action, "cancelled", "Command cancelled.")); return }
            invocation.finish(await execute(args, session:session, runtime:runtime))
        }
        return invocation.wait() ?? failure(args.first ?? "unknown", "busy", "Senko is busy; try again.")
    }
    @MainActor static func execute(_ args: [String], session: String?, runtime: RustNativeInvocation? = nil) async -> NSDictionary {
        let action = args.first ?? "unknown"
        do {
            let parsed = try ImagesArguments(Array(args.dropFirst()))
            let worker = ImagesCoordinator.shared
            var output: [String:Any] = [:]
            switch action {
            case "list":
                try parsed.allow([])
                let listing = try await worker.list()
                var projects: [[String:Any]] = []
                for project in listing.projects {
                    projects.append(["path":guestPath(project.id), "title":project.title])
                }
                output = ["projects":projects, "unreadable":listing.unreadableCount]
            case "create":
                try parsed.allow(["name", "width", "height"])
                guard let w = Int(try parsed.required("width")), let h = Int(try parsed.required("height")) else { throw ImagesFailure.corrupt }
                let owner = UUID()
                let snapshot = try await worker.create(title:parsed.required("name"), width:w, height:h, owner:owner)
                try await worker.close(snapshot.version.project, owner:owner)
                output = result(snapshot)
            case "import":
                try parsed.allow(["file"])
                let url = try inputURL(parsed.required("file"), session:session, runtime:runtime)
                let owner = UUID()
                let snapshot = try await worker.importFile(from:url, owner:owner)
                try await worker.close(snapshot.version.project, owner:owner)
                output = result(snapshot)
            case "inspect", "commands":
                try parsed.allow(action == "inspect" ? ["contents"] : [], positional:true)
                let id = try await project(parsed.project, worker:worker, session:session, runtime:runtime)
                let paths = try parsed.flags["contents"].map { try JSONDecoder().decode([[Int]].self,from:Data($0.utf8)) }
                let bytes = try await (action == "inspect" ? worker.inspectJSON(id,contents:paths) : worker.commandJSON(id))
                output = [action == "inspect" ? "document" : "commands":try JSONSerialization.jsonObject(with:bytes)]
            case "edit":
                try parsed.allow(["ops", "revision", "version"], positional:true)
                let id = try await project(parsed.project, worker:worker, session:session, runtime:runtime)
                guard let revision = UInt64(try parsed.required("revision")) else { throw ImagesFailure.stale }
                let path = try parsed.required("ops")
                guard let host = DocsOffloadBridge.hostPath(forGuest:path, sessionId:session, runtime:runtime),
                      let text = DocsOffloadBridge.readText(host, roots:DocsOffloadBridge.allowedRoots(sessionId:session, runtime:runtime)), let bytes = text.data(using:.utf8) else { throw ImagesFailure.invalidPath }
                let commands = try JSONDecoder().decode([ImagesCommandRequest].self, from:bytes)
                let version = try parsed.required("version")
                output = result(try await agentEdit(id, session:session, revision:revision, commands:commands, version:version, worker:worker))
            case "place":
                try parsed.allow(["file", "revision", "version"], positional:true)
                let id = try await project(parsed.project, worker:worker, session:session, runtime:runtime)
                guard let revision = UInt64(try parsed.required("revision")) else { throw ImagesFailure.corrupt }
                let path = try parsed.required("file")
                guard !DocsOffloadBridge.isLocked(path, sessionId:session, runtime:runtime) else { throw ImagesFailure.invalidPath }
                let url = try inputURL(path, session:session, runtime:runtime)
                let version = try parsed.required("version")
                output = result(try await agentPlace(id, session:session, revision:revision, from:url, version:version, worker:worker))
            case "export":
                try parsed.allow(["format", "out"], positional:true)
                let id = try await project(parsed.project, worker:worker, session:session, runtime:runtime)
                let path = try parsed.required("out")
                guard !DocsOffloadBridge.isLocked(path, sessionId:session, runtime:runtime) else { throw ImagesFailure.invalidPath }
                let url = try inputURL(path, session:session, runtime:runtime, writing:true)
                // Never overwrite a canonical editable project with a flattened export.
                guard url.pathExtension.lowercased() != "pcraft" else { throw ImagesFailure.invalidPath }
                let data = try await worker.export(id, format:parsed.required("format"))
                guard runtime?.isCancelled != true else { throw CancellationError() }
                try ImagesStore.writeExport(data.bytes, to:url)
                output = ["path":path, "warnings":data.warnings, "revision":data.revision]
            case "open":
                try parsed.allow([], positional:true)
                guard UIApplication.shared.applicationState == .active else {
                    return failure(action,"busy","Bring Senko to the foreground before opening an image.")
                }
                let id = try await project(parsed.project, worker:worker, session:session, runtime:runtime)
                let url = await worker.projectURL(id)
                guard UIApplication.shared.applicationState == .active,
                      DeepLinkCoordinator.shared.pendingImageProject == nil || DeepLinkCoordinator.shared.pendingImageProject == url else {
                    return failure(action,"busy","Another image is opening. Try again when Senko is ready.")
                }
                DeepLinkCoordinator.shared.requestImageProject(url, from: session)
                output = ["path":guestPath(id), "status":"requested"]
            default: return failure(action, "invalid_args", help)
            }
            return ["exit":0, "json":NativeTool.envelope(tool, action, output)]
        } catch let busy as Busy {
            return failure(action, "busy", busy.message)
        } catch {
            let code = (error as? ImagesFailure) == .stale ? "stale_revision" : "invalid_args"
            return failure(action, code, ImagesEditorModel.message(error))
        }
    }
    private static func guestPath(_ id: ImagesProjectID) -> String { "/var/senko/shared/Images/" + id.rawValue.uuidString + ".pcraft" }
    private static func result(_ snapshot: ImagesSnapshot) -> [String:Any] {
        let path = guestPath(snapshot.version.project)
        let card: [String:Any] = ["path":path, "title":snapshot.title, "width":snapshot.width, "height":snapshot.height]
        let bytes = (try? JSONSerialization.data(withJSONObject:card, options:[.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return ["path":path, "revision":snapshot.version.revision, "card":"```image-project\n" + (String(data:bytes, encoding:.utf8) ?? "{}") + "\n```"]
    }
    private static func failure(_ action: String, _ code: String, _ message: String, exit: Int = 1) -> NSDictionary {
        ["exit":exit, "json":NativeTool.failure(tool, action, code: code, message)]
    }
    private static func inputURL(_ path: String, session: String?, runtime: RustNativeInvocation? = nil, writing: Bool = false) throws -> URL {
        guard let host = DocsOffloadBridge.hostPath(forGuest:path, sessionId:session, runtime:runtime, writing:writing) else { throw ImagesFailure.invalidPath }
        return URL(fileURLWithPath:host)
    }
    private static func project(_ path: String, worker: ImagesCoordinator, session: String?, runtime: RustNativeInvocation? = nil) async throws -> ImagesProjectID {
        try await worker.projectID(for:inputURL(path, session:session, runtime:runtime))
    }
}

struct ImagesArguments {
    var flags: [String:String] = [:]
    var positional: [String] = []
    init(_ args: [String]) throws {
        var i = 0
        while i < args.count {
            let value = args[i]
            if value.hasPrefix("--") {
                let key = String(value.dropFirst(2))
                guard i+1 < args.count, flags[key] == nil, !args[i+1].hasPrefix("--") else { throw ImagesFailure.invalidPath }
                flags[key] = args[i+1]; i += 2
            } else { positional.append(value); i += 1 }
        }
    }
    var project: String { get throws { guard positional.count == 1 else { throw ImagesFailure.invalidPath }; return positional[0] } }
    func required(_ key: String) throws -> String { guard let value = flags[key], !value.isEmpty else { throw ImagesFailure.invalidPath }; return value }
    func allow(_ keys: Set<String>, positional: Bool = false) throws {
        guard Set(flags.keys).isSubset(of:keys), self.positional.count == (positional ? 1 : 0) else { throw ImagesFailure.invalidPath }
    }
}

extension ImagesOffloadBridge {
    /// A write refused because Senko is editing the image in the open editor for another chat's message.
    struct Busy: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let busyMessage = "This image is busy: Senko is editing it in Photos. Try again in a moment." // l10n-ok: said to the model

    /// One senko-images `edit` on image `id` from the chat `session` (as VideosOffloadBridge.dispatch). The open editor's
    /// running Ask Senko message takes its own chat's write (ImagesEditorHost.agentEdit): one Undo step with Senko's own,
    /// under its lock. Any other write to an image a host holds is refused busy, as the editor's lock refuses the user.
    /// Anything else goes to the coordinator as before.
    @MainActor
    static func agentEdit(_ id: ImagesProjectID, session: String?, revision: UInt64, commands: [ImagesCommandRequest], version: String,
                          worker: ImagesCoordinator) async throws -> ImagesSnapshot {
        if let host = ImagesEditorHost.messageHost(for: id, session: session) {
            return try await host.agentEdit(revision: revision, commands: commands, version: version)
        }
        if ImagesEditorHost.isHeld(id) { throw Busy(message: busyMessage) }
        return try await worker.agentEdit(id, revision: revision, commands: commands, version: version)
    }

    /// One senko-images `place` on image `id` from the chat `session`, routed as `agentEdit`.
    @MainActor
    static func agentPlace(_ id: ImagesProjectID, session: String?, revision: UInt64, from url: URL, version: String,
                           worker: ImagesCoordinator) async throws -> ImagesSnapshot {
        if let host = ImagesEditorHost.messageHost(for: id, session: session) {
            return try await host.agentPlace(revision: revision, from: url, version: version)
        }
        if ImagesEditorHost.isHeld(id) { throw Busy(message: busyMessage) }
        return try await worker.agentPlace(id, revision: revision, from: url, version: version)
    }
}
