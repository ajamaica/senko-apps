import UIKit
import WebKit
import XCTest
@testable import Senko

/// A `BrowserUseManager` with a local HTML fixture loaded, driven only through
/// `execute(action:)` — the same entry point the pool and the CLI use.
///
/// The manager's web view is put into the host app's window (behind the app's
/// content) so WebKit treats the page as visible: timers, animation frames
/// and layout run as they do in the browser sheet.
@MainActor
final class BrowserFixturePage {
    let manager: BrowserUseManager
    static let baseURL = URL(string: "https://fixture.senko.test/page.html")!

    init(_ html: String, profile: UserAgentProfile = .mobileSafari) async throws {
        manager = BrowserUseManager(profile: profile)
        // Safe-area insets of the host window vary with the simulator's
        // posture; without this they can make a page that fits the viewport
        // scroll by a few points, which changes which branch `scroll` takes.
        manager.webView.scrollView.contentInsetAdjustmentBehavior = .never
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.windows.first }).first {
            window.insertSubview(manager.webView, at: 0)
        }
        manager.webView.loadHTMLString(html, baseURL: Self.baseURL)
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
            if !manager.webView.isLoading,
               (try? await manager.webView.evaluateJavaScript("document.readyState")) as? String == "complete" {
                return
            }
        }
        XCTFail("fixture did not load")
    }

    func close() {
        manager.webView.removeFromSuperview()
    }

    func run(_ json: String) async throws -> BrowserActionResult {
        guard let input = BrowserActionInput.parse(from: json) else {
            XCTFail("bad input \(json)")
            return .error("bad input")
        }
        return try await manager.execute(action: input)
    }

    /// Plain evaluation for fixture bookkeeping (event logs etc.), not an action.
    func eval(_ js: String) async throws -> Any? {
        try await manager.webView.evaluateJavaScript(js)
    }

    /// The result text up to (not including) the DOM-change summary and
    /// snapshot lines a visual action appends.
    static func head(_ text: String) -> String {
        text.components(separatedBy: "\n").filter {
            !$0.hasPrefix("[DOM") && !$0.hasPrefix("[URL Changed]")
        }.joined(separator: "\n")
    }
}

enum JSONArg {
    /// A JSON string literal for embedding text in an action input.
    static func quote(_ s: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: [s], options: [.fragmentsAllowed])
        let arr = String(decoding: data, as: UTF8.self)
        return String(arr.dropFirst().dropLast())
    }
}
