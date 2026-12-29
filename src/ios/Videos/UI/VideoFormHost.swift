import SwiftUI

// The view an open form is in, whichever host shows it, and what its rows read there: where they are, the drafts and the way
// to close. Which form is open is in VideoForms.swift.

extension EnvironmentValues {
    /// Closes the form (it applied, or what it edits went). A Videos form calls this, never `dismiss`, which in the panel or
    /// the inspector would close the editor.
    @Entry var videoFormClose: @MainActor @Sendable () -> Void = {}
    /// Where the form is shown (`VideosModel.formHostIsLive`).
    @Entry var videoFormHost: StudioPanelPlacement = .inPlace
    /// Whether a field that loses the keyboard was left (`VideosModel.fieldWasLeft`).
    @Entry var videoFormFieldLeft: @MainActor @Sendable () -> Bool = { true }
    /// The form drafts of the open form (`VideoFormDraft`).
    @Entry var videoFormDrafts: VideoFormDrafts? = nil
    /// The draft session the form belongs to (`VideoFormDrafts`).
    @Entry var videoFormDraftSession = ""
    /// What the values of the fields here belong to, where that can change under them: a clip, an effect, a mask, a transition.
    /// It is in the key of what is typed (`VideoFormDrafts.typingKey`), so text typed for one never goes to the next.
    @Entry var videoFormOwner = ""
}

/// A form's `@State` that survives the form moving between the panel, the inspector and a sheet: its value lives in the editor's
/// `VideoFormDrafts` under the form's session, falling back to plain view state where there is none (previews, tests).
@MainActor @propertyWrapper
struct VideoFormDraft<Value>: DynamicProperty {
    @Environment(\.videoFormDrafts) private var drafts
    @Environment(\.videoFormDraftSession) private var session
    @State private var local: Value
    private let key: String

    init(wrappedValue: Value, _ key: String) {
        _local = State(initialValue: wrappedValue)
        self.key = key
    }
    private var scoped: String { "\(session)/\(key)" }
    var wrappedValue: Value {
        get { drafts?.value(for: scoped, as: Value.self) ?? local }
        nonmutating set { if let drafts { drafts.set(scoped, newValue) } else { local = newValue } }
    }
    var projectedValue: Binding<Value> { Binding(get: { wrappedValue }, set: { wrappedValue = $0 }) }
}

/// The open form over what it was opened from, one view for the shell's panel, the inspector and a sheet: the Clip list or
/// the project's summary (`base`), Editing tools, their page, and the command's form. What waits under a form stays alive,
/// so closing the form goes back to the same place in it.
struct VideoForms<Base: View>: View {
    let model: VideosModel
    let host: StudioPanelPlacement
    let importTimeline: () -> Void
    let relink: (Int64, Bool) -> Void
    @ViewBuilder let base: Base

    var body: some View {
        ZStack(alignment: .top) {
            base.modifier(VideoFormUnder(covered: model.formOpen)).modifier(session(VideoFormDrafts.clip))
            if model.toolsOpen { tools.modifier(VideoFormUnder(covered: model.selectedCommand != nil)) }
            if let command = model.selectedCommand {
                VideoCommandForm(command: command, model: model).id(command.id).modifier(session(command.id))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SenkoColor.paper)
        .environment(\.videoFormHost, host)
        .environment(\.videoFormFieldLeft) { model.fieldWasLeft(in: host) }
    }

    private var tools: some View {
        ZStack(alignment: .top) {
            VideoAdvancedTools(model: model, importTimeline: importTimeline, relink: relink)
                .modifier(VideoFormUnder(covered: model.toolsPage != nil))
            if let page = model.toolsPage {
                VideoToolsPageView(page: page, model: model).id(page).modifier(VideoFormUnder(covered: model.toolsCommand != nil))
            }
            if let command = model.toolsCommand {
                VideoCommandForm(command: command, model: model).id(command.id)
                    .environment(\.videoAdvanced, true).modifier(session(VideoFormDrafts.tools(command)))
            }
        }
        .modifier(session(VideoFormDrafts.tools))
    }

    private func session(_ id: String) -> VideoFormSession { VideoFormSession(model: model, id: id) }
}

/// What waits under an open form: out of sight and reach.
private struct VideoFormUnder: ViewModifier {
    let covered: Bool
    func body(content: Content) -> some View {
        content.opacity(covered ? 0 : 1).disabled(covered).allowsHitTesting(!covered).accessibilityHidden(covered)
    }
}

/// A form's drafts, and its way to close itself. The inner one counts: a command over Editing tools has its own.
private struct VideoFormSession: ViewModifier {
    let model: VideosModel
    let id: String
    func body(content: Content) -> some View {
        let model = model, id = id
        content.environment(\.videoFormDrafts, model.drafts).environment(\.videoFormDraftSession, id)
            .environment(\.videoFormClose) { model.closeForm(id) }
    }
}
