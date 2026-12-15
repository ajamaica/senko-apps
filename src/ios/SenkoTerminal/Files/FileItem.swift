import Foundation

/// One entry in a file browser listing. `url` is either a host file URL or a guest
/// `senko-runtime:` URL; for a link, the kind, size and date are the target's.
struct FileItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isSymlink: Bool
    let size: Int64
    let modified: Date?
    /// The file a link resolves to, or `name` for everything else, including a dangling link.
    let targetName: String

    var id: URL { url }

    init(url: URL, name: String, directory: Bool, symlink: Bool, size: Int64, modified: Date?,
         targetName: String? = nil) {
        self.url = url
        self.name = name
        isDirectory = directory
        isSymlink = symlink
        self.size = size
        self.modified = modified
        self.targetName = targetName ?? name
    }

    /// Reads a host entry. A link takes its target's kind, size and date; a dangling link
    /// is kept as a plain entry so it can still be deleted. Nil when nothing is there.
    init?(url: URL) {
        let fm = FileManager.default
        guard let own = try? fm.attributesOfItem(atPath: url.path) else { return nil }
        let isLink = (own[.type] as? FileAttributeType) == .typeSymbolicLink
        let resolved = url.resolvingSymlinksInPath()
        let target = isLink ? try? fm.attributesOfItem(atPath: resolved.path) : nil
        let shown = target ?? own
        self.init(url: url, name: url.lastPathComponent,
                  directory: (shown[.type] as? FileAttributeType) == .typeDirectory,
                  symlink: isLink,
                  size: (shown[.size] as? NSNumber)?.int64Value ?? 0,
                  modified: shown[.modificationDate] as? Date,
                  targetName: target == nil ? nil : resolved.lastPathComponent)
    }

    var isHidden: Bool { name.hasPrefix(".") }
    /// The lowercased extension of the file itself: a link's target, not the link's own name.
    var fileExtension: String { (targetName as NSString).pathExtension.lowercased() }

    /// SF Symbol by kind (`SuiteFileIcon`).
    var iconName: String { SuiteFileIcon.symbol(fileName: targetName, directory: isDirectory) }

    /// The symbol a row draws: always the outline form of `iconName`.
    var rowSymbol: String { SuiteFileIcon.outline(fileName: targetName, directory: isDirectory) }

    /// "size · date" under the name; folders show only the date.
    var detailText: String {
        let date = formattedDate
        guard !isDirectory else { return date }
        let size = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        return date.isEmpty ? size : size + " · " + date
    }

    /// Today → time, yesterday → "Yesterday", this week → weekday, older → short date.
    var formattedDate: String { FileDates.text(for: modified) }
}

enum FileDates {
    static func text(for date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "" }
        let locale = AppBundle.locale
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return AppLocalized("Yesterday")
        }
        if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now), date > weekAgo, date < now {
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.setLocalizedDateFormatFromTemplate("EEEE")
            return formatter.string(from: date)
        }
        return date.formatted(Date.FormatStyle(date: .numeric, time: .omitted, locale: locale))
    }
}

/// Sort keys, stored in `fileBrowser.sortKey` by raw value.
enum FileSortKey: String, CaseIterable, Identifiable, Sendable {
    case name, modified, size, kind
    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: AppLocalized("Name")
        case .modified: AppLocalized("Date modified")
        case .size: AppLocalized("Size")
        case .kind: AppLocalized("Kind")
        }
    }

    var symbol: String {
        switch self {
        case .name: "textformat"
        case .modified: "calendar"
        case .size: "internaldrive"
        case .kind: "square.grid.2x2"
        }
    }
}

/// The browser's sort and filter settings.
struct FileListOrder: Equatable, Sendable {
    var key: FileSortKey = .name
    var ascending = true
    var foldersFirst = true
    var showHidden = false

    static let sortKeyDefaultsKey = "fileBrowser.sortKey"
    static let ascendingDefaultsKey = "fileBrowser.sortAscending"
    static let foldersFirstDefaultsKey = "fileBrowser.foldersFirst"
    static let showHiddenDefaultsKey = "fileBrowser.showHidden"

    func apply(to items: [FileItem]) -> [FileItem] {
        items.filter { showHidden || !$0.isHidden }.sorted(by: inOrder)
    }

    /// Folders first (when on) is not reversed by a descending sort; everything else is.
    func inOrder(_ a: FileItem, _ b: FileItem) -> Bool {
        if foldersFirst, a.isDirectory != b.isDirectory { return a.isDirectory }
        let result = compare(a, b)
        return ascending ? result == .orderedAscending : result == .orderedDescending
    }

    private func compare(_ a: FileItem, _ b: FileItem) -> ComparisonResult {
        let byName = a.name.localizedCaseInsensitiveCompare(b.name)
        let primary: ComparisonResult
        switch key {
        case .name: return byName == .orderedSame ? a.name.compare(b.name) : byName
        case .modified: primary = order(a.modified ?? .distantPast, b.modified ?? .distantPast)
        case .size: primary = order(a.size, b.size)
        case .kind: primary = order(a.isDirectory ? "" : a.fileExtension, b.isDirectory ? "" : b.fileExtension)
        }
        guard primary == .orderedSame else { return primary }
        return byName == .orderedSame ? a.name.compare(b.name) : byName
    }

    private func order<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}
