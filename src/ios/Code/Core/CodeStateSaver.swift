import Foundation
import Observation

/// The workspace's pane widths and whether Files is hidden (wide layout), kept with the project's state.
struct CodePanes: Equatable, Sendable {
    /// Dragged widths; nil: the layout's defaults.
    var files: Double?
    var senko: Double?
    var filesHidden = false
}

/// Writes a workspace's state (tabs, cursors, scroll lines, tab recency, the phone tab, pane widths, expanded folders,
/// recent files) to the project's app data: 500 ms after the last change, and at once on `flush` (leaving the
/// foreground, closing). It watches `snapshot` itself (Observation), so every change the snapshot reads is saved
/// without the model calling in. Nothing is written before `start` (the saved tabs are back): an empty, half-loaded
/// workspace never overwrites the saved state. Android twin: code/core/CodeStateSaver.kt.
@MainActor
final class CodeStateSaver {
    private let delay: Duration
    private let snapshot: @MainActor () -> CodeProjectState
    private let write: @MainActor (CodeProjectState) async throws -> Void
    private var timer: Task<Void, Never>?
    /// What was last written (or loaded): an unchanged snapshot isn't written again.
    private var last: CodeProjectState?
    /// The write in flight, if any.
    private var writing: Task<Void, Error>?
    private(set) var started = false
    private var stopped = false

    init(delay: Duration = .milliseconds(500), snapshot: @escaping @MainActor () -> CodeProjectState,
         write: @escaping @MainActor (CodeProjectState) async throws -> Void) {
        self.delay = delay
        self.snapshot = snapshot
        self.write = write
    }

    /// The saved state is restored: from now on every change is written.
    func start(saved: CodeProjectState) {
        guard !started, !stopped else { return }
        started = true
        last = saved
        track()
        changed()
    }

    /// Writes now, if anything changed since the last successful write. Writes never overlap: a flush waits for one in
    /// flight and then snapshots, so the newest state always lands last. A failed write leaves `last` alone, so the next
    /// change or flush writes again.
    func flush() async {
        timer?.cancel()
        timer = nil
        guard started else { return }
        while let current = writing {
            _ = await current.result
            if writing == current { writing = nil }
        }
        let state = snapshot()
        guard state != last else { return }
        let task = Task { @MainActor in try await write(state) }
        writing = task
        defer { if writing == task { writing = nil } }
        do {
            try await task.value
            last = state
        } catch {
            // Kept unsaved: the next change or flush tries again.
        }
    }

    /// The last write, then nothing more (the workspace closed).
    func stop() async {
        await flush()
        stopped = true
        timer?.cancel()
    }

    private func track() {
        guard started, !stopped else { return }
        // onChange runs once, before the change lands: watch again (and wait) once it has.
        withObservationTracking { _ = snapshot() } onChange: { [weak self] in
            Task { @MainActor in
                self?.track()
                self?.changed()
            }
        }
    }

    private func changed() {
        guard started, !stopped else { return }
        timer?.cancel()
        let delay = delay
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    // MARK: Snapshot and restore

    /// The state to write for these tabs and panes.
    static func snapshot(tabs: [CodeTab], active: Int?, phoneTab: CodePhoneTab, panes: CodePanes, expanded: Set<String>,
                         recentFiles: [String]) -> CodeProjectState {
        var widths: [String: Double] = [:]
        widths[paneFiles] = panes.files
        widths[paneSenko] = panes.senko
        return CodeProjectState(
            tabs: tabs.map { CodeTabState(path: $0.path, selections: $0.selections, scrollLine: $0.scrollLine, lastUsed: $0.lastUsed) },
            activeTab: active, expandedFolders: expanded.sorted(), paneWidths: widths, recentFiles: recentFiles,
            phoneTab: phoneTab.rawValue, filesHidden: panes.filesHidden)
    }

    /// The panes a saved state had.
    static func panes(_ state: CodeProjectState) -> CodePanes {
        CodePanes(files: state.paneWidths[paneFiles], senko: state.paneWidths[paneSenko], filesHidden: state.filesHidden)
    }

    /// The phone tab a saved state had; a project opens on Senko.
    static func phoneTab(_ state: CodeProjectState) -> CodePhoneTab {
        state.phoneTab.flatMap(CodePhoneTab.init(rawValue:)) ?? .senko
    }

    static let paneFiles = "files"
    static let paneSenko = "senko"
}
