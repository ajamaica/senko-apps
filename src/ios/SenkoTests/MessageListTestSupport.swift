import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Shared fixtures for the message-list tests (chat-core PR 7).
///
/// Characterisation goldens live in `MessageListGoldens.swift`. When a
/// transcript differs from its golden, the actual text is written to
/// `$ML_GOLDEN_DIR/<name>.txt` (pass `TEST_RUNNER_ML_GOLDEN_DIR=…` to
/// xcodebuild), or to the test's temporary directory, so a run on the old code
/// can re-record them.
enum MLGolden {
    static func check(_ name: String, _ actual: String, _ expected: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let record = ProcessInfo.processInfo.environment["ML_RECORD"] == "1"
        if actual != expected || record {
            let dir = ProcessInfo.processInfo.environment["ML_GOLDEN_DIR"]
                ?? NSTemporaryDirectory() + "ml-goldens"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? actual.write(toFile: dir + "/\(name).txt", atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(actual, expected, "golden \(name)", file: file, line: line)
    }

    static func f(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }

    /// Hosted transcripts: in the environment the goldens were recorded in
    /// (same fingerprint) the whole transcript must match, geometry within
    /// `tolerance`. Elsewhere (another device model or text metrics, e.g. CI)
    /// only the environment-independent part is compared — see
    /// `environmentIndependent`. `ML_FORCE_FALLBACK=1` forces the fallback.
    @MainActor
    static func checkHosted(_ name: String, _ actual: String, _ expected: String, host: MLListHost,
                            tolerance: Double = 0.5, file: StaticString = #filePath, line: UInt = #line) {
        let env = ProcessInfo.processInfo.environment
        let fingerprint = host.fingerprint
        if env["ML_RECORD"] == "1" {
            let dir = env["ML_GOLDEN_DIR"] ?? NSTemporaryDirectory() + "ml-goldens"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? fingerprint.write(toFile: dir + "/hostedFingerprint.txt", atomically: true, encoding: .utf8)
        }
        if fingerprint == MLGoldens.hostedFingerprint && env["ML_FORCE_FALLBACK"] != "1" {
            checkGeometry(name, actual, expected, tolerance: tolerance, file: file, line: line)
        } else {
            NSLog("[MLGolden] %@: fallback comparison (fingerprint %@)", name, fingerprint)
            check(name + "-portable", environmentIndependent(actual), environmentIndependent(expected),
                  file: file, line: line)
        }
    }

    /// Geometry keys (and flags that follow from geometry) dropped by the
    /// fallback: offsets, heights, insets, visible index sets, screen
    /// positions, the row at the viewport top, `atFirstTurn` (whether the
    /// first row shows depends on how tall the rows are) and the realised-cell
    /// id lines. Kept: item lists, streaming ranges, modes, atBottom /
    /// nearBottom / defer / pin, suspension.
    static let geometryKeys: Set<String> = ["offset", "content", "maxOff", "insetB", "insetT", "visible", "screenY",
                                            "top", "atFirstTurn"]

    static func environmentIndependent(_ transcript: String) -> String {
        transcript.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
            if line.hasPrefix("ids:") { return nil }
            let kept = line.split(separator: " ").filter { token in
                guard let eq = token.firstIndex(of: "=") else { return true }
                return !geometryKeys.contains(String(token[..<eq]))
            }
            return kept.joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// Like `check`, but `key=number` tokens whose key is in `tolerant` may
    /// differ by up to `tolerance` (geometry measured from live SwiftUI cells).
    static func checkGeometry(_ name: String, _ actual: String, _ expected: String,
                              tolerant: Set<String> = ["offset", "content", "maxOff", "screenY", "insetB", "insetT"],
                              tolerance: Double = 0.5,
                              file: StaticString = #filePath, line: UInt = #line) {
        func tokens(_ s: String) -> [String] { s.components(separatedBy: CharacterSet.whitespacesAndNewlines) }
        let a = tokens(actual), e = tokens(expected)
        var same = a.count == e.count
        if same {
            for (x, y) in zip(a, e) where x != y {
                let px = x.split(separator: "=", maxSplits: 1), py = y.split(separator: "=", maxSplits: 1)
                guard px.count == 2, py.count == 2, px[0] == py[0], tolerant.contains(String(px[0])),
                      let vx = Double(px[1]), let vy = Double(py[1]), abs(vx - vy) <= tolerance else { same = false; break }
            }
        }
        if same && ProcessInfo.processInfo.environment["ML_RECORD"] != "1" { return }
        check(name, actual, same ? actual : expected, file: file, line: line)
    }
}

/// Gives every UUID a short, stable label in order of first appearance, so
/// transcripts can be compared across runs.
final class MLNames {
    private var labels: [UUID: String] = [:]
    private var counters: [String: Int] = [:]

    func name(_ id: UUID, _ prefix: String = "m") -> String {
        if let l = labels[id] { return l }
        let n = counters[prefix, default: 0]
        counters[prefix] = n + 1
        let l = "\(prefix)\(n)"
        labels[id] = l
        return l
    }

    /// Label every message and block in order so later references are stable.
    func register(_ messages: [ChatMessage]) {
        for m in messages {
            _ = name(m.id)
            for b in m.blocks { _ = name(b.id, "b") }
        }
    }

    func item(_ item: MessageListItem) -> String {
        switch item {
        case .wholeMessage(let id): return "W(\(name(id)))"
        case .assistantHeader(let id): return "H(\(name(id)))"
        case .assistantBlock(let mid, let bid): return "B(\(name(mid)),\(name(bid, "b")))"
        case .assistantFooter(let id): return "F(\(name(id)))"
        }
    }

    /// Replace every UUID string in `text` with its label (unknown ids get a
    /// fresh `u` label).
    func redact(_ text: String) -> String {
        let pattern = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        var out = text
        let ns = text as NSString
        let matches = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() {
            let s = ns.substring(with: m.range)
            guard let id = UUID(uuidString: s) else { continue }
            let label = labels[id] ?? name(id, "u")
            out = (out as NSString).replacingCharacters(in: m.range, with: label)
        }
        return out
    }
}

/// Message builders.
enum MLFixture {
    static func user(_ text: String, queued: Bool = false) -> ChatMessage {
        ChatMessage(role: .user, content: text, isQueued: queued)
    }

    static func assistant(_ blocks: [AssistantBlock]) -> ChatMessage {
        ChatMessage(role: .assistant, content: "", blocks: blocks)
    }

    static func text(_ s: String) -> AssistantBlock { AssistantBlock(kind: .text, content: s) }

    static func shell(_ cmd: String, _ status: ToolBlockStatus = .success) -> AssistantBlock {
        AssistantBlock(kind: .shellTool(command: cmd), content: "ok", toolStatus: status, toolUseId: "tu-\(cmd)")
    }

    static let paragraph = "Swift is a general-purpose programming language built using a modern approach to safety, performance and software design patterns. "

    /// `turns` user/assistant pairs whose replies are a few paragraphs each.
    static func conversation(turns: Int, paragraphs: Int = 3) -> [ChatMessage] {
        var out: [ChatMessage] = []
        for t in 0..<turns {
            out.append(user("Question \(t): tell me about item \(t) in some detail please."))
            let body = (0..<paragraphs).map { p in "Paragraph \(p) of answer \(t). " + paragraph }
                .joined(separator: "\n\n")
            out.append(assistant([text(body)]))
        }
        return out
    }
}

/// A bare collection view driving `MessageListLayout` with `count` plain items,
/// for frame-level characterisation without cells or SwiftUI.
@MainActor
final class MLLayoutRig: NSObject, UICollectionViewDataSource {
    let layout = MessageListLayout()
    let cv: UICollectionView
    var count: Int

    init(count: Int, width: CGFloat = 390, height: CGFloat = 600, spacing: CGFloat = 8) {
        self.count = count
        layout.itemSpacing = spacing
        // Layout tests must not depend on whether the simulator has the app frontmost.
        layout.isAppActive = { true }
        cv = UICollectionView(frame: CGRect(x: 0, y: 0, width: width, height: height),
                              collectionViewLayout: layout)
        super.init()
        cv.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "c")
        cv.dataSource = self
        cv.reloadData()
        _ = cv.numberOfItems(inSection: 0)
        layout.prepare()
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { 1 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        collectionView.dequeueReusableCell(withReuseIdentifier: "c", for: indexPath)
    }

    func setCount(_ n: Int) {
        count = n
        cv.reloadData()
        _ = cv.numberOfItems(inSection: 0)
        layout.prepare()
    }

    func relayout() { layout.prepare() }

    func attrs(_ i: Int) -> UICollectionViewLayoutAttributes {
        layout.layoutAttributesForItem(at: IndexPath(item: i, section: 0))!
    }

    /// Feed a self-sizing result for item `i` through the layout's
    /// invalidation hook (the path UIKit takes); returns the offset adjustment.
    @discardableResult
    func commit(_ i: Int, _ height: CGFloat) -> CGFloat {
        let original = attrs(i).copy() as! UICollectionViewLayoutAttributes
        let preferred = original.copy() as! UICollectionViewLayoutAttributes
        preferred.size.height = height
        let ctx = layout.invalidationContext(forPreferredLayoutAttributes: preferred, withOriginalAttributes: original)
        return ctx.contentOffsetAdjustment.y
    }

    func shouldInvalidate(_ i: Int, from original: CGFloat, to preferred: CGFloat) -> Bool {
        let o = attrs(i).copy() as! UICollectionViewLayoutAttributes
        o.size.height = original
        let p = o.copy() as! UICollectionViewLayoutAttributes
        p.size.height = preferred
        return layout.shouldInvalidateLayout(forPreferredLayoutAttributes: p, withOriginalAttributes: o)
    }

    func frames() -> String {
        var lines: [String] = []
        for i in 0..<count {
            let f = attrs(i).frame
            lines.append("\(i) y=\(MLGolden.f(f.minY)) h=\(MLGolden.f(f.height)) w=\(MLGolden.f(f.width))")
        }
        lines.append("total=\(MLGolden.f(layout.collectionViewContentSize.height))")
        return lines.joined(separator: "\n")
    }

    func caches() -> String {
        (0..<count).map { i in
            "\(i) cache=\(layout.cachedHeight(at: i).map(MLGolden.f) ?? "-") pre=\(layout.precalcHeight(at: i).map(MLGolden.f) ?? "-")"
        }.joined(separator: "\n")
    }
}

/// Hosts the real `CollectionViewMessageListV3` in a window for scripted
/// scenarios (initial load, streaming, browsing, jumps, width changes).
@MainActor
final class MLListHost {
    let vm = AIChatViewModel()
    private(set) var window: UIWindow!
    let names = MLNames()

    /// Inputs `AIChatView` would normally pass in.
    final class Params: ObservableObject {
        @Published var inputFocused = false
        @Published var inputBarHeight: CGFloat = 50
        @Published var floatingBarHeight: CGFloat = 60
        @Published var maxContentWidth: CGFloat = 0
    }
    let params = Params()

    struct Root: View {
        @ObservedObject var vm: AIChatViewModel
        @ObservedObject var params: Params
        var body: some View {
            CollectionViewMessageListV3(vm: vm, inputFocused: params.inputFocused,
                                        maxContentWidth: params.maxContentWidth,
                                        floatingBarHeight: params.floatingBarHeight,
                                        inputBarHeight: params.inputBarHeight)
                .ignoresSafeArea()
        }
    }

    private var restoreAccessibility: (() -> Void)?

    func start(width: CGFloat = 390, height: CGFloat = 700) async throws {
        // SwiftUI only builds accessibility nodes under automation (as SlidesHosting does).
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        if let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
           let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") {
            let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
            let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
            let previous = enabled()
            enable(1)
            restoreAccessibility = { enable(previous); dlclose(handle) }
        }
        var scene: UIWindowScene?
        for attempt in 0..<100 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            scene = scenes.first { $0.activationState == .foregroundActive }
                ?? (attempt >= 20 ? scenes.first { $0.activationState == .foregroundInactive } : nil)
            if scene != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let s = try XCTUnwrap(scene, "test host window scene")
        let w = UIWindow(windowScene: s)
        w.frame = CGRect(x: 0, y: 0, width: width, height: height)
        w.rootViewController = UIHostingController(rootView: Root(vm: vm, params: params))
        w.makeKeyAndVisible()
        window = w
        settle(0.3)
        NSLog("[MLHost] appState=%d scene=%d", UIApplication.shared.applicationState.rawValue, s.activationState.rawValue)
        fingerprint = computeFingerprint()
    }

    func stop() {
        restoreAccessibility?()
        restoreAccessibility = nil
        window?.rootViewController = nil
        window?.isHidden = true
        window = nil
    }

    func settle(_ seconds: TimeInterval = 0.4) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window?.layoutIfNeeded()
        }
    }

    var cv: NoAnimationCollectionView {
        func find(_ v: UIView) -> NoAnimationCollectionView? {
            if let cv = v as? NoAnimationCollectionView { return cv }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        return find(window)!
    }

    var coordinator: CollectionViewMessageListV3.Coordinator {
        cv.delegate as! CollectionViewMessageListV3.Coordinator
    }

    var layout: MessageListLayout { cv.collectionViewLayout as! MessageListLayout }

    var items: [MessageListItem] {
        (cv.dataSource as! UICollectionViewDiffableDataSource<CollectionViewMessageListV3.Section, MessageListItem>)
            .snapshot().itemIdentifiers
    }

    /// The session-load path: messages land while `isLoadingSession` is true.
    func load(_ messages: [ChatMessage], warm: Bool = true) {
        names.register(messages)
        // As loadSession does: finished text is rendered up front.
        for m in messages where m.role == .assistant {
            for b in m.blocks where b.kind == .text && !b.content.isEmpty { vm.cacheAttributedString(for: b) }
        }
        vm.isLoadingSession = true
        vm.messages = messages
        settle(0.1)
        vm.isLoadingSession = false
        settle(0.8)
        quiesce()
        if warm { self.warm() }
    }

    /// Scroll the whole transcript through once (as a user reading it would)
    /// so every row has really measured, then jump back to the bottom.
    /// Without this, which rows measure during a load depends on timing and
    /// the geometry is not repeatable (the assistant header estimate is 28pt
    /// against a measured 24.3pt).
    func warm() {
        let coord = coordinator
        coord.scrollViewWillBeginDragging(cv)
        var y: CGFloat = -cv.adjustedContentInset.top
        while y < maxOffset {
            cv.contentOffset.y = y
            coord.scrollViewDidScroll(cv)
            settle(0.1)
            y += cv.bounds.height * 0.6
        }
        coord.scrollViewDidEndDragging(cv, willDecelerate: false)
        settle(0.2)
        vm.forceScrollToBottom.send()
        settle(0.8)
        quiesce()
    }

    /// Run the loop until offset and content height hold still for `stable`
    /// seconds (bounded by `limit`), so async self-sizing has landed.
    func quiesce(stable: TimeInterval = 0.6, limit: TimeInterval = 5) {
        let end = Date().addingTimeInterval(limit)
        var last = (cv.contentOffset.y, cv.contentSize.height)
        var since = Date()
        while Date() < end {
            settle(0.05)
            let now = (cv.contentOffset.y, cv.contentSize.height)
            if abs(now.0 - last.0) > 0.01 || abs(now.1 - last.1) > 0.01 { last = now; since = Date() }
            else if Date().timeIntervalSince(since) >= stable { return }
        }
    }

    func append(_ message: ChatMessage) {
        names.register([message])
        vm.messages.append(message)
    }

    var maxOffset: CGFloat { cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom }

    var atBottom: Bool { abs(maxOffset - cv.contentOffset.y) <= 1 || (maxOffset <= 0 && cv.contentOffset.y <= 1) }

    /// Item index of the first item whose frame reaches below the viewport top.
    var topVisibleItem: String {
        let top = cv.contentOffset.y + cv.adjustedContentInset.top
        let its = items
        for (i, item) in its.enumerated() {
            guard let a = layout.layoutAttributesForItem(at: IndexPath(item: i, section: 0)) else { continue }
            if a.frame.maxY > top + 0.5 { return names.item(item) }
        }
        return "-"
    }

    /// Rounded scroll geometry (offset, content height, insets, max offset).
    var geometry: String {
        func r(_ v: CGFloat) -> String { String(Int(v.rounded())) }
        return "offset=\(r(cv.contentOffset.y)) content=\(r(cv.contentSize.height)) insetB=\(r(cv.contentInset.bottom))"
            + " insetT=\(r(cv.contentInset.top)) maxOff=\(r(maxOffset))"
    }

    /// Accessibility ids of the realised cells and their SwiftUI content, in
    /// on-screen order, with ids redacted.
    var visibleIdentifiers: String {
        var ids: [String] = []
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 40 else { return }
            if let id = (object as? UIView)?.accessibilityIdentifier ?? (object as? UIAccessibilityIdentification)?.accessibilityIdentifier,
               !id.isEmpty, !ids.contains(id) { ids.append(id) }
            if let view = object as? UIView { view.subviews.forEach { walk($0, depth + 1) } }
            for child in object.accessibilityElements ?? [] { if let c = child as? NSObject { walk(c, depth + 1) } }
        }
        let cells = cv.visibleCells.sorted { $0.frame.minY < $1.frame.minY }
        for cell in cells { walk(cell, 0) }
        return names.redact(ids.joined(separator: " "))
    }

    /// Visible item indices (sorted) as UIKit reports them.
    var visibleIndices: String {
        cv.indexPathsForVisibleItems.map(\.item).sorted().map(String.init).joined(separator: ",")
    }

    /// Screen y (relative to the viewport top) of an item's frame.
    func screenY(of item: MessageListItem) -> CGFloat? {
        guard let i = items.firstIndex(of: item),
              let a = layout.layoutAttributesForItem(at: IndexPath(item: i, section: 0)) else { return nil }
        return a.frame.minY - cv.contentOffset.y
    }

    /// Per-row height and where it came from (debug aid, not in goldens).
    var rowDump: String {
        items.enumerated().map { i, item in
            let h = layout.layoutAttributesForItem(at: IndexPath(item: i, section: 0))?.frame.height ?? -1
            let src = layout.cachedHeight(at: i) != nil ? "c" : (layout.precalcHeight(at: i) != nil ? "p" : "e")
            return "\(names.item(item))=\(MLGolden.f(h))\(src)"
        }.joined(separator: " ")
    }

    /// contentOffset.y at each `snap`, by label, for in-run invariants.
    private(set) var offsets: [String: CGFloat] = [:]

    /// One scripted step: offset (1 decimal), geometry, visible indices, mode.
    ///
    /// Also checks, in every environment, that a list following the bottom
    /// rests exactly on it: auto-scrolling with scrollable content means
    /// contentOffset == max offset (±0.5).
    func snap(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        let mode = coordinator.scrollMode == .autoScrolling ? "auto" : "browse"
        offsets[label] = cv.contentOffset.y
        if coordinator.scrollMode == .autoScrolling, maxOffset > -cv.adjustedContentInset.top + 0.5 {
            XCTAssertEqual(cv.contentOffset.y, maxOffset, accuracy: 0.5, "\(label): pinned to the bottom",
                           file: file, line: line)
        }
        return "\(label): offset=\(MLGolden.f(cv.contentOffset.y)) content=\(MLGolden.f(cv.contentSize.height))"
            + " maxOff=\(MLGolden.f(maxOffset)) insetB=\(MLGolden.f(cv.contentInset.bottom)) visible=[\(visibleIndices)]"
            + " mode=\(mode) nearBottom=\(vm.isNearBottom) atBottom=\(atBottom)\n"
    }

    /// The text metrics and window geometry the hosted goldens depend on.
    /// Absolute offsets and heights are only comparable where this matches.
    private(set) var fingerprint = ""

    private func computeFingerprint() -> String {
        func f(_ v: CGFloat) -> String { String(format: "%.2f", Double(v)) }
        let scale = window.screen.scale
        let paragraph = MLFixture.paragraph + MLFixture.paragraph
        // A user bubble and a rendered markdown block, through the app's own paths.
        // A user bubble and a rendered markdown block, through the list's own
        // measurement paths, and a SwiftUI text row with the app font scale.
        let bubble = MLAdapter.measureUserBubbleHeight(MLFixture.user(paragraph), width: 390) ?? -1
        let block = MLFixture.text("**Reference** paragraph.\n\n" + paragraph)
        vm.cacheAttributedString(for: block)
        let rendered = block.cachedAttributedString.map { MLAdapter.measureAttributedStringHeight($0, width: 358) } ?? -1
        let row = UIHostingController(rootView: Text(paragraph).font(.body).appFontScale())
        let headerH = row.sizeThatFits(in: CGSize(width: 358, height: CGFloat.greatestFiniteMagnitude)).height
        return "scale=\(f(scale)) window=\(f(window.bounds.width))x\(f(window.bounds.height))"
            + " safe=\(f(window.safeAreaInsets.top))/\(f(window.safeAreaInsets.bottom))"
            + " insetTop=\(f(cv.adjustedContentInset.top))"
            + " category=\(UIApplication.shared.preferredContentSizeCategory.rawValue)"
            + " msg16=\(f(FontSettings.shared.scaledMessage(16)))"
            + " bubble=\(f(bubble)) rendered=\(f(rendered)) text=\(f(headerH))"
    }

    /// `snap` without the geometry numbers.
    func flags(_ label: String) -> String {
        let mode = coordinator.scrollMode == .autoScrolling ? "auto" : "browse"
        return "\(label): mode=\(mode) nearBottom=\(vm.isNearBottom) atBottom=\(atBottom)\n"
    }

    func state(_ label: String) -> String {
        let mode = coordinator.scrollMode == .autoScrolling ? "auto" : "browse"
        let ranges = layout.streamingCellRanges.map { "\($0.lowerBound)..<\($0.upperBound)" }.joined(separator: ",")
        var s = "[\(label)]\n"
        s += "items: " + items.map(names.item).joined(separator: " ") + "\n"
        s += "ranges=[\(ranges)] mode=\(mode) atBottom=\(atBottom) nearBottom=\(vm.isNearBottom) atFirstTurn=\(vm.isAtFirstTurn)"
        s += " defer=\(layout.deferSelfSizing) pin=\(layout.isAutoScrollPinning)\n"
        return s
    }
}
