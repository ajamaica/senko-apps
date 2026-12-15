import Foundation

/// One open file in a workspace. A `preview` tab (opened by a tap in the tree or quick open) is replaced by the next
/// preview; editing it or tapping it twice pins it (`preview` false).
struct CodeTab: Identifiable, Hashable {
    let id: UUID
    var path: String
    var preview: Bool
    var buffer: UInt64
    var revision: UInt64
    var kind: CodeFileKind
    var language: String
    var dirty: Bool
    var selections: [CodeSel]
    var scrollLine: UInt32
    var notice: CodeNotice?
    /// When the tab was last opened or shown (`CodeTabs`' own clock); the tab limit closes the least recent.
    var lastUsed: UInt64 = 0

    init(id: UUID = UUID(), path: String, preview: Bool = false, buffer: UInt64 = 0, revision: UInt64 = 0,
         kind: CodeFileKind = .text, language: String = "plain", dirty: Bool = false,
         selections: [CodeSel] = [CodeSel(caret: CodePos(line: 0, col: 0))], scrollLine: UInt32 = 0,
         notice: CodeNotice? = nil) {
        self.id = id; self.path = path; self.preview = preview; self.buffer = buffer; self.revision = revision
        self.kind = kind; self.language = language; self.dirty = dirty; self.selections = selections
        self.scrollLine = scrollLine; self.notice = notice
    }

    var name: String { (path as NSString).lastPathComponent }
    /// The folder `SE_RESCAN` watches for it ("" is the project root).
    var folder: String { (path as NSString).deletingLastPathComponent }

    static func == (lhs: CodeTab, rhs: CodeTab) -> Bool {
        lhs.id == rhs.id && lhs.path == rhs.path && lhs.preview == rhs.preview && lhs.buffer == rhs.buffer
            && lhs.revision == rhs.revision && lhs.kind == rhs.kind && lhs.dirty == rhs.dirty
            && lhs.selections == rhs.selections && lhs.scrollLine == rhs.scrollLine && lhs.notice == rhs.notice
            && lhs.lastUsed == rhs.lastUsed
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Whether project-relative `path` is `folder` or inside it.
func codePath(_ path: String, isWithin folder: String) -> Bool {
    folder.isEmpty || path == folder || path.hasPrefix(folder + "/")
}

/// The tabs of one workspace, in the order they opened, and the active one. Pure bookkeeping: the workspace model
/// opens and closes the engine buffers of the tabs that come and go here. Android twin: code/core/CodeTabs.kt.
struct CodeTabs: Equatable {
    /// At most this many tabs are open.
    static let limit = 20

    private(set) var open: [CodeTab] = []
    /// Setting it directly doesn't count as a use; `activate` does.
    var active: CodeTab.ID?
    private var clock: UInt64 = 0

    /// The tab at `index`; its id stays the same.
    subscript(index: Int) -> CodeTab {
        get { open[index] }
        set {
            precondition(newValue.id == open[index].id, "a tab keeps its id")
            open[index] = newValue
        }
    }

    func index(of id: CodeTab.ID) -> Int? { open.firstIndex { $0.id == id } }

    /// Opens `path` and makes it active, or activates the tab it already has (opened as a pin, it pins that tab). A
    /// preview replaces the clean preview tab in its place. Past `limit`, the least recently used clean tab other than
    /// the active one closes, kept or preview; a tab with unsaved edits never does. When every other tab has unsaved
    /// edits, nothing opens, nothing changes, and the answer is nil.
    @discardableResult
    mutating func open(_ path: String, preview: Bool) -> CodeTab.ID? {
        if let index = open.firstIndex(where: { $0.path == path }) {
            if !preview { open[index].preview = false }
            activate(open[index].id)
            return open[index].id
        }
        var tab = CodeTab(path: path, preview: preview)
        let previewIndex = preview ? open.firstIndex(where: \.preview) : nil
        if let index = previewIndex, !open[index].dirty {
            tab.lastUsed = tick()
            open[index] = tab
            active = tab.id
            return tab.id
        }
        // The limit first, so a refused open changes nothing.
        var closing: Int?
        if open.count >= Self.limit {
            closing = open.indices.filter { !open[$0].dirty && open[$0].id != active }
                .min { open[$0].lastUsed < open[$1].lastUsed }
            guard closing != nil else { return nil }
        }
        // A dirty preview isn't replaced: it is kept.
        if let index = previewIndex { open[index].preview = false }
        if let closing { open.remove(at: closing) }
        tab.lastUsed = tick()
        open.append(tab)
        active = tab.id
        return tab.id
    }

    /// Shows the tab (a use, for the tab limit).
    mutating func activate(_ id: CodeTab.ID) {
        guard let index = index(of: id) else { return }
        open[index].lastUsed = tick()
        active = id
    }

    /// Restoring: the tabs take their saved recency (a tab without one keeps the use its open counted), and the clock
    /// moves past it, so the next use is the newest.
    mutating func restoreUse(_ saved: [String: UInt64]) {
        for index in open.indices {
            if let used = saved[open[index].path], used > 0 { open[index].lastUsed = used }
        }
        clock = max(clock, open.map(\.lastUsed).max() ?? 0)
    }

    private mutating func tick() -> UInt64 {
        clock += 1
        return clock
    }

    /// Keeps the tab open when the next preview opens.
    mutating func pin(_ id: CodeTab.ID) {
        guard let index = index(of: id) else { return }
        open[index].preview = false
    }

    /// Closes the tab; the active tab after it (the closed one's right neighbour, else its left).
    @discardableResult
    mutating func close(_ id: CodeTab.ID) -> CodeTab.ID? {
        guard let index = index(of: id) else { return active }
        open.remove(at: index)
        if active == id {
            active = open.indices.contains(index) ? open[index].id : open.last?.id
        }
        return active
    }

    /// A file or folder moved from `from` to `to`: the tabs at or under it follow.
    mutating func renamed(from: String, to: String) {
        for index in open.indices where codePath(open[index].path, isWithin: from) {
            open[index].path = to + open[index].path.dropFirst(from.count)
        }
    }

    /// `path` was deleted outside the app (a rescan found it gone): clean tabs at or under it close; a tab with unsaved
    /// edits stays open as unsaved, with the `deletedOnDisk` notice, so saving it writes the file again.
    mutating func deleted(_ path: String) {
        for tab in open where codePath(tab.path, isWithin: path) {
            if tab.dirty {
                if let index = index(of: tab.id) { open[index].notice = .deletedOnDisk; open[index].preview = false }
            } else {
                close(tab.id)
            }
        }
    }
}
