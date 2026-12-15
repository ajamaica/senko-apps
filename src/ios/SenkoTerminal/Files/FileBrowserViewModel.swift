import Foundation

/// State for one file browser screen: where it is, what it lists, and the operations it runs.
/// Disk and runtime work happens on a background queue; results land on the main actor.
@MainActor
final class FileBrowserViewModel: ObservableObject {
    let rootPath: URL
    let rootLabel: String
    let isGuest: Bool

    /// Path components below the root. Navigation appends names without resolving links, so a
    /// linked or mounted folder stays inside the root.
    @Published private(set) var relativeComponents: [String] = []
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isTransferring = false
    @Published var showError = false
    @Published var errorMessage = ""
    @Published var isSelecting = false { didSet { selection = [] } }
    @Published var selection: Set<URL> = []
    @Published private(set) var order = FileListOrder()

    var showHidden: Bool {
        get { order.showHidden }
        set { order.showHidden = newValue; items = order.apply(to: visible(allItems)) }
    }
    var sortKey: FileSortKey { order.key }
    var sortAscending: Bool { order.ascending }
    var foldersFirst: Bool { order.foldersFirst }

    private var allItems: [FileItem] = []
    private var loadToken = 0
    private let lister: @Sendable (URL) throws -> [FileItem]

    init(rootPath: URL? = nil, initialPath: URL? = nil, rootLabel: String? = nil,
         lister: @escaping @Sendable (URL) throws -> [FileItem] = { try FileBrowserViewModel.list($0) }) {
        self.lister = lister
        let root = rootPath ?? RuntimeBrowserFiles.root
        self.rootPath = root
        isGuest = RuntimeBrowserFiles.isGuest(root)
        self.rootLabel = rootLabel ?? (isGuest ? "/" : root.lastPathComponent)
        if let initialPath, let relative = Self.relative(initialPath, to: root) { relativeComponents = relative }
        loadItems()
    }

    /// Components of `url` below `root`, or nil when it is not inside it.
    private static func relative(_ url: URL, to root: URL) -> [String]? {
        guard url.scheme == root.scheme else { return nil }
        let base = root.path == "/" ? "" : root.path
        let path = url.path
        guard path == root.path || path.hasPrefix(base + "/") else { return nil }
        return path.dropFirst(base.count).split(separator: "/").map(String.init)
    }

    var currentPath: URL { relativeComponents.reduce(rootPath) { $0.appendingPathComponent($1) } }
    var pathComponents: [String] { [rootLabel] + relativeComponents }

    /// Senko's own folder in the runtime is `/var/senko`; show it as "Senko" instead of a Unix
    /// path. A leading "…" crumb still reaches the levels above it.
    private static let senkoHome = ["var", "senko"]
    var breadcrumb: [(label: String, index: Int)] {
        let all = pathComponents.enumerated().map { (label: $0.element, index: $0.offset) }
        guard isGuest, relativeComponents.starts(with: Self.senkoHome) else { return all }
        let home = Self.senkoHome.count
        return [("…", 0), (AppLocalized("Senko"), home)] + all.dropFirst(home + 1)
    }

    /// Plumbing folders under Senko's home that people don't open directly. They show with
    /// hidden files.
    private static let plumbing: Set<String> = ["mcp-servers", "offloads"]
    private func visible(_ listed: [FileItem]) -> [FileItem] {
        guard !order.showHidden, isGuest, relativeComponents == Self.senkoHome else { return listed }
        return listed.filter { !($0.isDirectory && Self.plumbing.contains($0.name)) }
    }
    var canGoBack: Bool { !relativeComponents.isEmpty }

    // MARK: Navigation

    func goBack() {
        guard canGoBack else { return }
        show(Array(relativeComponents.dropLast()))
    }

    /// 0 is the root; n is the n-th component below it.
    func navigateToPathComponent(at index: Int) {
        let keep = max(0, min(index, relativeComponents.count))
        guard keep != relativeComponents.count else { return }
        show(Array(relativeComponents.prefix(keep)))
    }

    func navigateTo(_ item: FileItem) {
        guard item.isDirectory else { return }
        show(relativeComponents + [item.name])
    }

    /// Moves to a folder. The old rows go at once, so none can act under the new path.
    private func show(_ components: [String]) {
        relativeComponents = components
        allItems = []
        items = []
        selection = []
        loadItems()
    }

    // MARK: Listing

    func loadItems() {
        loadToken &+= 1
        let token = loadToken
        let folder = currentPath
        let lister = lister
        isLoading = true
        Task {
            let result = await Self.offMainResult { try lister(folder) }
            guard token == loadToken else { return }
            isLoading = false
            switch result {
            case .success(let listed):
                allItems = listed
                items = order.apply(to: visible(listed))
                // Entries that vanished can't stay selected, or Copy and Move would run on nothing.
                selection.formIntersection(items.map(\.url))
            case .failure(let error):
                allItems = []
                items = []
                selection = []
                present(String(format: AppLocalized("Couldn't open %1$@: %2$@"),
                               folder.lastPathComponent.isEmpty ? rootLabel : folder.lastPathComponent,
                               error.localizedDescription))
            }
        }
    }

    nonisolated static func list(_ folder: URL) throws -> [FileItem] {
        if RuntimeBrowserFiles.isGuest(folder) { return try RuntimeBrowserFiles.list(folder) }
        // Listing a linked folder reads its target, but entries keep the logical path.
        let isLink = (try? FileManager.default.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType)
            == .typeSymbolicLink
        let listed = isLink ? folder.resolvingSymlinksInPath() : folder
        return try FileManager.default.contentsOfDirectory(atPath: listed.path)
            .compactMap { FileItem(url: folder.appendingPathComponent($0)) }
    }

    func updateSort(key: FileSortKey, ascending: Bool, foldersFirst: Bool) {
        order.key = key
        order.ascending = ascending
        order.foldersFirst = foldersFirst
        items = order.apply(to: visible(allItems))
    }

    /// Folders a copy or move can go to: visible folders under `folder`, minus the moving items
    /// and anything inside them.
    func destinationFolders(in folder: URL, excluding moving: Set<URL>) async -> [FileItem] {
        let listed = (try? await Self.offMain { try Self.list(folder) }) ?? []
        let excluded = moving.map(\.path)
        return listed.filter { item in
            item.isDirectory && !item.isHidden
                && !excluded.contains { FileBrowserPaths.isSameOrInside(item.url.path, $0) }
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Addressing

    /// The path shown and copied for an item: the guest path, or the root label joined with the
    /// current folder and the name.
    func displayPath(for url: URL) -> String {
        if RuntimeBrowserFiles.isGuest(url) { return RuntimeBrowserFiles.guestPath(url) }
        return FileBrowserPaths.join([rootLabel] + relativeComponents + [url.lastPathComponent])
    }

    /// An Images project file opens in Images instead of a preview.
    func isImagesProject(_ item: FileItem) -> Bool {
        guard !item.isDirectory, !RuntimeBrowserFiles.isGuest(item.url) else { return false }
        return (try? ImagesStore(root: ImagesStore.applicationRoot()).projectID(for: item.url)) != nil
    }

    /// A host copy for preview and sharing (guest files are copied out).
    func staged(_ item: FileItem) async throws -> FileItem {
        try await Self.offMain { try RuntimeBrowserFiles.preview(item) }
    }

    // MARK: Delete

    func deleteItem(_ item: FileItem) {
        let base = ChatStore.shared.senkoBaseURL
        Task {
            do {
                if RuntimeBrowserFiles.isGuest(item.url) {
                    try await Self.offMain { try RuntimeBrowserFiles.delete(item.url) }
                    FileBrowserSideEffects.guestItemDeleted(RuntimeBrowserFiles.guestPath(item.url))
                } else {
                    let sessionFile = try await Self.offMain { () -> (sessionId: String, relPath: String)? in
                        let file = FileBrowserSideEffects.sessionFile(for: item.url, base: base)
                        try MountedFolderCoordinator.remove(at: item.url)
                        FileBrowserSideEffects.traceHostWrite("delete", url: item.url, size: item.size)
                        return file
                    }
                    if let sessionFile { await FileBrowserSideEffects.sessionFileDeleted(sessionFile) }
                }
            } catch {
                present(String(format: AppLocalized("Cannot delete %1$@: %2$@"), item.name, error.localizedDescription))
            }
            selection.remove(item.url)
            loadItems()
        }
    }

    // MARK: Copy and move

    /// Copies or moves in order and stops at the first failure. `completion` gets the source URLs
    /// that finished.
    func transferItems(_ transfer: [FileItem], to destination: URL, move: Bool,
                       completion: @escaping @MainActor (Set<URL>) -> Void = { _ in }) {
        guard !isTransferring else { return completion([]) }
        isTransferring = true
        Task {
            var done = Set<URL>()
            var failure: String?
            for item in transfer {
                do {
                    try await Self.offMain { try Self.transfer(item.url, to: destination, move: move) }
                    done.insert(item.url)
                } catch {
                    failure = item.name + ": " + error.localizedDescription
                    break
                }
            }
            isTransferring = false
            selection.subtract(done)
            if selection.isEmpty { isSelecting = false }
            if let failure {
                present(failure)
            } else if !done.isEmpty {
                SenkoToast.show(String(format: move ? AppLocalized("Moved %lld items") : AppLocalized("Copied %lld items"),
                                       Int64(done.count)))
            }
            loadItems()
            completion(done)
        }
    }

    nonisolated static func transfer(_ source: URL, to folder: URL, move: Bool) throws {
        if RuntimeBrowserFiles.isGuest(source) {
            return try RuntimeBrowserFiles.transfer(source, into: folder, move: move)
        }
        let target = folder.appendingPathComponent(source.lastPathComponent)
        let fm = FileManager.default
        let sourceIsLink = (try? fm.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType) == .typeSymbolicLink
        if FileBrowserPaths.isSameOrInside(folder.standardizedFileURL.path, source.standardizedFileURL.path)
            || (!sourceIsLink && FileBrowserPaths.isSameOrInside(folder.resolvingSymlinksInPath().path,
                                                                 source.resolvingSymlinksInPath().path)) {
            throw FileBrowserError.intoItself
        }
        // Never overwrite, and treat a dangling link at the target as taken.
        if (try? fm.attributesOfItem(atPath: target.path)) != nil { throw FileBrowserError.targetExists }
        if move {
            try MountedFolderCoordinator.move(from: source, to: target)
        } else {
            try MountedFolderCoordinator.copy(from: source, to: target)
        }
        FileBrowserSideEffects.traceHostWrite(move ? "move" : "copy", url: target)
    }

    // MARK: Import

    func importFiles(_ urls: [URL]) {
        let folder = currentPath
        Task {
            var failed = 0
            for url in urls {
                do {
                    try await Self.offMain { try Self.importOne(url, into: folder) }
                } catch {
                    failed += 1
                }
            }
            if failed > 0 {
                present(String(format: AppLocalized("Failed to import %lld file(s). Existing files are preserved."),
                               Int64(failed)))
            }
            loadItems()
        }
    }

    nonisolated static func importOne(_ source: URL, into folder: URL) throws {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        if RuntimeBrowserFiles.isGuest(folder) {
            let target = FileBrowserPaths.join([RuntimeBrowserFiles.guestPath(folder), source.lastPathComponent])
            try RuntimeBrowserFiles.importFile(source, to: target, chat: RuntimeBrowserFiles.chat(of: folder))
        } else {
            let target = folder.appendingPathComponent(source.lastPathComponent)
            if (try? FileManager.default.attributesOfItem(atPath: target.path)) != nil { throw FileBrowserError.targetExists }
            try MountedFolderCoordinator.copy(from: source, to: target)
            FileBrowserSideEffects.traceHostWrite("import", url: target)
        }
    }

    // MARK: Selection

    func toggleSelection(_ item: FileItem) {
        if selection.contains(item.url) { selection.remove(item.url) } else { selection.insert(item.url) }
    }

    func selectAll() { selection = Set(items.map(\.url)) }

    var selectedItems: [FileItem] { items.filter { selection.contains($0.url) } }

    // MARK: Helpers

    func present(_ message: String) {
        errorMessage = message
        showError = true
    }

    nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await offMainResult(work).get()
    }

    nonisolated static func offMainResult<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: Result { try work() }) }
        }
    }
}
