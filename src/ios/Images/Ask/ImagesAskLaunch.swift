import Foundation

/// Photos in the chat list (phase 4 plan, "Chat-list routing"): a chat that belongs to an image lists `senko_images` and
/// `senko_picture` while the image is closed, and a tap on it opens the image in Photos with the Ask Senko panel.
/// Registered at app start.
@MainActor
enum ImagesEditorDocuments {
    static let kind = "photos"

    /// The image a document chat asked for with the panel (the latest tap wins). The Images library of the window that
    /// claims the request takes it as it opens the image (ImagesLibraryView.consumeInbox), so no other window's editor
    /// sees it and a later manual open never pops the panel.
    private static var pendingAsk: ImagesProjectID?

    static func register() {
        EditorDocumentCatalog.register(kind: kind, stubTools: [ImagesAsk.tool, ImagesAsk.pictureTool]) { open($0) }
    }

    /// Shows the image `ref` names, with the panel open. The image is found by its project id (the `.pcraft` file name in
    /// the Images store), so a rename keeps working. False when no image has that id any more (the row then opens as a
    /// plain chat). `root` (tests) stands in for the app's Images store, and `show` for asking this window's Images
    /// presenter for the file.
    static func open(_ ref: DocumentRef, in root: URL? = nil, show: ((URL) -> Void)? = nil) -> Bool {
        guard ref.kind == kind, let uuid = UUID(uuidString: ref.id) else { return false }
        let id = ImagesProjectID(uuid)
        let url = ImagesStore(root: root ?? ImagesStore.applicationRoot()).projectURL(id)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        pendingAsk = id
        if let show { show(url) } else { DeepLinkCoordinator.shared.requestImageProject(url) }
        return true
    }

    /// The library opening image `id` from its inbox takes the panel request a document chat left for it: true once.
    /// Any other image's request is dropped (it was for a tap this open replaced).
    static func takeAskRequest(for id: ImagesProjectID) -> Bool {
        defer { pendingAsk = nil }
        return pendingAsk == id
    }
}

/// Where the Photos panel's chat and pictures come from: the image's own chat (ViewModelCache) and the managed
/// senko-image path; in DEBUG with `-imagesAskFake YES|PICTURE|PICTURE_SLOW` (UI tests, screenshots), a scripted chat
/// model and the ember test picture; with `NOMODEL`, a chat with no model set up.
@MainActor
enum ImagesAskLaunch {
    /// The panel's chat for `ref`: the scripted one, or nil to leave EditorChatSession's own default.
    static func loadVM() -> ((DocumentRef) async -> AIChatViewModel)? {
        #if DEBUG
        if let mode = fakeMode {
            let picture = mode.hasPrefix("PICTURE")
            return ScriptedEditorChatProvider.loadVM(mode: mode, app: "images", displayName: "Photos") {
                ScriptedEditorTurns.images($0, picture: picture)
            }
        }
        #endif
        return nil
    }

    /// senko_picture's pictures: the managed senko-image path, or the UI tests' ember picture.
    static func pictures() -> ImagesPictureGenerator {
        #if DEBUG
        // PICTURE_SLOW holds the picture 75 s, longer than XCTest's 60 s wait for an idle app, so the screenshot tour can
        // catch Senko at work.
        if fakeMode == "PICTURE_SLOW" { return ScriptedImagesPictureGenerator(delay: .seconds(75)) }
        if fakeMode != nil { return ScriptedImagesPictureGenerator.uiTest }
        #endif
        return ManagedImagesPictureGenerator()
    }

    #if DEBUG
    /// `-imagesAskFake YES|PICTURE|PICTURE_SLOW|NOMODEL`.
    static var fakeMode: String? { ScriptedEditorChatProvider.launchValue("-imagesAskFake") }
    #endif
}

/// Holds the editor's model for the editor's lifetime and drops its Ask host when the editor's state goes away (the
/// full-screen cover dismissed), never when something only covers it (a sheet, the AI consent prompt). ImagesEditorHost
/// holds the editor strongly, so without this a dismissal that skipped `close()` would leak both (as DeckAskTeardown).
@MainActor
final class ImagesAskTeardown {
    var model: ImagesEditorModel?

    nonisolated init() {}

    isolated deinit { model?.dropAsk() }
}

#if DEBUG
extension ScriptedEditorTurns {
    /// Photos' UI-test answer, as the old imagesUITestRunner gave it. A new message gets a senko_images edit adding a new
    /// empty layer (`picture` false), or a senko_picture call (true): a selection fill when the request's note carries the
    /// chip, else a new picture. The tool's result gets one line saying what it did.
    static func images(_ messages: [AgentMessage], picture: Bool) -> [AgentStreamEvent] {
        if answered(messages) { return say(picture ? ["I added a picture ", "as a new layer."] : ["I added ", "a new layer."]) }
        guard picture else {
            return call(ImagesAsk.toolName, ["action": "edit", "commands": "[{\"id\":\"layer.new.layer\",\"params\":{}}]"], idPrefix: "images-")
        }
        // The latest context note names a selection (the chip was on: ImagesEditorHost.contextNote's "Selected: " line).
        let fill = latestNote(messages)?.contains("\nSelected: ") == true
        return call(ImagesAsk.pictureToolName, ["prompt": fill ? "A small red flower" : "A mountain at dawn", "mode": fill ? "selection" : "new"],
                    idPrefix: "images-")
    }
}
#endif
