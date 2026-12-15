import Foundation
import WebKit

// Small pieces the browser manager is built from: a one-shot result box that
// races work against a wall-clock deadline, page-script evaluation with those
// deadlines, the weak script-message forwarder, the registrable-domain rule
// and string helpers (browser-automation spec §3.5, §4, §10, R3, R5).

// MARK: - One-shot box

/// Delivers exactly one result to one waiter. `finish` and `attach` may arrive
/// in either order and from any thread; later `finish` calls are ignored.
final class BrowserOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var pending: Result<Value, Error>?
    private var finished = false

    /// True once a result has been delivered or parked.
    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return finished
    }

    /// Parks the waiter, or resumes it at once when the result is already in.
    func attach(_ c: CheckedContinuation<Value, Error>) {
        lock.lock()
        if let pending {
            self.pending = nil
            lock.unlock()
            c.resume(with: pending)
            return
        }
        continuation = c
        lock.unlock()
    }

    /// Delivers `result` if nothing was delivered yet. Returns whether this
    /// call won.
    @discardableResult
    func finish(_ result: Result<Value, Error>) -> Bool {
        lock.lock()
        guard !finished else { lock.unlock(); return false }
        finished = true
        if let c = continuation {
            continuation = nil
            lock.unlock()
            c.resume(with: result)
        } else {
            pending = result
            lock.unlock()
        }
        return true
    }

    /// Waits for the result. `start` runs after the waiter is attached and
    /// receives the box so callbacks can finish it. Main actor: every caller
    /// starts WebKit work there.
    @MainActor
    func wait(_ start: (BrowserOnce<Value>) -> Void) async throws -> Value {
        try await withCheckedThrowingContinuation { c in
            attach(c)
            start(self)
        }
    }
}

/// Seconds as a wall-clock dispatch deadline. Background CPU throttling
/// stretches `Task.sleep`, so bounded waits use wall time (R3). Negative,
/// NaN and absurd values are clamped so the conversion never traps.
enum BrowserClock {
    static func after(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        let s = seconds.isFinite ? min(max(seconds, 0), 86_400) : 0
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + s) { MainActor.assumeIsolated { work() } }
    }

    /// Whole seconds for messages and limits; never traps on NaN or huge
    /// values.
    static func wholeSeconds(_ seconds: TimeInterval) -> Int {
        seconds.isFinite ? Int(min(max(seconds, 0), 86_400).rounded()) : 0
    }

    /// `Task.sleep` for clamped milliseconds (polling loops only).
    static func sleep(milliseconds: Int) async {
        let ms = UInt64(min(max(milliseconds, 0), 86_400_000))
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
    }
}

// MARK: - Page-script evaluation

/// Why a page script did not produce a value.
enum BrowserScriptError: Error, Equatable {
    /// No reply before the deadline (the script keeps running in WebKit).
    case timedOut(seconds: TimeInterval)
    /// The script threw; the message is WebKit's exception text.
    case exception(String)

    static func from(_ error: Error) -> BrowserScriptError {
        let ns = error as NSError
        if let message = ns.userInfo["WKJavaScriptExceptionMessage"] as? String, !message.isEmpty {
            return .exception(message)
        }
        return .exception(ns.localizedDescription)
    }
}

@MainActor
enum BrowserScript {
    /// Evaluates an expression script. `deadline` nil = no deadline.
    static func evaluate(_ js: String, in webView: WKWebView, deadline: TimeInterval?) async throws -> Any? {
        let box = BrowserOnce<Any?>()
        return try await box.wait { box in
            webView.evaluateJavaScript(js) { value, error in
                if let error { box.finish(.failure(BrowserScriptError.from(error))) } else { box.finish(.success(value)) }
            }
            arm(box, deadline)
        }
    }

    /// Runs an async function body in the page world (`await` and `return`
    /// work). `deadline` nil = no deadline.
    static func callAsync(_ body: String, in webView: WKWebView, deadline: TimeInterval?) async throws -> Any? {
        let box = BrowserOnce<Any?>()
        return try await box.wait { box in
            webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case .success(let value): box.finish(.success(value))
                case .failure(let error): box.finish(.failure(BrowserScriptError.from(error)))
                }
            }
            arm(box, deadline)
        }
    }

    private static func arm(_ box: BrowserOnce<Any?>, _ deadline: TimeInterval?) {
        guard let deadline else { return }
        BrowserClock.after(deadline) { box.finish(.failure(BrowserScriptError.timedOut(seconds: deadline))) }
    }
}

// MARK: - Weak script-message forwarder

/// Forwards script messages to a handler without retaining it, so a content
/// controller never keeps its owner alive (§3.5).
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Domains

enum BrowserDomain {
    /// Second-level labels under which ccTLDs sell names (`example.co.uk`).
    private static let sharedSecondLevels: Set<String> = [
        "co", "com", "net", "org", "gov", "edu", "ac", "or", "ne", "go", "gob", "nic", "mil", "ltd", "plc", "nom", "sch",
    ]

    /// The site a host belongs to, for grouping cookies: the last two labels,
    /// or the last three when the last two are a shared second level under a
    /// two-letter country code (`a.example.co.uk` → `example.co.uk`). A
    /// leading dot is dropped. IP addresses and single labels are returned
    /// whole. (R5: the plain last-two-labels rule grouped every `.co.uk` site
    /// together.)
    static func registrable(_ host: String) -> String {
        var h = host.lowercased()
        while h.hasPrefix(".") { h.removeFirst() }
        if h.isEmpty || h.contains(":") { return h }
        let labels = h.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if labels.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) { return h }
        guard labels.count > 2 else { return h }
        let tld = labels[labels.count - 1], second = labels[labels.count - 2]
        let take = tld.count == 2 && sharedSecondLevels.contains(second) ? 3 : 2
        return labels.suffix(take).joined(separator: ".")
    }
}

// MARK: - Strings

extension String {
    /// Keeps `head` leading and `tail` trailing characters around an
    /// ellipsis. Strings that would not get shorter are returned unchanged.
    func middleTruncated(head: Int = 22, tail: Int = 10) -> String {
        let h = max(head, 0), t = max(tail, 0)
        guard count > h + t + 1 else { return self }
        return String(prefix(h)) + "…" + String(suffix(t))
    }
}

/// A file name that is safe to append to a folder: no path separators, no
/// control characters, no leading dots, at most 200 characters.
enum BrowserFileName {
    static func sanitized(_ raw: String, fallback: String) -> String {
        var name = raw.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        name = String(String.UnicodeScalarView(name.unicodeScalars.filter {
            $0.value >= 0x20 && $0.value != 0x7F && !(0x2028...0x2029).contains($0.value)
        }))
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.count > 200 {
            let ext = (name as NSString).pathExtension
            let keep = ext.isEmpty || ext.count > 20 ? 200 : 199 - ext.count
            name = String(name.prefix(keep)) + (ext.isEmpty || ext.count > 20 ? "" : "." + ext)
        }
        return name.isEmpty ? fallback : name
    }

    /// Byte count as B / x.x KB / x.x MB (fetch text).
    static func shortSize(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(max(bytes, 0)) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / (1024 * 1024))
    }
}
