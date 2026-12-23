import SwiftUI

extension EnvironmentValues {
    @Entry var showImages: @MainActor @Sendable () -> Void = {}
}

/// Presentation belongs to the window, so Home reconstruction on iPad rotation
/// does not discard the editor. Home opens the library; an image asked for by itself (a chat-list row,
/// a card, the agent's `open`) opens straight in its editor, or in the library when that is already up.
struct ImagesPresenter: ViewModifier {
    private enum Screen: String, Identifiable {
        case library, project
        var id: String { rawValue }
    }
    @ObservedObject private var links = DeepLinkCoordinator.shared
    @Environment(\.senkoWindow) private var window
    @Environment(\.openWindow) private var openWindow
    @State private var screen: Screen?
    @State private var inbox: URL?
    /// While App Lock is on, an agent's or card's open waits, and shows once after unlock (R5b).
    @State private var gate = OfficePresentationGate()
    func body(content: Content) -> some View {
        content
            .environment(\.showImages) {
                #if targetEnvironment(macCatalyst)
                gate.run("images") { openWindow(value: SenkoAppWindowRoute.images(projectURL: nil)) }
                #else
                gate.run("images") { if screen == nil { screen = .library } }
                #endif
            }
            .onReceive(links.$pendingImageProject) { url in
                guard let url, links.claim(.imageProject, for: window) else { return }
                gate.run("images") {
                    #if targetEnvironment(macCatalyst)
                    openWindow(value: SenkoAppWindowRoute.images(projectURL: url))
                    #else
                    inbox = url
                    if screen == nil { screen = .project }
                    #endif
                }
            }
            .releasesHeldPresentations(gate)
            .background {
                Color.clear.fullScreenCover(item: $screen, onDismiss: { links.pendingImageProject = nil }) { screen in
                    switch screen {
                    case .library: ImagesLibraryView(inbox: $inbox)
                    case .project: ImagesProjectScreen(inbox: $inbox) { self.screen = nil }
                    }
                }
            }
    }
}

extension EnvironmentValues {
    @Entry var showProduction: @MainActor @Sendable () -> Void = {}
}

/// Home › Production: Videos, Images, Code and Terminal behind one segmented screen, like Office's
/// Docs/Sheets/Slides. Lives at the window root for the same reason as the Videos presenter.
struct ProductionPresenter: ViewModifier {
    /// Opens the kept terminal with this id.
    let openTerminal: (String) -> Void
    @Environment(\.openWindow) private var openWindow
    @State private var showing = false
    @State private var terminalRequested: String?
    func body(content: Content) -> some View {
        content
            .environment(\.showProduction) {
                #if targetEnvironment(macCatalyst)
                openWindow(value: SenkoAppWindowRoute.production)
                #else
                showing = true
                #endif
            }
            .background {
                Color.clear.fullScreenCover(isPresented: $showing, onDismiss: {
                    // A second cover can't present until this one is gone.
                    if let id = terminalRequested { terminalRequested = nil; openTerminal(id) }
                }) {
                    ProductionScreen { terminalRequested = $0; showing = false }
                }
            }
    }
}

struct ProductionScreen: View {
    enum Tab: String { case videos, images, code, terminal }
    let onTerminal: (String) -> Void
    @AppStorage("production.tab") private var tab = Tab.videos.rawValue

    /// The modes in order; Code only while `CodeFeature` is on.
    nonisolated static func modes(code: Bool) -> [Tab] {
        code ? [.videos, .images, .code, .terminal] : [.videos, .images, .terminal]
    }

    /// The stored mode, or Videos when it is unknown or not shown (Code with the flag off).
    nonisolated static func tab(stored: String, code: Bool) -> Tab {
        guard let tab = Tab(rawValue: stored), modes(code: code).contains(tab) else { return .videos }
        return tab
    }

    private var selection: Binding<Tab> {
        Binding(get: { Self.tab(stored: tab, code: CodeFeature.isEnabled) }, set: { tab = $0.rawValue })
    }

    var body: some View {
        Group {
            switch selection.wrappedValue {
            case .videos: VideosScreen(switcher: switcher)
            case .images: ImagesLibraryView(switcher: switcher)
            case .code: CodeLibraryView(switcher: switcher)
            case .terminal: ProductionTerminalList(onTerminal: onTerminal, switcher: switcher)
            }
        }
    }

    /// Each segment places this inside its own NavigationStack, under its Done bar, like Office.
    private var switcher: AnyView {
        AnyView(
            SenkoModeControl(modes: Self.modes(code: CodeFeature.isEnabled).map(Self.mode), selection: selection)
            .frame(maxWidth: OfficeLayout.listMaxWidth)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(SenkoColor.paper, ignoresSafeAreaEdges: [])
            .accessibilityIdentifier("production.kind")
        )
    }

    private static func mode(_ tab: Tab) -> SenkoMode<Tab> {
        switch tab {
        case .videos: SenkoMode(id: tab, title: AppLocalized("Videos"), symbol: "film", accessibilityID: "production.tab.videos")
        case .images: SenkoMode(id: tab, title: AppLocalized("Images"), symbol: "photo", accessibilityID: "production.tab.images")
        case .code: SenkoMode(id: tab, title: AppLocalized("Code (app name)"), symbol: "chevron.left.forwardslash.chevron.right",
                              accessibilityID: "production.tab.code")
        case .terminal: SenkoMode(id: tab, title: AppLocalized("Terminal"), symbol: "terminal", accessibilityID: "production.tab.terminal")
        }
    }
}

/// The Terminal segment: the person's terminals, like the Images and Videos lists. Each keeps its
/// shell running after its screen closes, so opening one again continues where it was. + adds one,
/// a swipe deletes, and the menu renames or ends the shell.
private struct ProductionTerminalList: View {
    let onTerminal: (String) -> Void
    let switcher: AnyView
    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @ObservedObject private var terminals = TerminalSessions.shared
    @State private var renaming: TerminalRecord?
    @State private var deleting: TerminalRecord?
    @State private var name = ""
    /// iPhone Duo's side rail (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()

    var body: some View {
        NavigationStack {
            Group {
                if terminals.records.isEmpty {
                    #if targetEnvironment(macCatalyst)
                    SenkoEmptyState(title: "No terminals yet",
                                    message: "Run commands in Senko’s own Linux environment. Your files and tools stay on this Mac.",
                                    symbol: "terminal") {
                        Button { open(terminals.create()) } label: { Label("New Terminal", systemImage: "plus") }
                            .buttonStyle(.senko(.primary))
                            .accessibilityIdentifier("production.terminal")
                    }
                    #else
                    SenkoEmptyState(title: "No terminals yet",
                                    message: "Run commands in Senko’s own Linux environment. Your files and tools stay on this phone.",
                                    symbol: "terminal") {
                        Button { open(terminals.create()) } label: { Label("New Terminal", systemImage: "plus") }
                            .buttonStyle(.senko(.primary))
                            .accessibilityIdentifier("production.terminal")
                    }
                    #endif
                } else {
                    List {
                        ForEach(terminals.sorted) { record in row(record) }
                    }
                    .listStyle(.plain).senkoSettingsPage()
                }
            }
            .frame(maxWidth: OfficeLayout.listMaxWidth)
            .frame(maxWidth: .infinity)
            .background(SenkoColor.paper)
            .safeAreaInset(edge: .top, spacing: 0) { switcher }
            .senkoNavigationTitle(Text("Terminal"))
            .toolbar {
                // Both move to iPhone Duo's side rail while it shows (see `sideRailActions`).
                ToolbarItem(placement: .topBarLeading) {
                    if !sideRail && !isStandaloneWindow { closeButton.opensInWindow(.production) }
                }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if !sideRail { addButton }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) { closeButton.buttonStyle(.plain); addButton.buttonStyle(.plain) }
            .tracksSideRail($sideRail)
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        .alert("Rename terminal", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let renaming { terminals.rename(renaming.id, to: name) }
                renaming = nil
            }
        }
        .confirmationDialog("Delete this terminal?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let deleting { terminals.delete(deleting.id) }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("Its shell ends and its saved screen is removed. Files it made are kept.")
        }
    }

    private func row(_ record: TerminalRecord) -> some View {
        let running = terminals.isRunning(record.id)
        return HStack(spacing: 8) {
            Button { open(record) } label: {
                HStack(spacing: 14) {
                    SenkoRowGlyph("terminal", width: .circle, square: true)
                        .foregroundStyle(running ? SenkoColor.ember : SenkoColor.secondary)
                        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                        Text(verbatim: record.title).senkoType(.body, emphasis: true)
                            .foregroundStyle(SenkoColor.ink).lineLimit(2)
                        Group {
                            if running { Text("Running") } else { Text(record.lastUsedAt, format: .relative(presentation: .named)) }
                        }
                        .senkoType(.micro)
                        .foregroundStyle(running ? SenkoColor.ember : SenkoColor.secondary)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle()).accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("production.terminal.\(record.title)")
            Menu { actions(record, running: running) } label: { SenkoCircleLabel(symbol: "ellipsis") }.accessibilityLabel("More")
        }
        .frame(minHeight: 72)
        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowSeparatorTint(SenkoColor.line)
        .listRowBackground(SenkoColor.paper)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deleting = record } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu { actions(record, running: running) }
    }

    @ViewBuilder private func actions(_ record: TerminalRecord, running: Bool) -> some View {
        Button { name = record.title; renaming = record } label: { Label("Rename", systemImage: "pencil") }
        if running {
            Button { terminals.end(record.id) } label: { Label("End Shell", systemImage: "stop.circle") }
        }
        Button(role: .destructive) { deleting = record } label: { Label("Delete", systemImage: "trash") }
    }

    private func open(_ record: TerminalRecord) {
        terminals.markUsed(record.id)
        onTerminal(record.id)
    }

    private var addButton: some View {
        Button { open(terminals.create()) } label: { SenkoCircleLabel(symbol: "plus") }
            .accessibilityLabel("New Terminal").accessibilityIdentifier("production.terminal.new")
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .accessibilityLabel("Close").accessibilityIdentifier("production.close")
    }
}
