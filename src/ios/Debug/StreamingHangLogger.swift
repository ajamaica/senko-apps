#if DEBUG
import Foundation
import UIKit

/// Captures debug-only rendering context without consuming the RPC reader's events.
final class StreamingHangLogger: @unchecked Sendable {
    static let shared = StreamingHangLogger()
    private let queue = DispatchQueue(label: "com.usesenko.debug.streaming-hangs")
    private var references = 0
    private var subscription: String?
    private var drainTimer: DispatchSourceTimer?
    private var inventoryTimer: DispatchSourceTimer?
    private var inventoryPending = false
    private var inventory = "view inventory not captured"
    private var flushes: [String] = []
    private var assignments: [String] = []

    func acquire(reason: String) {
        queue.async {
            self.references += 1
            guard self.references == 1 else { return }
            self.subscription = HangDetector.subscribe(withThresholdMs: 2000)
            LoggingManager.shared.writeRawLine(category: "StreamHang", message: "[StreamHang] start reason=\(reason) started=true thresholdMs=2000.0")
            self.drainTimer = self.timer(interval: 10) { self.drain() }
            self.inventoryTimer = self.timer(interval: 2) { self.requestInventory() }
            self.requestInventory()
        }
    }

    func release(reason: String) {
        queue.async {
            guard self.references > 0 else { return }
            self.references -= 1
            guard self.references == 0 else { return }
            self.drain()
            if let subscription = self.subscription { HangDetector.unsubscribe(subscription) }
            self.subscription = nil
            self.drainTimer?.cancel(); self.drainTimer = nil
            self.inventoryTimer?.cancel(); self.inventoryTimer = nil
            self.flushes.removeAll(); self.assignments.removeAll()
            self.inventory = "view inventory not captured"
            LoggingManager.shared.writeRawLine(category: "StreamHang", message: "[StreamHang] stop reason=\(reason)")
        }
    }

    func recordStreamingFlush(messageId: UUID, blockId: UUID, text: String, finalFlush: Bool) {
        queue.async {
            guard self.references > 0 else { return }
            self.flushes.append("flush message=\(messageId) block=\(blockId) final=\(finalFlush) length=\(text.count) tail=\(Self.visible(String(text.suffix(200))))")
            if self.flushes.count > 200 { self.flushes.removeFirst(self.flushes.count - 200) }
        }
    }

    func recordAssignedText(messageId: UUID?, markdown: String, attrLen: Int, path: String) {
        queue.async {
            self.assignments.append("assigned message=\(messageId?.uuidString ?? "nil") attrLen=\(attrLen) path=\(path) markdown=\(markdown)")
            if self.assignments.count > 10 { self.assignments.removeFirst(self.assignments.count - 10) }
        }
    }

    private func timer(interval: Double, action: @escaping () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler(handler: action)
        timer.resume()
        return timer
    }

    private func requestInventory() {
        guard !inventoryPending else { return }
        inventoryPending = true
        Task { @MainActor in
            let value = Self.collectInventory()
            queue.async {
                self.inventoryPending = false
                if self.references > 0 { self.inventory = value }
            }
        }
    }

    @MainActor private static func collectInventory() -> String {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        var pending: [UIView] = windows
        var seen = Set<ObjectIdentifier>()
        var textViews: [UITextView] = []
        var cells: [UICollectionViewCell] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 0.05
        while let view = pending.popLast(), seen.count < 5000, ProcessInfo.processInfo.systemUptime < deadline {
            guard seen.insert(ObjectIdentifier(view)).inserted else { continue }
            if let text = view as? UITextView { textViews.append(text) }
            if let cell = view as? UICollectionViewCell, !cell.isHidden { cells.append(cell) }
            pending.append(contentsOf: view.subviews)
        }
        var lines: [String] = []
        for text in textViews.sorted(by: { $0.attributedText.length > $1.attributedText.length }).prefix(5) {
            var counts = ["table": 0, "image": 0, "other": 0]
            text.attributedText.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.attributedText.length)) { value, _, _ in
                guard let attachment = value as? NSTextAttachment else { return }
                let name = NSStringFromClass(type(of: attachment)).lowercased()
                let kind = name.contains("table") ? "table" : name.contains("image") ? "image" : "other"
                counts[kind, default: 0] += 1
            }
            lines.append("textView \(pointer(text)) length=\(text.attributedText.length) bounds=\(text.bounds) hidden=\(text.isHidden) head=\(visible(String(text.text.prefix(40)))) attachments=\(counts)")
        }
        for cell in cells {
            var ancestor = cell.superview
            while ancestor != nil && !(ancestor is UICollectionView) { ancestor = ancestor?.superview }
            let index = (ancestor as? UICollectionView)?.indexPath(for: cell)
            let largest = textViews.filter { $0.isDescendant(of: cell) }.map { $0.attributedText.length }.max() ?? 0
            lines.append("cell \(NSStringFromClass(type(of: cell))) \(pointer(cell)) index=\(index.map { "\($0.section)-\($0.item)" } ?? "unknown") bounds=\(cell.bounds) largestText=\(largest)")
        }
        return lines.isEmpty ? "view inventory empty" : lines.joined(separator: "\n")
    }

    private func drain() {
        guard let subscription else { return }
        let events = HangDetector.events(forSubscriber: subscription)
        guard !events.isEmpty else { return }
        var lines = ["hangs=\(events.count) diag round=\(AIChatViewModel.currentDiagRound())", inventory]
        lines.append(contentsOf: flushes)
        for assignment in assignments {
            var text = assignment[...]
            while !text.isEmpty {
                let end = text.index(text.startIndex, offsetBy: 800, limitedBy: text.endIndex) ?? text.endIndex
                lines.append(Self.visible(String(text[..<end])))
                text = text[end...]
            }
        }
        if let queries = AttributeQueryRecorder.drainSnapshot() { lines.append(queries) }
        for event in events {
            lines.append("hang timestamp=\(event.timestamp) durationMs=\(event.durationMs) repeatCount=\(event.repeatCount) lastSeenAt=\(event.lastSeenAt) activity=\(event.runLoopActivity)")
            lines.append(contentsOf: event.frames.prefix(20).map {
                "0x\(String($0.address, radix: 16)) \($0.imageName ?? "?") +0x\(String($0.imageOffset, radix: 16)) \($0.symbol ?? "?")"
            })
        }
        let expanded = lines.flatMap { $0.components(separatedBy: "\n") }.map { "[StreamHang] " + $0 }
        for line in expanded { LoggingManager.shared.writeRawLine(category: "StreamHang", message: line) }
        LoggingManager.shared.flushSync()
        flushes.removeAll(keepingCapacity: true)
        assignments.removeAll(keepingCapacity: true)
        try? expanded.joined(separator: "\n").write(to: CrashReporter.hangSnapshotURL, atomically: true, encoding: .utf8)
    }
    private static func visible(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: "⏎").replacingOccurrences(of: "\t", with: "⇥") }
    private static func pointer(_ object: AnyObject) -> String { String(format: "%p", Int(bitPattern: Unmanaged.passUnretained(object).toOpaque())) }
}
#endif
