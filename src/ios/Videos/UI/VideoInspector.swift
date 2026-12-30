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
    /// A form is open: History waits for it, as the phone's Project menu does.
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
