import SwiftUI
import UniformTypeIdentifiers

/// Production › Code: the recent projects, rows built like the Terminal list beside it. A row opens the project
/// in a full-screen cover; its ⋯, a hold or a swipe renames (library projects), removes it from recents, or deletes it
/// (library projects; asks first, through the engine's trash). + makes a new project, clones one or opens a folder.
/// The library opens a project (taking the coordinator's hold) and closes it when the workspace goes away.
/// Android twin: code/ui/CodeLibraryScreen.kt.
struct CodeLibraryView: View {
    @Binding var inbox: URL?
    /// Production's mode switch, shown inside this stack under the bar.
    var switcher: AnyView? = nil
    /// `coordinator`: the app's (tests give their own store's).
    init(inbox: Binding<URL?> = .constant(nil), switcher: AnyView? = nil, coordinator: CodeCoordinator = .shared) {
        _inbox = inbox
        self.switcher = switcher
        self.coordinator = coordinator
        _opener = State(initialValue: CodeProjectOpener(coordinator: coordinator))
    }

    /// A project shown in the workspace cover (opened: the coordinator holds it until the cover goes), with its
    /// workspace, which the cover's dismissal closes.
    private struct OpenProject: Identifiable {
        let recent: CodeRecent
        let workspace: CodeOpenWorkspace
        var id: CodeProjectID { recent.id }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @State private var entries: [CodeLibraryEntry]?
    @State private var creating = false
    @State private var cloning = false
    @State private var picking = false
    /// The recent a folder pick reconnects; nil opens a new folder.
    @State private var reconnecting: CodeProjectID?
    @State private var taken: Set<String> = []
    @State private var renaming: CodeRecent?
    @State private var deleting: CodeRecent?
    /// A Remove from recents that would discard kept unsaved edits, waiting for the person's answer.
    @State private var forgetting: CodeRecent?
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false
    @State private var open: OpenProject?
    /// The workspace shown or last shown: kept past `open` turning nil, so the cover's dismissal can close it.
    @State private var workspace: CodeOpenWorkspace?
    /// Opens one project at a time and owns its hold until the workspace cover goes.
    @State private var opener: CodeProjectOpener
    /// iPhone Duo's side rail (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    #if DEBUG
    /// UI tests: `-codeGitHubPullRequest YES` shows the pull-request sheet on GitHub's fixtures (Task 5's Git tab and
    /// Task 10's cards open it in the app).
    @State private var debugPullRequest = ProcessInfo.processInfo.arguments.contains("-codeGitHubPullRequest")
    #endif
    private let coordinator: CodeCoordinator

    var body: some View {
        NavigationStack {
            content
                .background(SenkoColor.paper)
                // No top scroll edge effect (Duo's outer display: no lighter line across the top).
                .scrollEdgeEffectHidden(true, for: .top)
                .safeAreaInset(edge: .top, spacing: 0) { if let switcher { switcher } }
                .senkoNavigationTitle(Text("Code (app name)"))
                .toolbar {
                    // Both move to iPhone Duo's side rail while it shows (see `sideRailActions`).
                    ToolbarItem(placement: .topBarLeading) {
                        if !sideRail && !isStandaloneWindow { closeButton.opensInWindow(.production) }
                    }.sharedBackgroundVisibility(.hidden)
                    ToolbarItem(placement: .topBarTrailing) {
                        if !sideRail { addMenu }
                    }.sharedBackgroundVisibility(.hidden)
                }
                .sideRailActions(sideRail) { closeButton.buttonStyle(.plain); addMenu }
                .tracksSideRail($sideRail)
                .disabled(busy)
        }
        .tint(SenkoColor.ember).foregroundStyle(SenkoColor.ink)
        // An open still running when the library goes away gives its hold back (CodeProjectOpener).
        .onDisappear { opener.viewDisappeared() }
        .interactiveDismissDisabled(busy)
        .task { await refresh(); consumeInbox() }
        .onChange(of: inbox) { _, _ in consumeInbox() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in picked(result) }
        .fullScreenCover(item: $open, onDismiss: closed) { project in
            CodeWorkspaceView(model: project.workspace.model)
        }
        .sheet(isPresented: $creating) {
            CodeNewSheet(create: { try await coordinator.create(name: $0) }) { recent in
                Task { await refresh(); show(recent) }
            }
        }
        .sheet(isPresented: $cloning) {
            CodeCloneSheet(taken: taken, clone: { url, name in await coordinator.clone(url: url, name: name) },
                           cloneFromGitHub: { url, name, identity in
                               await coordinator.clone(url: url, name: name, auth: .github, identity: identity)
                           }) { name in
                Task {
                    await refresh()
                    if let entry = entries?.first(where: { $0.recent.location == .library(name: name) }) { show(entry.recent) }
                }
            }
        }
        #if DEBUG
        .sheet(isPresented: $debugPullRequest) {
            CodePullRequestSheet(model: CodePullRequestModel(client: CodeGitHub.client(), owner: "octo-org", repo: "octo-repo",
                                                             head: "feature/fix-tests", bases: ["develop"],
                                                             title: "Fix the failing test", // l10n-ok: a test fixture
                                                             body: "The test check failed on main.")) // l10n-ok: a test fixture
        }
        #endif
        .alert("Rename project", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("code.project.rename.name")
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Rename") {
                if let project = renaming { run { try await coordinator.renameProject(project.id, to: name); await refresh() } }
                renaming = nil
            }
        }
        .alert(forgetTitle(forgetting?.title ?? ""),
               isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }), presenting: forgetting) { project in
            Button(role: .cancel) { forgetting = nil } label: { Label("Cancel", systemImage: "xmark") }
                .accessibilityIdentifier("code.project.forget.cancel")
            Button(role: .destructive) {
                run { try await coordinator.forget(project.id); await refresh() }
                forgetting = nil
            } label: { Label("Remove from recents", systemImage: "xmark.circle") }
                .accessibilityIdentifier("code.project.forget.confirm")
        } message: { _ in
            Text("Unsaved edits kept from last time will be discarded. The project’s folder stays.")
        }
        .alert("Delete project?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { project in
            Button("Delete", role: .destructive) {
                run { try await coordinator.deleteProject(project.id); await refresh() }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { project in
            Text("“\(project.title)” and its files are removed from this device.")
        }
        .alert("Code (app name)", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: error ?? "") }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let entries {
            if entries.isEmpty {
                // On a wide window the three actions keep one row (past the text column, as before the Style sizes).
                SenkoEmptyState(title: "No projects yet",
                                message: "Start a new project, clone one from a web address, or open a folder you already have.",
                                symbol: "chevron.left.forwardslash.chevron.right", wideActions: true) {
                    // Wraps like the mockups: the primary action, then the others on as many lines as they need.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: SenkoSpace.s8) { emptyActions }
                        VStack(alignment: .leading, spacing: SenkoSpace.s8) { emptyActions }
                    }
                }
                .accessibilityIdentifier("code.empty")
            } else {
                List {
                    ForEach(entries) { entry in row(entry) }
                }
                .listStyle(.plain).senkoSettingsPage()
                .frame(maxWidth: OfficeLayout.listMaxWidth)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("code.library.list")
            }
        } else {
            VStack(spacing: 12) {
                SenkoSpinner()
                Text("Loading projects…").senkoType(.body).foregroundStyle(SenkoColor.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("code.library.loading")
        }
    }

    @ViewBuilder private var emptyActions: some View {
        Button { creating = true } label: { Label("New project", systemImage: "plus") }
            .buttonStyle(.senko(.primary)).accessibilityIdentifier("code.empty.new")
        Button { startClone() } label: { Label("Clone from URL", systemImage: "arrow.down.circle") }
            .buttonStyle(.senko(.secondary)).accessibilityIdentifier("code.empty.clone")
        Button { pickFolder() } label: { Label("Open folder", systemImage: "folder") }
            .buttonStyle(.senko(.secondary)).accessibilityIdentifier("code.empty.open")
    }

    private func row(_ entry: CodeLibraryEntry) -> some View {
        let recent = entry.recent
        return HStack(spacing: 8) {
            if entry.reachable {
                Button { show(recent) } label: {
                    HStack(spacing: 14) {
                        CodeThumbnail(seed: Int(recent.id.raw.uuid.0))
                        VStack(alignment: .leading, spacing: 2) {
                            title(recent)
                            // Where and when, then the Git badge beside it, or under it when the row is too narrow.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) { detail(entry, fits: true); if recent.isGit { gitBadge } }
                                VStack(alignment: .leading, spacing: 4) { detail(entry, fits: false); if recent.isGit { gitBadge } }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle()).accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("code.project.\(recent.title)")
            } else {
                // A bookmark that no longer resolves: say so and offer Reconnect (pick the folder again).
                HStack(spacing: 14) {
                    tile("folder")
                    VStack(alignment: .leading, spacing: 6) {
                        title(recent)
                        Label { Text("This folder can’t be reached.") } icon: { Image(systemName: "exclamationmark.triangle") }
                            .senkoType(.caption).foregroundStyle(SenkoColor.error)
                        Button { reconnecting = recent.id; picking = true } label: { Label("Reconnect", systemImage: "link") }
                            .buttonStyle(.senko(.secondary))
                            .accessibilityIdentifier("code.project.\(recent.title).reconnect")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .accessibilityIdentifier("code.project.\(recent.title)")
            }
            Menu { actions(recent) } label: { SenkoCircleLabel(symbol: "ellipsis") }
                .accessibilityLabel(Text("More for \(recent.title)")).accessibilityIdentifier("code.project.\(recent.title).more")
        }
        .frame(minHeight: 72)
        .listRowInsets(EdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 18))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .listRowSeparatorTint(SenkoColor.line)
        .listRowBackground(SenkoColor.paper)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if isLibrary(recent) {
                Button(role: .destructive) { deleting = recent } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("code.project.swipe.delete")
            }
            Button { forget(recent) } label: { Label("Remove from recents", systemImage: "xmark.circle") }
                .accessibilityIdentifier("code.project.swipe.forget")
        }
        .contextMenu { actions(recent) }
    }

    /// The row's icon tile, the Terminal list's.
    private func tile(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .senkoIcon(SenkoIconSize.control)
            .foregroundStyle(SenkoColor.secondary)
            .frame(width: 44, height: 44)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
            .accessibilityHidden(true)
    }

    private func title(_ recent: CodeRecent) -> some View {
        Text(verbatim: recent.title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink).lineLimit(2)
    }

    /// `fits`: the line at its full width (ViewThatFits' first choice); otherwise it may wrap.
    private func detail(_ entry: CodeLibraryEntry, fits: Bool) -> some View {
        HStack(spacing: 0) {
            Text(place(entry))
            Text(verbatim: " · ")
            Text(entry.recent.lastOpened, format: .relative(presentation: .named))
        }
        .senkoType(.micro).foregroundStyle(SenkoColor.secondary)
        .lineLimit(fits ? 1 : 2).fixedSize(horizontal: fits, vertical: false)
    }

    private var gitBadge: some View {
        SenkoBadge("Git", tone: .neutral).fixedSize()
    }

    @ViewBuilder private func actions(_ recent: CodeRecent) -> some View {
        if isLibrary(recent) {
            Button { name = recent.title; renaming = recent } label: { Label("Rename", systemImage: "pencil") }
                .accessibilityIdentifier("code.project.menu.rename")
        }
        Button { forget(recent) } label: { Label("Remove from recents", systemImage: "xmark.circle") }
            .accessibilityIdentifier("code.project.menu.forget")
        if isLibrary(recent) {
            Divider()
            Button(role: .destructive) { deleting = recent } label: { Label("Delete", systemImage: "trash") }
                .accessibilityIdentifier("code.project.menu.delete")
        }
    }

    // MARK: Bar

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .accessibilityLabel(Text("Close")).accessibilityIdentifier("production.close")
    }

    private var addMenu: some View {
        Menu {
            Button { creating = true } label: { Label("New project", systemImage: "folder.badge.plus") }
                .accessibilityIdentifier("code.library.new")
            Button { startClone() } label: { Label("Clone from URL", systemImage: "arrow.down.circle") }
                .accessibilityIdentifier("code.library.clone")
            Button { pickFolder() } label: { Label("Open folder", systemImage: "folder") }
                .accessibilityIdentifier("code.library.open")
        } label: { SenkoCircleLabel(symbol: "plus") }
            .accessibilityLabel(Text("New or open project")).accessibilityIdentifier("code.library.add")
    }

    // MARK: Actions

    private func place(_ entry: CodeLibraryEntry) -> LocalizedStringKey {
        if let folder = entry.folder { return "Folder: \(folder)" }
        return "On this device"
    }

    private func isLibrary(_ recent: CodeRecent) -> Bool {
        if case .library = recent.location { return true }
        return false
    }

    private func startClone() {
        Task {
            taken = await coordinator.libraryNames()
            cloning = true
        }
    }

    private func pickFolder() {
        reconnecting = nil
        picking = true
    }

    private func picked(_ result: Result<URL, Error>) {
        let target = reconnecting
        reconnecting = nil
        switch result {
        case .success(let url):
            run {
                let recent = if let target { try await coordinator.reconnect(target, to: url) }
                    else { try await coordinator.openFolder(url) }
                await refresh()
                show(recent)
            }
        case .failure(let failure):
            let cocoa = failure as NSError
            if cocoa.domain != NSCocoaErrorDomain || cocoa.code != NSUserCancelledError { error = CodeFailure.message(for: failure) }
        }
    }

    private func forgetTitle(_ name: String) -> Text { Text("Remove “\(name)” from recents?") }

    /// Remove from recents; refused while the project is open (the alert says so). When it would discard unsaved edits
    /// kept from an earlier close, it asks first; never silently.
    private func forget(_ recent: CodeRecent) {
        Task {
            if await coordinator.forgetDiscardsEdits(recent.id) {
                forgetting = recent
            } else {
                run { try await coordinator.forget(recent.id); await refresh() }
            }
        }
    }

    /// Opens the project (the opener takes the coordinator's hold) and shows the workspace; `closed` releases it. A
    /// second open while one is in flight or shown is ignored, so a double tap never takes a second hold.
    private func show(_ recent: CodeRecent) {
        Task {
            do {
                guard try await opener.open(recent.id) else { return }
                let shown = CodeOpenWorkspace(model: CodeWorkspaceModel(project: recent, coordinator: coordinator))
                workspace = shown
                open = OpenProject(recent: recent, workspace: shown)
            } catch {
                self.error = CodeFailure.message(for: error)
                await refresh()
            }
        }
    }

    private func closed() {
        let shown = workspace
        workspace = nil
        Task {
            await shown?.close()
            await opener.close()
            do { try await shown?.model.finishLeaving() } catch { self.error = CodeFailure.message(for: error) }
            await refresh()
        }
    }

    /// An agent's or card's open: the folder becomes (or already is) a recent and opens.
    private func consumeInbox() {
        guard let url = inbox else { return }
        inbox = nil
        run {
            let recent = try await coordinator.openFolder(url)
            await refresh()
            show(recent)
        }
    }

    private func refresh() async {
        do { entries = try await coordinator.library() }
        catch {
            if entries == nil { entries = [] }
            self.error = CodeFailure.message(for: error)
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch { self.error = CodeFailure.message(for: error) }
        }
    }
}

/// A recent's icon: a few lines of code in the syntax palette's colours, seeded by the project so each row keeps its
/// own, in the Terminal list's tile.
private struct CodeThumbnail: View {
    let seed: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<5, id: \.self) { line in
                Capsule()
                    .fill(CodeSyntaxSwatch.colors[(line + abs(seed)) % CodeSyntaxSwatch.colors.count].opacity(0.85))
                    .frame(width: width(line), height: 2.5)
            }
        }
        .frame(width: 28, alignment: .leading)
        .frame(width: 44, height: 44)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .accessibilityHidden(true)
    }

    private func width(_ line: Int) -> CGFloat {
        let percent = (abs(seed % 97) * 13 + line * 29) % 46 + 40
        return 28 * CGFloat(percent) / 100
    }
}

/// Six scopes of `src/shared/code/ui/syntax-palette.json` (keyword, function, string, comment, type, variable), light
/// and dark, for the library's icons.
enum CodeSyntaxSwatch {
    static let colors: [Color] = [
        SenkoColor.ember,
        // style: exception (Markdown and code: syntax colour of the shared palette with no Style token, for the library's code icons)
        SenkoColor.dynamic(0x2F578A, 0x93BAE9),
        // style: exception (Markdown and code: syntax colour of the shared palette with no Style token, for the library's code icons)
        SenkoColor.dynamic(0x4D6B26, 0xB8CC8A),
        // style: exception (Markdown and code: syntax colour of the shared palette with no Style token, for the library's code icons)
        SenkoColor.dynamic(0x6F6553, 0xA69B89),
        // style: exception (Markdown and code: syntax colour of the shared palette with no Style token, for the library's code icons)
        SenkoColor.dynamic(0x1D6A6A, 0x86D0C3),
        SenkoColor.ink,
    ]
}
