import Foundation

/// `senko-sheets` for the guest shell (R4). Called from SheetsTool on the guest thread; the
/// command (`SheetsCommand`) runs on the main actor, so it shares an open editor's lane. Writes
/// (edit, create, export) ask for the Sheets permission first, as `senko-docs` asks for Documents.
@objc public final class SheetsOffloadBridge: NSObject {
    static let tool = SheetsCommand.tool
    private static let outputFlags: Set<String> = ["--compact", "-q", "--quiet"]

    /// The kernel hands absolute arguments over as host paths; the command speaks guest paths.
    private static func guestArguments(_ args: [String]) -> [String] {
        args.map { DocsOffloadBridge.guestArgumentForSheets($0) }
    }

    /// One invocation. `args` excludes argv[0]; `stdin` is what the guest piped in, if anything.
    /// Returns `["exit": Int, "json": envelope]`, or `["exit": 0, "help": text]`.
    ///
    /// Blocks the guest thread while the work runs on the main actor (as DocsOffloadBridge); the
    /// wait for a permission decision is bounded, after which the write is denied and never runs.
    @objc public static func run(args rawArgs: [String], stdin: String?, fsContext: UInt64) -> NSDictionary {
        let runtime = RustNativeInvocation.current
        let args = runtime == nil ? guestArguments(rawArgs) : rawArgs
        let sessionId = runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for: fsContext)
        let invocation = DocsOffloadBridge.Invocation(timeout: DocsOffloadBridge.decisionTimeout)
        Task.detached { @MainActor in
            invocation.finish(await handle(args, sessionId: sessionId, env: environment(stdin: stdin, sessionId: sessionId, runtime: runtime),
                                           proceed: { runtime?.isCancelled != true && invocation.proceed() }, abandoned: { invocation.isAbandoned || runtime?.isCancelled == true }))
        }
        if let result = invocation.wait() { return result }
        if SheetsCommand.isWrite(args) { return denial(args, timedOut) }
        return ["exit": 1, "json": NativeTool.failure(tool, action(args), code: SheetsCommand.Code.engine.rawValue, DocsOffloadBridge.busyMessage)]
    }

    /// Checks the Sheets permission for a write (reads never ask), then runs the command if
    /// `proceed` still allows it.
    @MainActor static func handle(_ args: [String], sessionId: String?, env: SheetsCommandEnvironment,
                                  proceed: () -> Bool = { true },
                                  abandoned: @escaping @MainActor () -> Bool = { false }) async -> NSDictionary {
        // agent.md "Order of checks": the arguments and the path before the permission.
        if let refused = SheetsCommand.preflight(args, env: env), let code = refused.code {
            return ["exit": Int(refused.exit), "json": NativeTool.failure(tool, refused.action, code: code, refused.message ?? "")]
        }
        if SheetsCommand.isWrite(args) {
            let permission = await checkPermission(([tool] + args).joined(separator: " "), sessionId: sessionId, abandoned: abandoned)
            // agent.md's two texts, word for word: a request that timed out, or any other denial.
            if case .denied(let message) = permission {
                return denial(args, message.contains("timed out") || message == timedOut ? timedOut : SheetsCommand.denied)
            }
        }
        guard proceed() else { return denial(args, timedOut) }
        let output = await SheetsCommand.run(args, env: env)
        if let code = output.code {
            return ["exit": Int(output.exit), "json": NativeTool.failure(tool, output.action, code: code, output.message ?? "")]
        }
        guard let data = output.data else { return ["exit": Int(output.exit), "help": output.message ?? SheetsCommand.help] }
        return ["exit": Int(output.exit), "json": NativeTool.envelope(tool, output.action, data)]
    }

    static let timedOut = SheetsCommand.timedOut

    /// The app's `senko-sheets` environment: the Documents folder and the open Sheets editors.
    /// `--commands-file` is read as `senko-docs` reads its input files (`DocsOffloadBridge.readText`:
    /// a regular UTF-8 file of at most 1 MiB, inside the chat's own folders and the mounts).
    @MainActor static func environment(documentsDir: URL = OfficeEnvironment.documentsURL, stdin: String?,
                                       sessionId: String?, runtime: RustNativeInvocation? = nil) -> SheetsCommandEnvironment {
        SheetsCommandEnvironment(documentsDir: documentsDir,
                                 openWorkbook: { OfficeOpenDocuments.sheetModel(for: $0) },
                                 isClaimed: { OfficeOpenDocuments.isSheetOpen($0) },
                                 isClosing: { OfficeOpenDocuments.isSheetClosing($0) },
                                 readInput: { path in
                                     DocsOffloadBridge.hostPath(forGuest: path, sessionId: sessionId, runtime: runtime).flatMap {
                                         DocsOffloadBridge.readText($0, roots: DocsOffloadBridge.allowedRoots(sessionId: sessionId, runtime: runtime))
                                     }
                                 },
                                 stdin: stdin,
                                 showInEditor: { url in show(url, from: sessionId) })
    }

    @MainActor static func show(_ url: URL, from session: String? = nil, coordinator: DeepLinkCoordinator? = nil) -> DocsShowResult {
        if OfficeOpenDocuments.sheetModel(for: url) != nil { return .alreadyOpen }
        if OfficeOpenDocuments.current != nil || OfficeOpenDocuments.openSheets > 0 { return .busy }
        if DocsOffloadBridge.appIsCovered(for: session) { return .covered }
        (coordinator ?? .shared).requestDocument(url, from: session)
        return .shown
    }

    private static func action(_ args: [String]) -> String {
        args.first { !outputFlags.contains($0) } ?? "unknown"
    }

    /// agent.md: a denied permission is `permission`, exit 1.
    private static func denial(_ args: [String], _ message: String) -> NSDictionary {
        ["exit": 1, "json": NativeTool.failure(tool, action(args), code: SheetsCommand.Code.permission.rawValue, message)]
    }

    /// One prompt at a time: a second request would replace the first one's prompt.
    @MainActor private static var permissionQueue: Task<Void, Never>?

    @MainActor private static func checkPermission(_ command: String, sessionId: String?,
                                                   abandoned: @escaping @MainActor () -> Bool) async -> PermissionResult {
        let previous = permissionQueue
        let check = Task { @MainActor in
            await previous?.value
            if abandoned() { return PermissionResult.denied(timedOut) }
            return await OffloadPermissionManager.shared.checkPermission(for: tool, sessionId: sessionId, fullCommand: command)
        }
        permissionQueue = Task { _ = await check.value }
        return await check.value
    }
}
