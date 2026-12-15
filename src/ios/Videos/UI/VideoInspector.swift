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

/// The editor's two panels: the media list and the selected clip's actions (sheets on phones, inspector tabs in wide).
enum VideoPanel: String { case media, clip }

/// Where the editor's panels go (V4): wide windows show the tools, History, the forms and the Media and Clip panels in
/// the inspector beside the preview; the other arrangements show them as sheets. Share is a sheet everywhere.
enum VideoInspectorRules {
    enum Host: Equatable { case tools, history, command, share, panel }
    static func isSheet(_ host: Host, mode: VideosLayoutMode) -> Bool { mode != .wide || host == .share }

    /// What the Properties tab shows: the open form first (a command form, the Title and Transition panels among them),
    /// then Editing tools, then the selected clip's actions, else the project's summary (`VideoProjectSummary`).
    enum Properties: Hashable { case command, tools, clip, project }
    static func properties(command: Bool, tools: Bool, clip: Bool) -> Properties {
        command ? .command : tools ? .tools : clip ? .clip : .project
    }

    /// The tab a project opens on (once, as it opens; never on a fold, unfold or rotation): the tab last chosen for this
    /// project in this session (`saved`), else Media for a project with no clips yet (its import row), else Properties.
    static func initialTab(hasClips: Bool, saved: VideoInspectorTab?) -> VideoInspectorTab {
        saved ?? (hasClips ? .properties : .media)
    }

    /// A panel's inspector tab: Media for the media list, Properties for the clip.
    static func tab(for panel: VideoPanel) -> VideoInspectorTab { panel == .media ? .media : .properties }

    /// The tab on entering wide: an open History sheet becomes the History tab, a form or Editing tools Properties, a
    /// Media or Clip panel its tab (`panel`); with nothing up the tab is kept.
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
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.inspector")
    }
}

// MARK: - Forms outside a sheet

extension EnvironmentValues {
    /// Set by the wide inspector: what closing a form does there (there is no sheet to dismiss). Nil: the form is in a
    /// sheet or pushed in a navigation stack, and closing dismisses that.
    @Entry var videoFormClose: (@MainActor @Sendable () -> Void)? = nil
    /// The form drafts of the open form (`VideoFormDraft`).
    @Entry var videoFormDrafts: VideoFormDrafts? = nil
    /// The draft session the form belongs to: the open form's id, or Editing tools' pushed command.
    @Entry var videoFormDraftSession = ""
}

/// What a Videos form calls to close itself: the inspector's close in wide windows, else the sheet's (or the navigation
/// stack's) dismiss. Use it in place of `@Environment(\.dismiss)`, which in the inspector would close the editor.
@MainActor @propertyWrapper
struct VideoFormDismiss: DynamicProperty {
    @Environment(\.dismiss) private var system
    @Environment(\.videoFormClose) private var inline
    init() {}
    var wrappedValue: () -> Void {
        let system = system, inline = inline
        return { if let inline { inline() } else { system() } }
    }
}

/// The unsaved values of the open form, kept off its view: a layout change moves a form between its sheet and the
/// inspector (a new view), and the values typed so far go with it. Keys are `<form>/<name>`. `open` drops every other
/// form's values (the editor calls it whenever the open form changes, after the new form may already have written its
/// own), so a form opened again starts fresh.
@MainActor @Observable
final class VideoFormDrafts {
    private var values: [String: Any] = [:]

    func open(_ form: String?) {
        guard let form else { values = [:]; typing = [:]; return }
        values = values.filter { $0.key.hasPrefix(form + "/") }
        typing = typing.filter { $0.key.hasPrefix(form + "/") }
    }
    func remove(_ key: String) { values[key] = nil }
    /// Drops every value under `prefix` (a popped form's `<session>/`).
    func drop(prefix: String) { values = values.filter { !$0.key.hasPrefix(prefix) } }

    // MARK: Typing and focus

    /// Text typed in a field and not yet committed (`<form>/typing.<id>`), apart from `values` so a keystroke redraws
    /// nothing that reads the drafts.
    @ObservationIgnored private var typing: [String: Any] = [:]
    @ObservationIgnored private var focused: [String: Set<UUID>] = [:]
    @ObservationIgnored private var shown: [String: Set<UUID>] = [:]

    /// A view of `key` (a color row by its id) is on screen in one host.
    func setShown(_ key: String, _ id: UUID, _ on: Bool) {
        if on { shown[key, default: []].insert(id) } else { shown[key]?.remove(id) }
    }
    func isShown(_ key: String) -> Bool { !(shown[key]?.isEmpty ?? true) }

    func typing<Value>(_ key: String, as type: Value.Type = Value.self) -> Value? { typing[key] as? Value }
    func setTyping<Value>(_ key: String, _ value: Value?) { typing[key] = value }
    /// A field of `key` took (`on`) or lost the keyboard, in one host.
    func setFocused(_ key: String, _ id: UUID, _ on: Bool) {
        if on { focused[key, default: []].insert(id) } else { focused[key]?.remove(id) }
    }
    /// A form field has the keyboard: a field shown again after a layout change leaves it there.
    var anyFocused: Bool { focused.values.contains { !$0.isEmpty } }

    func value<Value>(for key: String, as type: Value.Type = Value.self) -> Value? {
        guard let stored = values[key] else { return nil }
        return stored as? Value
    }
    func set<Value>(_ key: String, _ value: Value) { values[key] = value }
}

/// A form's `@State` that survives the form moving between the sheet and the inspector: its value lives in the editor's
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

/// Gives a form its host's drafts and session (the sheet and the inspector both apply it).
struct VideoFormDraftScope: ViewModifier {
    let drafts: VideoFormDrafts
    let session: String
    func body(content: Content) -> some View {
        content.environment(\.videoFormDrafts, drafts).environment(\.videoFormDraftSession, session)
    }
}
