#if DEBUG
import QuartzCore
import UIKit

/// Debug builds only (compiled out of release): `-codeGateFixture senko` with `-codeTestFolder <uuid>` runs the Phase 1
/// performance scenarios inside the app (docs/design/code/perf-gate.md, "In the app"). It clones nothing: the test
/// store's library must already hold a `senko` folder, a copy of this repository put there from the Mac. At launch it
/// opens that folder through Code's own route (`requestCodeProject`), and the workspace runs the scenarios through its
/// model and text view, appending one JSON line per run to `gate.jsonl` beside the test store. Android twin:
/// code/core/CodeGateFixture.kt.
@MainActor
enum CodeGateFixture {
    static let name = "senko"
    static let typePath = "build/code-gate/type_5000.rs"
    static let highlightPath = "build/code-gate/highlight_20000.rs"

    private static var requested: CFTimeInterval?
    private static var ran = false

    static var isOn: Bool { UserDefaults.standard.string(forKey: "codeGateFixture") == name }

    /// Called once the Code presenter is up: writes the long files, then opens the copy after the launch settles.
    static func startIfAsked() {
        guard isOn, requested == nil, UserDefaults.standard.string(forKey: "codeTestFolder") != nil else { return }
        let root = CodeStore.applicationStore().library.appendingPathComponent(name, isDirectory: true)
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(".gitignore").path) else { return }
        writeLongFiles(root)
        requested = 0
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            requested = CACurrentMediaTime()
            DeepLinkCoordinator.shared.requestCodeProject(root)
        }
    }

    /// The 5,000- and 20,000-line Rust files repeat `linux.rs`, as in Phase 1, under the ignored `build/` folder.
    private static func writeLongFiles(_ root: URL) {
        guard let source = try? String(contentsOf: root.appendingPathComponent("src/shared/core/runtime/src/linux.rs"), encoding: .utf8)
        else { return }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        func repeated(_ count: Int) -> String {
            (0..<count).map { lines[lines.startIndex + $0 % lines.count] }.joined(separator: "\n") + "\n"
        }
        let folder = root.appendingPathComponent("build/code-gate", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? repeated(5_000).write(to: root.appendingPathComponent(typePath), atomically: true, encoding: .utf8)
        try? repeated(20_000).write(to: root.appendingPathComponent(highlightPath), atomically: true, encoding: .utf8)
    }

    /// The workspace's task: runs the scenarios once per launch on the gate's project.
    static func run(_ model: CodeWorkspaceModel) async {
        guard isOn, !ran, let start = requested, start > 0, model.project.title == name else { return }
        ran = true
        var out: [String: Any] = ["platform": "ios-simulator"]
        let probe = CodeGateProbe()

        // Tree: the request to the root's rows on screen in the Files tab.
        while model.loading || model.tree.rows.isEmpty { try? await Task.sleep(for: .milliseconds(1)) }
        model.phoneTab = .files
        await frame()
        out["tree_shown_ms"] = ms(since: start)
        out["tree_root_rows"] = model.tree.rows.count

        // The Phase 1 tree: every folder down to three levels expanded through the tree's model.
        probe.start()
        var t = CACurrentMediaTime()
        var level = model.tree.rows.filter(\.entry.dir).map(\.entry.path)
        var folders = 0
        for _ in 0..<3 {
            var next: [String] = []
            for folder in level where model.tree.expand(folder) {
                folders += 1
                next += model.tree.rows.filter { $0.entry.dir && model.tree.parent(of: $0.entry.path) == folder }.map(\.entry.path)
            }
            level = next
        }
        await frame()
        out["tree3_ms"] = ms(since: t)
        out["tree3_folders"] = folders
        out["tree3_rows"] = model.tree.rows.count
        out["tree3_main_stall_ms"] = probe.stop()
        for folder in model.tree.rows.filter({ $0.depth == 0 && $0.entry.dir }).map(\.entry.path) { model.tree.collapse(folder) }

        // Search: time to the first result shown, and to the whole answer; five in a row.
        let search = CodeSearchModel(host: model, backend: model.coordinator)
        search.query.pattern = "ChatStore"
        var first: [Double] = [], done: [Double] = []
        for _ in 0..<5 {
            t = CACurrentMediaTime()
            search.run()
            while search.results.isEmpty && search.running { try? await Task.sleep(for: .milliseconds(1)) }
            await frame()
            first.append(ms(since: t))
            while search.running { try? await Task.sleep(for: .milliseconds(1)) }
            done.append(ms(since: t))
        }
        out["search_first_ms"] = first
        out["search_done_ms"] = done
        out["search_matches"] = search.matchCount
        out["search_files"] = search.results.count

        // Typing: 200 keystrokes in the middle of the 5,000-line file, each through the text view and drawn.
        model.phoneTab = .code
        await model.show(typePath, selection: CodeSel(caret: CodePos(line: 2_500, col: 0)))
        guard let view = await textView(model) else { return write(out, error: "no editor") }
        await frame()
        probe.start()
        var keys: [Double] = []
        for _ in 0..<200 {
            keys.append(keystroke(view))
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(400))
        out["type5000_key_ms"] = summary(keys)
        out["type5000_main_stall_ms"] = probe.stop()

        // 20,000 lines: open at the last screen while keys arrive every 8 ms; then 50 keystrokes there.
        let last = CodeSel(caret: CodePos(line: 19_999, col: 0))
        probe.start()
        let typist = CodeGateTypist(view: view)
        typist.start(every: 0.008, for: 0.6)
        t = CACurrentMediaTime()
        await model.show(highlightPath, selection: last)
        view.layoutIfNeeded()
        draw(view)
        out["highlight20000_open_ms"] = ms(since: t)
        try? await Task.sleep(for: .milliseconds(700))
        out["highlight20000_during_key_ms"] = summary(typist.latencies)
        out["highlight20000_main_stall_ms"] = probe.stop()
        probe.start()
        keys = []
        for _ in 0..<50 {
            keys.append(keystroke(view))
            try? await Task.sleep(for: .milliseconds(30))
        }
        try? await Task.sleep(for: .milliseconds(400))
        out["highlight20000_after_key_ms"] = summary(keys)
        out["highlight20000_after_main_stall_ms"] = probe.stop()

        // Leave the project as it opened (no tabs, Senko tab), so the next launch measures the same thing.
        try? await model.flush()
        for tab in model.tabs { _ = await model.closeTab(tab.id) }
        model.phoneTab = .senko
        try? await Task.sleep(for: .seconds(1))
        write(out, error: nil)
    }

    private static func keystroke(_ view: CodeTextView) -> Double {
        let t = CACurrentMediaTime()
        view.insertText("x")
        view.layoutIfNeeded()
        draw(view)
        return ms(since: t)
    }

    static func draw(_ view: UIView) {
        view.layer.displayIfNeeded()
        for sub in view.subviews { sub.layer.displayIfNeeded() }
    }

    private static func textView(_ model: CodeWorkspaceModel) async -> CodeTextView? {
        for _ in 0..<5_000 {
            if let view = model.gateTextView, view.window != nil { return view }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return nil
    }

    /// The next two screen refreshes: what was laid out is on screen.
    private static func frame() async {
        for _ in 0..<2 { await CodeGateFrame.next() }
    }

    private static func ms(since t: CFTimeInterval) -> Double { ((CACurrentMediaTime() - t) * 1000 * 100).rounded() / 100 }

    static func summary(_ values: [Double]) -> [String: Double] {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return [:] }
        func at(_ q: Double) -> Double { sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * q).rounded()))] }
        return ["n": Double(sorted.count), "median": at(0.5), "p95": at(0.95), "max": sorted.last!]
    }

    private static func write(_ out: [String: Any], error: String?) {
        var out = out
        if let error { out["error"] = error }
        let file = CodeStore.applicationStore().library.deletingLastPathComponent().appendingPathComponent("gate.jsonl")
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys]) else { return }
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        handle.seekToEndOfFile()
        handle.write(data + Data("\n".utf8))
        try? handle.close()
    }
}

/// How late the main thread runs work posted to it every 4 ms: the longest wait is the longest a keystroke or a frame
/// would have waited.
final class CodeGateProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var worst = 0.0
    private var running = false

    func start() {
        lock.withLock { worst = 0; running = true }
        Thread.detachNewThread { [self] in
            while lock.withLock({ running }) {
                let posted = CACurrentMediaTime()
                DispatchQueue.main.async { [self] in
                    let late = (CACurrentMediaTime() - posted) * 1000
                    lock.withLock { worst = max(worst, late) }
                }
                usleep(4_000)
            }
        }
    }

    func stop() -> Double {
        lock.withLock { running = false; return (worst * 100).rounded() / 100 }
    }
}

/// Keystrokes posted to the main thread on a timer from another thread, each timed from when it was posted to when it
/// was drawn: one that waits behind a long call shows the wait.
final class CodeGateTypist: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    private weak var view: CodeTextView?

    init(view: CodeTextView) { self.view = view }

    var latencies: [Double] { lock.withLock { values } }

    func start(every interval: TimeInterval, for duration: TimeInterval) {
        Thread.detachNewThread { [self] in
            let end = CACurrentMediaTime() + duration
            while CACurrentMediaTime() < end {
                let posted = CACurrentMediaTime()
                DispatchQueue.main.async { [self] in
                    MainActor.assumeIsolated {
                        guard let view else { return }
                        view.insertText("y")
                        view.layoutIfNeeded()
                        CodeGateFixture.draw(view)
                    }
                    let late = (CACurrentMediaTime() - posted) * 1000
                    lock.withLock { values.append((late * 100).rounded() / 100) }
                }
                usleep(UInt32(interval * 1_000_000))
            }
        }
    }
}

/// One CADisplayLink tick.
@MainActor
final class CodeGateFrame: NSObject {
    private var continuation: CheckedContinuation<Void, Never>?
    private var link: CADisplayLink?

    static func next() async {
        let frame = CodeGateFrame()
        await withCheckedContinuation { continuation in
            frame.continuation = continuation
            let link = CADisplayLink(target: frame, selector: #selector(tick))
            frame.link = link
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick() {
        link?.invalidate()
        link = nil
        continuation?.resume()
        continuation = nil
    }
}
#endif
