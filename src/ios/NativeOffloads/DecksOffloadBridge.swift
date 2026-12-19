import Foundation
import UIKit

@objc public final class DecksOffloadBridge: NSObject {
    static let tool = "senko-slides"
    static let help = """
    senko-slides — editable DeckCraft presentations
      list
      create --name TITLE
      inspect PROJECT [--slide N]
      tools PROJECT [--filter TEXT]
      query PROJECT --id QUERY [--params JSON]
      edit PROJECT --ops GUEST_JSON_FILE --revision REVISION --version VERSION
      place PROJECT --file GUEST_IMAGE_PATH --revision REVISION --version VERSION [--slide N] [--rect x,y,w,h]
      export PROJECT --format pptx|potx|ppsx|deckcraft|pdf|png|jpeg|outline --out GUEST_PATH [--options JSON]
      open PROJECT
    PROJECT is a UUID, /var/senko/shared/Presentations/UUID.deckcraft, or a
    presentation's file in /var/senko/shared/Documents (NAME.deckcraft).
    Inspect before editing and use its revision AND version. Write an array of
    {id,params} with file_write, using tools (with --filter) for real IDs/availability.
    Use place to embed a PNG/JPEG/GIF/WebP image from the sandbox onto a slide (1-based
    --slide, optional --rect x,y,w,h in points). Reinspect after stale errors.
    Queries do not edit. Each edit/place batch is one native undo step and atomically
    saves. Paste the returned slide-project card exactly. Writes require the Slides permission.
    """
    @MainActor private static var permissionQueue: Task<Void, Never>?
    @objc public static func run(args: [String], fsContext: UInt64) -> NSDictionary {
        if args.isEmpty || args.first == "help" || args.contains("--help") { return ["exit":0,"help":help] }
        let runtime = RustNativeInvocation.current
        let session = runtime != nil ? runtime?.sessionID : SenkoFsRouter.shared.sid(for: fsContext)
        let invocation = DocsOffloadBridge.Invocation(timeout: DocsOffloadBridge.decisionTimeout)
        Task { @MainActor in
            let action = args.first ?? "unknown"
            if ["create","edit","place","export"].contains(action) {
                let previous = permissionQueue
                let check = Task { @MainActor in
                    await previous?.value
                    guard !invocation.isAbandoned, runtime?.isCancelled != true else { return PermissionResult.denied("Permission request expired. Nothing was written.") }
                    return await OffloadPermissionManager.shared.checkPermission(for: tool, sessionId: session, fullCommand: ([tool]+args).joined(separator:" "), timeout: invocation.remainingTime)
                }
                permissionQueue = Task { _ = await check.value }
                if case .denied(let message) = await check.value { invocation.finish(failure(action,"authorization_denied",message,exit:3)); return }
            }
            guard runtime?.isCancelled != true, invocation.proceed() else { invocation.finish(failure(action, "cancelled", "Command cancelled.")); return }
            invocation.finish(await execute(args, session: session, runtime: runtime))
        }
        return invocation.wait() ?? failure(args.first ?? "unknown","busy","Senko is busy; try again.")
    }
    @MainActor private static func execute(_ args: [String], session: String?, runtime: RustNativeInvocation? = nil) async -> NSDictionary {
        let args = args.map { argument -> String in
            guard runtime == nil, argument.hasPrefix("/") else { return argument }
            var roots = MountedFoldersManager.shared.entries.compactMap { entry -> (host:String,guest:String)? in
                MountedFoldersManager.shared.resolvedURL(forName:entry.name).map { ($0.path,"/var/senko/mounts/" + entry.name) }
            }
            roots += [(AIChatViewModel.senkoSharedPersistentDir.path,AIChatViewModel.senkoSharedLinuxDir),(AIChatViewModel.senkoMemoryPersistentDir.path,AIChatViewModel.senkoMemoryLinuxDir),(AIChatViewModel.senkoSkillsPersistentDir.path,AIChatViewModel.senkoSkillsLinuxDir)]
            return SenkoFsRouter.shared.guestPath(forHost:argument) ?? DocsOffloadBridge.guestPath(argument,roots:roots)
        }
        let action = args[0]
        do {
            let parsed = try DeckArguments(Array(args.dropFirst()))
            let worker = DeckWorker.shared
            let output: DeckValue
            switch action {
            case "list": try parsed.allow([]); output = try await worker.agentList()
            case "create": try parsed.allow(["name"]); output = try await worker.agentCreate(parsed.required("name"))
            case "inspect":
                try parsed.allow(["slide"],project:true)
                let slide: Int? = try parsed.flags["slide"].map { raw in
                    guard let n = Int(raw), n >= 1 else { throw DeckSession.Failure(message:"--slide must be a whole number starting at 1.") }
                    return n
                }
                output = try await worker.agentRead(parsed.project(),action:action,slide:slide)
            case "tools":
                try parsed.allow(["filter"],project:true)
                output = try await worker.agentRead(parsed.project(),action:action,filter:parsed.flags["filter"])
            case "query":
                try parsed.allow(["id","params"],project:true)
                output = try await worker.agentRead(parsed.project(),action:action,query:parsed.required("id"),params:parsed.flags["params"].map { try JSONDecoder().decode(DeckValue.self,from:Data($0.utf8)) } ?? .object([:]))
            case "edit":
                try parsed.allow(["ops","revision","version"],project:true)
                guard let revision = UInt64(try parsed.required("revision")) else { throw DeckSession.Failure(message:"Use the revision from inspect.") }
                let guest = try parsed.required("ops")
                guard let host = DocsOffloadBridge.hostPath(forGuest:guest,sessionId:session, runtime:runtime),
                      let text = DocsOffloadBridge.readText(host,roots:DocsOffloadBridge.allowedRoots(sessionId:session, runtime:runtime)), text.utf8.count <= 16 << 20 else { throw DeckSession.Failure(message:"Choose a readable editing file in the sandbox.") }
                let ops = try JSONDecoder().decode(DeckValue.self,from:Data(text.utf8))
                output = try await worker.agentEdit(parsed.project(),revision:revision,expectedVersion:parsed.required("version"),ops:ops)
            case "place":
                try parsed.allow(["file","revision","version","slide","rect"],project:true)
                guard let revision = UInt64(try parsed.required("revision")) else { throw DeckSession.Failure(message:"Use the revision from inspect.") }
                let guest = try parsed.required("file")
                guard let host = DocsOffloadBridge.hostPath(forGuest:guest,sessionId:session,runtime:runtime),
                      let bytes = DocsOffloadBridge.readBytes(host,roots:DocsOffloadBridge.allowedRoots(sessionId:session,runtime:runtime),maxBytes:20 << 20),
                      !bytes.isEmpty else { throw DeckSession.Failure(message:"Choose a readable image file of at most 20 MiB in the sandbox.") }
                let slide: Int? = try parsed.flags["slide"].map { raw in
                    guard let n = Int(raw), n >= 1 else { throw DeckSession.Failure(message:"--slide must be a whole number starting at 1.") }
                    return n
                }
                let rect: [Double]? = try parsed.flags["rect"].map { raw in
                    let parts = raw.split(separator:",").compactMap { Double($0.trimmingCharacters(in:.whitespaces)) }
                    guard parts.count == 4, parts.allSatisfy(\.isFinite), parts[2] > 0, parts[3] > 0 else {
                        throw DeckSession.Failure(message:"--rect must be x,y,w,h with positive width and height.")
                    }
                    return parts
                }
                let fileName = URL(fileURLWithPath:host).lastPathComponent
                output = try await worker.agentPlace(parsed.project(),revision:revision,expectedVersion:parsed.required("version"),fileName:fileName,imageBytes:bytes,slide:slide,rect:rect)
            case "export":
                try parsed.allow(["format","out","options"],project:true)
                let guest = try parsed.required("out")
                guard !DocsOffloadBridge.isLocked(guest,sessionId:session, runtime:runtime),let host = DocsOffloadBridge.hostPath(forGuest:guest,sessionId:session, runtime:runtime, writing:true) else { throw DeckSession.Failure(message:"Choose an export path in the sandbox.") }
                let url = URL(fileURLWithPath:host)
                // Other formats may go to Documents; a .deckcraft there would replace or add a presentation.
                let inLibrary = url.standardizedFileURL.path.hasPrefix(try DeckWorker.root().standardizedFileURL.path + "/")
                guard !guest.hasPrefix(DeckWorker.agentPrefix), !(inLibrary && url.pathExtension.lowercased() == DeckWorker.fileExtension) else { throw DeckSession.Failure(message:"Export a .deckcraft file outside the Documents folder.") }
                let options = try parsed.flags["options"].map { try JSONDecoder().decode(DeckValue.self,from:Data($0.utf8)) } ?? .object([:])
                let bytes = try await worker.agentExport(parsed.project(),format:parsed.required("format"),options:options)
                guard runtime?.isCancelled != true else { throw CancellationError() }
                try ImagesStore.writeExport(bytes,to:url)
                output = .object(["path":.string(guest)])
            case "open":
                try parsed.allow([],project:true)
                guard UIApplication.shared.applicationState == .active else { throw DeckSession.Failure(message:"Bring Senko to the foreground before opening slides.") }
                let id = try parsed.project(); _ = try await worker.agentRead(id,action:"inspect")
                NotificationCenter.default.post(.senkoDecksOpen(id,from:session))
                output = .object(["project":.string(id.uuidString),"status":.string("requested")])
            default: throw DeckSession.Failure(message:help)
            }
            if ["edit","place","create"].contains(action) { NotificationCenter.default.post(name:.senkoDecksChanged,object:nil) }
            return ["exit":0,"json":NativeTool.envelope(tool,action,try JSONSerialization.jsonObject(with:output.data()))]
        } catch { return failure(action,error.localizedDescription.hasPrefix("stale_revision") ? "stale_revision" : "invalid_args",error.localizedDescription) }
    }
    private static func failure(_ action:String,_ code:String,_ message:String,exit:Int=1)->NSDictionary { ["exit":exit,"json":NativeTool.failure(tool,action,code:code,message)] }
}

private struct DeckArguments {
    var flags:[String:String]=[:]
    var positions:[String]=[]
    init(_ args:[String]) throws {
        var index=0
        while index<args.count {
            if args[index].hasPrefix("--") {
                let key=String(args[index].dropFirst(2));guard index+1<args.count,flags[key]==nil,!args[index+1].hasPrefix("--") else { throw DeckSession.Failure(message:"Invalid option \(args[index]).") }
                flags[key]=args[index+1];index+=2
            } else { positions.append(args[index]);index+=1 }
        }
    }
    func required(_ key:String)throws->String { guard let value=flags[key],!value.isEmpty else {throw DeckSession.Failure(message:"Missing --\(key).")};return value }
    func allow(_ keys:Set<String>,project:Bool=false)throws { guard Set(flags.keys).isSubset(of:keys),positions.count==(project ? 1:0) else {throw DeckSession.Failure(message:"Invalid arguments.")} }
    func project()throws->UUID {
        guard positions.count==1 else {throw DeckSession.Failure(message:"Choose a presentation UUID or managed presentation path.")}
        let prefix=DeckWorker.agentPrefix,suffix=".deckcraft"
        var value=positions[0]
        if value.hasPrefix(prefix),value.hasSuffix(suffix) {value=String(value.dropFirst(prefix.count).dropLast(suffix.count))}
        // A presentation file in the shared Documents folder carries its id.
        else if value.hasPrefix(AIChatViewModel.senkoSharedLinuxDir+"/"),value.lowercased().hasSuffix(suffix),
                let id=DeckWorker.projectID(of:AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent(String(value.dropFirst(AIChatViewModel.senkoSharedLinuxDir.count+1)))) {return id}
        guard let id=UUID(uuidString:value) else {throw DeckSession.Failure(message:"Choose a presentation UUID or managed presentation path.")};return id
    }
}
