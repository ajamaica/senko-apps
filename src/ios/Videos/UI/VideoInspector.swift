import SwiftUI

/// The wide inspector's tabs as the shared EditorPanelTabs draws them (ids `videos.inspector.tab.*`).
extension VideoInspectorTab: Identifiable, EditorPanelTab {
    var id: String { rawValue }
    var title: String {
        switch self {
        case .media: String(localized: "Media")
        case .properties: String(localized: "Properties")
        case .history: String(localized: "History")
        }
    }
    var symbol: String {
        switch self {
        case .media: "photo.on.rectangle"
        case .properties: "slider.horizontal.3"
        case .history: "clock.arrow.circlepath"
        }
    }
    var testID: String { "videos.inspector.tab.\(rawValue)" }
}

/// The media list (a sheet) and the selected clip's actions (the shell's panel); both are inspector tabs in wide.
enum VideoPanel: String { case media, clip }

/// Where the open form goes, and which inspector tab wide shows.
enum VideoInspectorRules {
    /// The shell's panel in compact and tabletop, the inspector beside the preview in wide, a sheet in landscape. The
    /// project's settings aren't a tool of the timeline: a sheet wherever there is no inspector.
    static func placement(form: String?, mode: VideosLayoutMode) -> StudioPanelPlacement {
        switch mode {
        case .wide: .inspector
        case .landscape: .sheet
        case .compact, .tabletop: form == "sequence.settings" ? .sheet : .inPlace
        }
    }

    /// The tab a project opens on (once, as it opens; never on a fold, unfold or rotation): the tab last chosen for this
    /// project in this session (`saved`), else Media for a project with no clips yet (its import row), else Properties.
    static func initialTab(hasClips: Bool, saved: VideoInspectorTab?) -> VideoInspectorTab {
        saved ?? (hasClips ? .properties : .media)
    }

    /// A panel's inspector tab: Media for the media list, Properties for the clip.
    static func tab(for panel: VideoPanel) -> VideoInspectorTab { panel == .media ? .media : .properties }

    /// The tab on entering wide: an open History sheet becomes the History tab, a form or Editing tools Properties,
    /// Media or Clip its tab (`panel`); with nothing up the tab is kept.
    static func tabEnteringWide(current: VideoInspectorTab, history: Bool, form: Bool, panel: VideoPanel?) -> VideoInspectorTab {
        if history { return .history }
        if form { return .properties }
        return panel.map(tab(for:)) ?? current
    }
}

/// The wide arrangement's inspector (`videos.inspector`), 320 points beside the monitor: Media | Properties | History over
/// the chosen tab's content. Media is the media list (`videos.mediaColumn.*`); Properties the open form, Editing tools,
/// the selected clip or the project's summary; History the shared list (`videos.history.row.<n>`). The tab lives on the
/// model, so a fold or rotation keeps it.
struct VideoInspector<Media: View, Properties: View>: View {
    @Bindable var model: VideosModel
    /// A form is open: History waits for it, as the phone's ⋯ menu does.
    let formOpen: Bool
    @ViewBuilder let media: () -> Media
    @ViewBuilder let properties: () -> Properties

    var body: some View {
        VStack(spacing: 0) {
            EditorPanelTabs(tabs: VideoInspectorTab.allCases, selection: $model.inspectorTab)
                .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
            Divider()
            Group {
                switch model.inspectorTab {
                case .media: media()
                case .properties: properties()
                case .history:
                    ScrollView {
                        EditorHistoryList(rows: model.historyRows, idPrefix: "videos.history", baseSymbol: "film",
                                          enabled: !model.historyLocked && !formOpen) { model.jumpHistory(to: $0) }
                            .padding(.horizontal, 8).padding(.vertical, 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(SenkoColor.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.inspector")
    }
}

// MARK: - Forms

extension EnvironmentValues {
    /// Closes the form (it applied, or what it edits went). A Videos form calls this, never `dismiss`, which in the panel or
    /// the inspector would close the editor.
    @Entry var videoFormClose: @MainActor @Sendable () -> Void = {}
    /// Where the form is shown (`VideosModel.formHostIsLive`).
    @Entry var videoFormHost: StudioPanelPlacement = .inPlace
    /// The form drafts of the open form (`VideoFormDraft`).
    @Entry var videoFormDrafts: VideoFormDrafts? = nil
    /// The draft session the form belongs to (`VideoFormDrafts`).
    @Entry var videoFormDraftSession = ""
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
            base.modifier(VideoFormUnder(covered: model.formOpen))
            if model.toolsOpen { tools.modifier(VideoFormUnder(covered: model.selectedCommand != nil)) }
            if let command = model.selectedCommand {
                VideoCommandForm(command: command, model: model).id(command.id).modifier(session(command.id))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SenkoColor.paper)
        .environment(\.videoFormHost, host)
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
