import SwiftUI
import UniformTypeIdentifiers

/// Browses the device environment (guest root, the default) or a host folder such as a chat
/// workspace or a connected folder. Callers present it inside a `NavigationStack`.
struct FileBrowserView: View {
    @StateObject private var model: FileBrowserViewModel
    private let highlightFileName: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @AppStorage(FileListOrder.sortKeyDefaultsKey) private var storedSortKey = FileSortKey.name.rawValue
    @AppStorage(FileListOrder.ascendingDefaultsKey) private var storedAscending = true
    @AppStorage(FileListOrder.foldersFirstDefaultsKey) private var storedFoldersFirst = true
    @AppStorage(FileListOrder.showHiddenDefaultsKey) private var storedShowHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The folder depth last shown, which decides the slide direction.
    @State private var shownDepth = 0

    @State private var preview: StagedPreview?
    @State private var export: StagedPreview?
    @State private var homeScreenItem: FileItem?
    @State private var pendingDelete: FileItem?
    @State private var picker: PickerRequest?
    @State private var importing = false
    @State private var staging = false
    @State private var highlighted: URL?
    @State private var highlightDone = false
    /// iPhone Duo's outer display (see `tracksSideRail`).
    @State private var sideRail = WindowMetrics.hasSideRail()

    init(rootPath: URL? = nil, initialPath: URL? = nil, rootLabel: String? = nil, highlightFileName: String? = nil) {
        _model = StateObject(wrappedValue: FileBrowserViewModel(rootPath: rootPath, initialPath: initialPath,
                                                                rootLabel: rootLabel))
        self.highlightFileName = highlightFileName
    }

    private var sortKey: FileSortKey { FileSortKey(rawValue: storedSortKey) ?? .name }
    private var busy: Bool { model.isTransferring || staging }
    private var optionsEnabled: Bool { !model.isSelecting && !model.isTransferring }
    /// The batch card shows its own progress, so the overlay covers everything else.
    private var showsBusyOverlay: Bool { staging || (model.isTransferring && !model.isSelecting) }

    var body: some View {
        VStack(spacing: 0) {
            let crumbs = model.breadcrumb
            FileBreadcrumbBar(components: crumbs.map(\.label), enabled: !model.isSelecting) {
                model.navigateToPathComponent(at: crumbs[$0].index)
            }
            ScrollViewReader { proxy in
                // Each folder slides in from the side you're moving toward: deeper from the trailing
                // edge, back up from the leading edge.
                let forward = model.relativeComponents.count >= shownDepth
                List { listing }
                    .listStyle(.plain)
                    .onChange(of: model.items) { _, items in locate(in: items, proxy: proxy) }
                    .refreshable { model.loadItems() }
                    .id(model.relativeComponents)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .opacity))
            }
            .clipped()
            .animation(SenkoMotion.animation(.emphasized, reduceMotion: reduceMotion), value: model.relativeComponents)
            .onChange(of: model.relativeComponents.count) { _, depth in shownDepth = depth }
            .onAppear { shownDepth = model.relativeComponents.count }
        }
        // Only the content locks while busy: Close and Select All stay usable during a transfer.
        .disabled(busy)
        .safeAreaInset(edge: .bottom) {
            if model.isSelecting {
                FileBatchBar(count: model.selection.count, transferring: model.isTransferring,
                             onCopy: { picker = PickerRequest(items: model.selectedItems, move: false) },
                             onMove: { picker = PickerRequest(items: model.selectedItems, move: true) })
            }
        }
        .senkoSettingsPage()
        // No top scroll edge effect: on Duo's outer display (no status bar over it) its soft band showed as a lighter
        // line across the top, over the bar's paper.
        .scrollEdgeEffectHidden(true, for: .top)
        .senkoNavigationTitle(model.isSelecting ? Text("\(model.selection.count) selected") : Text("Files"))
        .toolbarBackground(SenkoColor.paper, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { toolbar }
        .sideRailActions(sideRail) { closeButton; selectButton; selectionAction }
        .tracksSideRail($sideRail)
        .overlay { if showsBusyOverlay { busyOverlay } }
        .interactiveDismissDisabled(busy)
        .onAppear(perform: applyStoredOrder)
        .onChange(of: storedSortKey) { applyStoredOrder() }
        .onChange(of: storedAscending) { applyStoredOrder() }
        .onChange(of: storedFoldersFirst) { applyStoredOrder() }
        .onChange(of: storedShowHidden) { _, show in model.showHidden = show; model.loadItems() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item, .data], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty { model.importFiles(urls) }
        }
        .sheet(item: $preview) { staged in
            FilePreviewSheet(item: staged.item, displayPath: staged.displayPath) {
                // The editor is a cover over the window, so the preview and Files close first.
                let url = staged.item.url.resolvingSymlinksInPath()
                preview = nil
                OfficeOpenWith.open(url, afterDismissal: true)
                dismiss()
            }
        }
        .sheet(item: $export) { staged in DocumentExportView(fileURL: staged.item.url) }
        .sheet(item: $homeScreenItem) { item in StagedHomeScreenSheet(item: item, model: model) }
        .sheet(item: $picker) { request in
            FolderPickerView(model: model, moving: Set(request.items.map(\.url)), isMove: request.move) { folder in
                model.transferItems(request.items, to: folder, move: request.move)
            }
        }
        .alert(Text("Delete \u{201C}\(pendingDelete?.name ?? "")\u{201D}?"), isPresented: deleteAlertShown, presenting: pendingDelete) { item in
            Button("Delete", role: .destructive) { model.deleteItem(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(deleteMessage(for: item))
        }
        .alert("Something went wrong", isPresented: $model.showError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage)
        }
    }

    // MARK: Listing

    @ViewBuilder private var listing: some View {
        if model.items.isEmpty {
            Group {
                if model.isLoading {
                    SenkoSpinner().frame(maxWidth: .infinity, minHeight: 96)
                } else {
                    SenkoSectionEmpty("This folder is empty", systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 160)
                }
            }
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } else {
            ForEach(model.items) { item in
                FileBrowserRow(item: item, selecting: model.isSelecting, selected: model.selection.contains(item.url),
                               highlighted: highlighted == item.url,
                               onOpen: { open(item) }, onExport: { stage(item) { export = $0 } },
                               actions: { actions(for: item) })
                    .id(item.url)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowSeparatorTint(SenkoColor.line)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in -16 }
                    .contextMenu { if !model.isSelecting { actions(for: item) } }
                    .swipeActions(edge: .trailing) {
                        if !model.isSelecting {
                            Button(role: .destructive) { pendingDelete = item } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
            }
        }
    }

    @ViewBuilder private func actions(for item: FileItem) -> some View {
        Button { copyPath(item) } label: { Label("Copy path", systemImage: "doc.on.clipboard") }
        Button { picker = PickerRequest(items: [item], move: false) } label: { Label("Copy to…", systemImage: "doc.on.doc") }
        Button { picker = PickerRequest(items: [item], move: true) } label: { Label("Move to…", systemImage: "folder") }
        if !item.isDirectory {
            Button { stage(item) { export = $0 } } label: { Label("Export", systemImage: "square.and.arrow.up") }
        }
        if !item.isDirectory, ["html", "htm"].contains(item.fileExtension) {
            Button { homeScreenItem = item } label: { Label("Add to Home Screen", systemImage: "plus.app") }
        }
        Divider()
        Button(role: .destructive) { pendingDelete = item } label: { Label("Delete", systemImage: "trash") }
    }

    // MARK: Chrome

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        // Close and options move to the Duo's side rail on its outer display (see `sideRailActions`).
        ToolbarItem(placement: .topBarLeading) {
            if !sideRail && !isStandaloneWindow {
                closeButton.opensInWindow(.files(rootPath: model.rootPath.absoluteString, initialPath: model.currentPath.absoluteString,
                                                 rootLabel: model.rootLabel))
            }
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
            if !sideRail { selectButton }
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
            if !sideRail { selectionAction }
        }
        .sharedBackgroundVisibility(.hidden)
    }

    /// Keep Select in the same slot when it changes to Done.
    private var selectButton: some View {
        Button { model.isSelecting.toggle() } label: {
            SenkoCircleLabel(symbol: model.isSelecting ? "checkmark" : "checkmark.circle")
        }
        .buttonStyle(.senkoCircle)
        .disabled(model.isTransferring)
        .accessibilityLabel(model.isSelecting ? Text("Done") : Text("Select"))
        .accessibilityIdentifier("files.select")
    }

    @ViewBuilder private var selectionAction: some View {
        if model.isSelecting {
            Button { model.selectAll() } label: { SenkoCircleLabel(symbol: "checklist") }
                .buttonStyle(.senkoCircle)
                .accessibilityLabel(Text("Select all"))
                .accessibilityIdentifier("files.selectAll")
        } else {
            optionsMenu
        }
    }

    private var optionsMenu: some View {
        Menu {
            if model.canGoBack {
                Button { model.goBack() } label: { Label("Go to parent folder", systemImage: "arrow.up") }
            }
            Button { importing = true } label: { Label("Import files", systemImage: "square.and.arrow.down") }
            Divider()
            Picker(selection: $storedSortKey) {
                ForEach(FileSortKey.allCases) { key in Label(key.title, systemImage: key.symbol).tag(key.rawValue) }
            } label: { Label("Sort by", systemImage: "arrow.up.arrow.down") }
                .pickerStyle(.menu)
            Button { storedAscending.toggle() } label: {
                storedAscending ? Label("Ascending", systemImage: "arrow.up") : Label("Descending", systemImage: "arrow.down")
            }
            Toggle(isOn: $storedFoldersFirst) { Label("Folders first", systemImage: "folder") }
            Toggle(isOn: $storedShowHidden) { Label("Show hidden files", systemImage: "eye") }
        } label: {
            SenkoCircleLabel(symbol: "ellipsis").opacity(optionsEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!optionsEnabled)
        .accessibilityLabel(Text("File options"))
        .accessibilityIdentifier("files.options")
    }

    private var closeButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel(Text("Close files"))
            .accessibilityIdentifier("files.close")
            #if targetEnvironment(macCatalyst)
            .keyboardShortcut(.escape, modifiers: [])
            #endif
    }

    private var busyOverlay: some View {
        SenkoSpinner()
            .padding(SenkoSpace.s24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
            .accessibilityLabel(Text("Working"))
    }

    // MARK: Actions

    private var deleteAlertShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private func deleteMessage(for item: FileItem) -> String {
        if item.isDirectory { return AppLocalized("The folder and everything in it will be deleted. You can't undo this.") }
        let size = ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
        return String(format: AppLocalized("This %@ file will be deleted. You can't undo this."), size)
    }

    private func applyStoredOrder() {
        model.updateSort(key: sortKey, ascending: storedAscending, foldersFirst: storedFoldersFirst)
        if model.showHidden != storedShowHidden { model.showHidden = storedShowHidden }
    }

    private func open(_ item: FileItem) {
        if model.isSelecting { return model.toggleSelection(item) }
        if item.isDirectory { return model.navigateTo(item) }
        if model.isImagesProject(item) {
            DeepLinkCoordinator.shared.requestImageProject(item.url)
            return dismiss()
        }
        // A document or spreadsheet in Documents opens in its editor, as a chat link to it does.
        if !RuntimeBrowserFiles.isGuest(item.url), let document = OfficeLinks.editableDocument(item.url) {
            OfficeOpenWith.open(document, afterDismissal: true)
            return dismiss()
        }
        stage(item) { preview = $0 }
    }

    private func stage(_ item: FileItem, then show: @escaping (StagedPreview) -> Void) {
        let displayPath = model.displayPath(for: item.url)
        staging = true
        Task {
            defer { staging = false }
            do {
                show(StagedPreview(item: try await model.staged(item), displayPath: displayPath))
            } catch {
                model.present(error.localizedDescription)
            }
        }
    }

    private func copyPath(_ item: FileItem) {
        UIPasteboard.general.string = model.displayPath(for: item.url)
        SenkoHaptics.play(.success)
        SenkoPassingNote.show(AppLocalized("Copied"), systemImage: "doc.on.clipboard", duration: .milliseconds(1500))
    }

    /// Scrolls to and briefly tints the requested file, the first time it appears.
    private func locate(in items: [FileItem], proxy: ScrollViewProxy) {
        guard !highlightDone, let name = highlightFileName, let item = items.first(where: { $0.name == name }) else { return }
        highlightDone = true
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            withSenkoAnimation { proxy.scrollTo(item.url, anchor: .center) }
            highlighted = item.url
            try? await Task.sleep(for: .seconds(2.5))
            withSenkoAnimation(.entrance) { highlighted = nil }
        }
    }
}

private struct StagedPreview: Identifiable {
    let item: FileItem
    let displayPath: String
    var id: URL { item.url }
}

private struct PickerRequest: Identifiable {
    let id = UUID()
    let items: [FileItem]
    let move: Bool
}

/// Stages an HTML file, then offers to pin it to the Home Screen.
private struct StagedHomeScreenSheet: View {
    let item: FileItem
    @ObservedObject var model: FileBrowserViewModel
    @State private var staged: URL?
    @State private var failure: String?

    var body: some View {
        Group {
            if let staged {
                WebAppAddToHomeSheet(htmlURL: staged, sourceSessionId: nil)
            } else if let failure {
                SenkoSectionEmpty(title: Text("Couldn't prepare this page"), systemImage: "exclamationmark.triangle",
                                  message: Text(verbatim: failure))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            // A link's own path isn't an HTML file, so the sheet gets the file behind it.
            do { staged = try await model.staged(item).url.resolvingSymlinksInPath() } catch { failure = error.localizedDescription }
        }
    }
}
