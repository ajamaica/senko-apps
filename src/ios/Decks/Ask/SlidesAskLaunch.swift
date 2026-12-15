import Foundation

/// Where the Slides panel's chat and pictures come from: the document's own chat (ViewModelCache) and the managed
/// senko-image path; in DEBUG with `-slidesAskFake YES|PICTURE|PICTURE_SLOW` (UI tests, screenshots), a scripted chat
/// model and the ember test picture; with `NOMODEL`, a chat with no model set up.
@MainActor
enum SlidesAskLaunch {
    /// The panel's chat for `ref`: the scripted one, or nil to leave EditorChatSession's own default.
    static func loadVM() -> ((DocumentRef) async -> AIChatViewModel)? {
        #if DEBUG
        if let mode = fakeMode {
            let picture = mode.hasPrefix("PICTURE")
            return ScriptedEditorChatProvider.loadVM(mode: mode, app: "slides", displayName: "Slides") {
                ScriptedEditorTurns.slides($0, picture: picture)
            }
        }
        #endif
        return nil
    }

    /// senko_image's pictures: the managed senko-image path, or the UI tests' ember picture.
    static func images() -> SlidesImageGenerator {
        #if DEBUG
        // PICTURE_SLOW holds the picture 75 s, longer than XCTest's 60 s wait for an idle app, so the screenshot tour can
        // catch Senko at work.
        if fakeMode == "PICTURE_SLOW" { return ScriptedSlidesImageGenerator(delay: .seconds(75)) }
        if fakeMode != nil { return ScriptedSlidesImageGenerator.uiTest }
        #endif
        return ManagedSlidesImageGenerator()
    }

    #if DEBUG
    /// `-slidesAskFake YES|PICTURE|PICTURE_SLOW|NOMODEL`.
    static var fakeMode: String? { ScriptedEditorChatProvider.launchValue("-slidesAskFake") }
    #endif
}

#if DEBUG
extension ScriptedEditorTurns {
    /// Slides' UI-test answer, as the old Slides UI-test runner gave it. A new message gets a senko_slides
    /// edit adding a text box saying "Senko" on the current slide (`picture` false) or a senko_image call for a mountain
    /// (true); the tool's result gets one line saying what it did.
    static func slides(_ messages: [AgentMessage], picture: Bool) -> [AgentStreamEvent] {
        if answered(messages) {
            return say(picture ? ["I added a picture ", "of a mountain."] : ["I added a text box ", "that says Senko."])
        }
        if picture {
            return call(SlidesAsk.imageToolName, ["prompt": "A mountain at dawn", "size": "1536x1024"], idPrefix: "slides-")
        }
        return call(SlidesAsk.toolName, ["action": "edit", "commands": "[{\"id\":\"insert.textBox\",\"params\":{\"text\":\"Senko\",\"rect\":[80,80,320,60]}}]"],
                    idPrefix: "slides-")
    }
}
#endif
