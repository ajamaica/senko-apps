import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// Hosting, accessibility capture and goldens for the chat screen and tool
/// sheet characterisation tests (chat-core PR 8).
///
/// A hosted view's accessibility tree is written out one element per line:
/// label, value, identifier, traits and its frame rounded to whole points.
/// Long labels keep their first 80 characters plus the length and a hash of
/// the whole text, so a change anywhere in a long output block still shows.
///
/// Goldens live in `ChatScreenGoldens.swift`. When a transcript differs, the
/// actual text is written to `$CHAT8_GOLDEN_DIR/<name>.txt` (pass
/// `TEST_RUNNER_CHAT8_GOLDEN_DIR=…` to xcodebuild) so a run on the old code can
/// record them. With `TEST_RUNNER_CHAT8_SHOT_DIR=…` every captured state is
/// also rendered to `<dir>/<name>-<light|dark>.png` for before/after diffs.
///
/// Frames depend on the device, text metrics and fonts, so the full transcript
/// is compared only where the environment fingerprint equals the one recorded
/// with the goldens; anywhere else (CI's simulator, say) the frames and the
/// environment-dependent strings are dropped and the rest must still match.
@MainActor
final class ChatScreenHost {
    private(set) var windows: [UIWindow] = []
    private var scene: UIWindowScene?
    private var restoreAccessibility: (() -> Void)?

    init() {
        // Hosted unit tests don't run XCUITest's accessibility automation;
        // without it SwiftUI builds no accessibility nodes (as SlidesHosting).
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        if let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
           let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") {
            let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
            let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
            let previous = enabled()
            enable(1)
            restoreAccessibility = { enable(previous); dlclose(handle) }
        }
    }

    func waitForScene() async throws {
        for attempt in 0..<100 {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            scene = scenes.first { $0.activationState == .foregroundActive }
                ?? (attempt >= 20 ? scenes.first { $0.activationState == .foregroundInactive } : nil)
            if scene != nil { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        _ = try XCTUnwrap(scene, "the test host's window scene connects")
    }

    func tearDown() {
        for window in windows {
            window.rootViewController?.dismiss(animated: false)
            window.rootViewController = nil
            window.isHidden = true
        }
        windows = []
        restoreAccessibility?()
        restoreAccessibility = nil
    }

    /// Puts `view` in its own key window of the given size.
    func host<V: View>(_ view: V, width: CGFloat = 390, height: CGFloat = 844,
                       settleFor seconds: TimeInterval = 0.6) -> UIWindow {
        guard let scene else {
            XCTFail("no window scene: call waitForScene() first")
            return UIWindow()
        }
        dismissForeignKeyboard(in: scene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        windows.append(window)
        settle(window, seconds)
        return window
    }

    /// The app's own chat can be holding the keyboard when a test starts, and
    /// a window hosted while it is up keeps the keyboard's safe area inset.
    /// Text input focused outside this host's windows is resigned, and the
    /// keyboard has to be reported hidden before the window is made.
    private func dismissForeignKeyboard(in scene: UIWindowScene) {
        func firstResponder(in view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for subview in view.subviews {
                if let found = firstResponder(in: subview) { return found }
            }
            return nil
        }
        var held: UIView?
        for candidate in scene.windows where !windows.contains(where: { $0 === candidate }) {
            if let found = firstResponder(in: candidate) {
                held = found
                break
            }
        }
        guard let held, held is UIKeyInput else { return }
        let watch = KeyboardWatch()
        NotificationCenter.default.addObserver(watch, selector: #selector(KeyboardWatch.didHide(_:)),
                                               name: UIResponder.keyboardDidHideNotification, object: nil)
        defer { NotificationCenter.default.removeObserver(watch) }
        held.resignFirstResponder()
        let end = Date().addingTimeInterval(2)
        while !watch.hidden && Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func settle(_ window: UIWindow, _ seconds: TimeInterval = 0.4) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window.layoutIfNeeded()
        }
    }

    // MARK: Accessibility tree

    struct Node {
        let object: NSObject
        let label: String
        let value: String
        let identifier: String
        let traits: UIAccessibilityTraits
        let frame: CGRect
    }

    /// Accessibility elements (and identified containers) in traversal order,
    /// presented sheets included (their windows' view trees are walked too).
    func nodes(in window: UIWindow) -> [Node] {
        var out: [Node] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if let view = object as? UIView, view.isHidden || view.alpha < 0.01 { return }
            // SwiftUI's nodes answer the selector without declaring the protocol.
            let identifier = object.responds(to: Selector(("accessibilityIdentifier")))
                ? (object.value(forKey: "accessibilityIdentifier") as? String ?? "") : ""
            if object.isAccessibilityElement || !identifier.isEmpty {
                out.append(Node(object: object, label: object.accessibilityLabel ?? "",
                                value: object.accessibilityValue ?? "", identifier: identifier,
                                traits: object.accessibilityTraits, frame: object.accessibilityFrame))
            }
            if let view = object as? UIView {
                // A collection view's cells are subviews in reuse order; walk
                // them top to bottom instead.
                let children = view is UICollectionView
                    ? view.subviews.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
                    : view.subviews
                children.forEach { walk($0, depth + 1) }
            }
            for child in object.accessibilityElements ?? [] { if let c = child as? NSObject { walk(c, depth + 1) } }
        }
        walk(window, 0)
        return out
    }

    func node(_ label: String, in window: UIWindow) -> Node? {
        nodes(in: window).first { $0.label == label }
    }

    func node(id: String, in window: UIWindow) -> Node? {
        nodes(in: window).first { $0.identifier == id }
    }

    /// Activates the first element with this label (a button's action).
    @discardableResult
    func activate(_ label: String, in window: UIWindow, settle seconds: TimeInterval = 0.5,
                  file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let n = node(label, in: window) else {
            XCTFail("no element labelled \(label)", file: file, line: line)
            return false
        }
        let ok = n.object.accessibilityActivate()
        settle(window, seconds)
        return ok
    }

    static func traitNames(_ t: UIAccessibilityTraits) -> String {
        var names: [String] = []
        let table: [(UIAccessibilityTraits, String)] = [
            (.button, "button"), (.link, "link"), (.header, "header"), (.image, "image"),
            (.selected, "selected"), (.staticText, "text"), (.notEnabled, "disabled"),
            (.adjustable, "adjustable"), (.searchField, "search"), (.updatesFrequently, "updates"),
            (.keyboardKey, "key"), (.summaryElement, "summary"), (.tabBar, "tabbar"),
        ]
        for (trait, name) in table where t.contains(trait) { names.append(name) }
        return names.joined(separator: ",")
    }

    /// The tree as text, one element per line. SwiftUI fills its accessibility
    /// nodes in lazily after a walk asks for them, so the tree is walked until
    /// two consecutive walks agree (or a few seconds pass).
    func dump(_ window: UIWindow, redact: (String) -> String = ChatGolden.redactVolatile) -> String {
        var previous = walkOnce(window, redact: redact)
        for _ in 0..<12 {
            settle(window, 0.25)
            let next = walkOnce(window, redact: redact)
            if next == previous { break }
            previous = next
        }
        return labelIDs(previous)
    }

    /// UUIDs (message and block ids in identifiers) get short labels in order
    /// of first appearance across this host's dumps, so runs compare.
    private var idLabels: [String: String] = [:]

    private func labelIDs(_ text: String) -> String {
        let pattern = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = ""
        var cursor = 0
        for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let id = ns.substring(with: match.range)
            let label = idLabels[id] ?? "uuid\(idLabels.count)"
            idLabels[id] = label
            out += label
            cursor = match.range.location + match.range.length
        }
        return out + ns.substring(from: cursor)
    }

    private func walkOnce(_ window: UIWindow, redact: (String) -> String) -> String {
        let all = nodes(in: window)
        // Text with selection enabled and progress views expose a bare
        // container node at the same frame as the real element; its label
        // fills in at a timing-dependent moment, so it is left out.
        func key(_ f: CGRect) -> String {
            "\(Int(f.minX.rounded())),\(Int(f.minY.rounded())),\(Int(f.width.rounded()))x\(Int(f.height.rounded()))"
        }
        // (Judged by the traits printed below: such nodes can carry private bits.)
        let keyed = Set(all.filter { !Self.traitNames($0.traits).isEmpty }.map { key($0.frame) })
        var lines: [String] = []
        for n in all where !(Self.traitNames(n.traits).isEmpty && n.identifier.isEmpty && keyed.contains(key(n.frame))) {
            let f = n.frame
            // A progress view's label fills in late; it is always this one.
            let progress = n.traits.contains(.updatesFrequently) && (n.label.isEmpty || n.label == "In progress")
            let label = progress ? "<progress>" : redact(n.label)
            var line = "- " + ChatGolden.clip(label)
            if !n.value.isEmpty { line += " value=\(ChatGolden.clip(redact(n.value)))" }
            if !n.identifier.isEmpty { line += " id=\(n.identifier)" }
            let traits = Self.traitNames(n.traits)
            if !traits.isEmpty { line += " traits=\(traits)" }
            // A redacted reading (CPU, memory, time) also varies in width.
            if progress || label == n.label {
                line += " frame=" + key(f)
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Screenshots

    /// Renders the window in light and dark to `$CHAT8_SHOT_DIR` when set.
    func shoot(_ name: String, _ window: UIWindow) {
        guard let dir = ProcessInfo.processInfo.environment["CHAT8_SHOT_DIR"], !dir.isEmpty else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let original = window.overrideUserInterfaceStyle
        for (style, suffix) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
            window.overrideUserInterfaceStyle = style
            settle(window, 0.4)
            let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
            let image = renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            try? image.pngData()?.write(to: URL(fileURLWithPath: dir + "/\(name)-\(suffix).png"))
        }
        window.overrideUserInterfaceStyle = original
        settle(window, 0.3)
    }

    // MARK: Fingerprint

    /// Device, text metrics and locale the frame goldens depend on (not the
    /// hosting window, whose size each test picks).
    static func fingerprint(window: UIWindow) -> String {
        func f(_ v: CGFloat) -> String { String(format: "%.2f", Double(v)) }
        let mono = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        let sample = ("Senko Computer · 0123456789" as NSString).size(withAttributes: [.font: mono])
        let headline = ("Senko Computer" as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .headline)])
        let os = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: ".")
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? UIDevice.current.model
        let screen = window.screen.bounds.size
        return "os=\(os) model=\(model) screen=\(f(screen.width))x\(f(screen.height)) scale=\(f(window.screen.scale))"
            + " category=\(UIApplication.shared.preferredContentSizeCategory.rawValue)"
            + " mono=\(f(sample.width))x\(f(sample.height)) headline=\(f(headline.width))"
            + " lang=\(Locale.preferredLanguages.first ?? "-")"
    }
}

private final class KeyboardWatch: NSObject {
    var hidden = false

    @objc func didHide(_ notification: Notification) {
        hidden = true
    }
}

/// Golden comparison with an environment fallback (the PR 7 pattern).
enum ChatGolden {
    static func clip(_ s: String) -> String {
        let flat = s.replacingOccurrences(of: "\n", with: "⏎")
        guard flat.count > 80 else { return "\"\(flat)\"" }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in s.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return "\"\(flat.prefix(80))…\"(len=\(s.count),h=\(String(hash, radix: 16)))"
    }

    /// Values that change with the clock or the machine: CPU / memory readings
    /// and wall-clock times.
    static func redactVolatile(_ s: String) -> String {
        var out = s
        let rules: [(String, String)] = [
            (#"CPU +\d+%"#, "CPU #%"),
            (#"MEM [0-9.]+(/[0-9.]+ GB|G)"#, "MEM #"),
            (#"\b\d{2}:\d{2}:\d{2}\b"#, "##:##:##"),
        ]
        for (pattern, replacement) in rules {
            out = out.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return out
    }

    static func record(_ name: String, _ text: String) {
        let dir = ProcessInfo.processInfo.environment["CHAT8_GOLDEN_DIR"] ?? NSTemporaryDirectory() + "chat8-goldens"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? text.write(toFile: dir + "/\(name).txt", atomically: true, encoding: .utf8)
    }

    /// What still compares on another device.
    enum Portable {
        /// Every element without its frame (tool sheets: scroll views expose
        /// all their content, whatever the screen size).
        case labels
        /// Only identified elements, without frames and SwiftUI-internal ids
        /// (the chat: which list rows and cells exist depends on the screen).
        case identifiers
    }

    private static func isInternalIdentifier(_ id: String) -> Bool {
        id.hasPrefix("_Tt") || id.contains("SwiftUI") || ["Toolbar", "PopoverDismissRegion"].contains(id)
    }

    /// A terminal LF separates serialized records; it is not an accessibility node.
    /// Remove at most one so additional blank records remain significant.
    static func canonicalRecord(_ transcript: String) -> String {
        transcript.last == "\n" ? String(transcript.dropLast()) : transcript
    }

    static func portable(_ transcript: String, _ mode: Portable = .labels) -> String {
        transcript.split(separator: "\n", omittingEmptySubsequences: false).compactMap { raw -> String? in
            var line = String(raw)
            if let r = line.range(of: " frame=") { line = String(line[..<r.lowerBound]) }
            guard mode == .identifiers, line.hasPrefix("- ") else { return line }
            guard let r = line.range(of: " id=") else { return nil }
            let id = line[r.upperBound...].split(separator: " ").first.map(String.init) ?? ""
            // The back button's titled element comes and goes with the bar's width and the previous page's scroll.
            if id == "BackButton", line.hasSuffix(" traits=button") { return nil }
            return isInternalIdentifier(id) ? nil : line
        }.joined(separator: "\n")
    }

    /// Full comparison where `fingerprint` matches the recorded one; portable
    /// comparison elsewhere (or with CHAT8_FORCE_FALLBACK=1).
    static func check(_ name: String, _ actual: String, _ expected: String, fingerprint: String, recorded: String,
                      portable mode: Portable = .labels, file: StaticString = #filePath, line: UInt = #line) {
        let env = ProcessInfo.processInfo.environment
        if env["CHAT8_RECORD"] == "1" {
            record(name, actual)
            record("fingerprint-" + name, fingerprint)
        }
        if fingerprint == recorded && env["CHAT8_FORCE_FALLBACK"] != "1" {
            let a = canonicalRecord(actual), e = canonicalRecord(expected)
            if a != e { record(name, actual) }
            XCTAssertEqual(a, e, "golden \(name)", file: file, line: line)
        } else {
            NSLog("[ChatGolden] %@: portable comparison (fingerprint %@)", name, fingerprint)
            let a = canonicalRecord(portable(actual, mode)), e = canonicalRecord(portable(expected, mode))
            if a != e { record(name + "-portable", a) }
            XCTAssertEqual(a, e, "golden \(name) (portable)", file: file, line: line)
        }
    }
}
