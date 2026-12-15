import Foundation

/// Videos in the chat list (phase 4 plan, "Chat-list routing"): a chat that belongs to a video project lists
/// `senko_videos` while the project is closed, and a tap on it opens the project in Videos with the Ask Senko panel.
/// Registered at app start.
@MainActor
enum VideosEditorDocuments {
    static let kind = "videos"

    static func register() {
        EditorDocumentCatalog.register(kind: kind, stubTools: [VideosAsk.tool]) { open($0) }
    }

    /// Shows the project `ref` names, with the panel open. The project is found by its id (its folder's name in the Videos
    /// library), so a rename keeps working. False when no project has that id any more (the row then opens as a plain
    /// chat). The request goes to one window: the one whose Videos presenter claims it (`DeepLinkCoordinator`) hands it to
    /// its own screen's model (`VideosModel.openFromChat`); no other window's editor sees it. `library` (tests) stands in
    /// for the app's Videos library, and `show` for that request.
    static func open(_ ref: DocumentRef, in library: URL? = nil, show: ((UUID) -> Void)? = nil) -> Bool {
        guard ref.kind == kind, let id = UUID(uuidString: ref.id),
              let folder = library ?? (try? VideosWorker.directory()) else { return false }
        let file = folder.appendingPathComponent(id.uuidString).appendingPathComponent("project.fcproj")
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        if let show { show(id) } else { DeepLinkCoordinator.shared.requestVideoProject(id) }
        return true
    }
}

/// Where the Videos panel's chat comes from: the project's own chat (ViewModelCache); in DEBUG with
/// `-videosAskFake YES|slow|long` (UI tests, screenshots), a scripted chat model (`slow`: 2 s between the script's events
/// and a fade out after the fade in, so a test acts between Senko's two steps; `long`: a reply of many lines); with
/// `NOMODEL`, a chat with no model set up.
@MainActor
enum VideosAskLaunch {
    /// The panel's chat for `ref`: the scripted one, or nil to leave EditorChatSession's own default.
    static func loadVM() -> ((DocumentRef) async -> AIChatViewModel)? {
        #if DEBUG
        if let mode = fakeMode {
            let long = mode == "long", slow = mode == "slow"
            return ScriptedEditorChatProvider.loadVM(mode: mode, app: "videos", displayName: "Videos",
                                                     delay: slow ? .seconds(2) : .milliseconds(250)) {
                ScriptedEditorTurns.videos($0, long: long, fadeOut: slow)
            }
        }
        #endif
        return nil
    }

    #if DEBUG
    /// `-videosAskFake YES|slow|long|NOMODEL`.
    static var fakeMode: String? { ScriptedEditorChatProvider.launchValue("-videosAskFake") }
    #endif
}

/// Holds the editor's model for the screen's lifetime and drops its Ask host when the screen's state goes away (the
/// full-screen cover dismissed without Done). VideosEditorHost holds the editor strongly, so without this the two would
/// leak (as ImagesAskTeardown).
@MainActor
final class VideosAskTeardown {
    var model: VideosModel?

    nonisolated init() {}

    isolated deinit { model?.dropAsk() }
}

#if DEBUG
extension ScriptedEditorTurns {
    /// Videos' UI-test answer, as the old videosUITestRunner gave it: a new message gets a senko_videos edit putting a fade
    /// into the first clip on V1 (from the context note's clip list); the tool's result gets "I added a fade at the start."
    /// (`long`: fourteen lines, a reply that fills the panel). `fadeOut`: a second edit, a fade out of the same clip, comes
    /// between the two ("I added a fade in and out.").
    static func videos(_ messages: [AgentMessage], long: Bool, fadeOut: Bool = false) -> [AgentStreamEvent] {
        let result = resultIDs(messages).first
        if let result, !(fadeOut && result.hasPrefix("videos-in-")) {
            if fadeOut { return say(["I added a fade ", "in and out."]) }
            guard long else { return say(["I added a fade ", "at the start."]) }
            return say((1...14).map { "Line \($0): the fade at the start eases the colour matte in over twelve frames.\n\n" }) // l10n-ok: a UI test script
        }
        let clip = latestNote(messages)?.split(separator: "\n").first { $0.hasPrefix("- clip ") && $0.contains(", V1,") }
            .flatMap { $0.dropFirst("- clip ".count).split(separator: ",").first }.map(String.init) ?? "0"
        let edge = result == nil ? "in" : "out"
        let commands = "[{\"id\":\"sequence.applyVideoTransition\",\"params\":{\"clip\":\(clip),\"edge\":\"\(edge)\"}}]"
        return call(VideosAsk.toolName, ["action": "edit", "commands": commands], idPrefix: "videos-\(edge)-")
    }
}
#endif
