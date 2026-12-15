import UIKit
import WebKit

/// Shows a page's `alert()`, `confirm()` and `prompt()` for the chat preview and saved web apps.
/// Without a UI delegate WebKit answers them at once: no alert, `false`, `null`.
@MainActor
final class WebPageDialogs: NSObject, WKUIDelegate {
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, over: webView, cancelled: completionHandler) { finish in
            alert.addAction(UIAlertAction(title: AppLocalized("OK"), style: .default) { _ in finish { completionHandler() } })
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        present(alert, over: webView, cancelled: { completionHandler(false) }) { finish in
            alert.addAction(UIAlertAction(title: AppLocalized("Cancel"), style: .cancel) { _ in finish { completionHandler(false) } })
            alert.addAction(UIAlertAction(title: AppLocalized("OK"), style: .default) { _ in finish { completionHandler(true) } })
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        present(alert, over: webView, cancelled: { completionHandler(nil) }) { finish in
            alert.addAction(UIAlertAction(title: AppLocalized("Cancel"), style: .cancel) { _ in finish { completionHandler(nil) } })
            alert.addAction(UIAlertAction(title: AppLocalized("OK"), style: .default) { [weak alert] _ in
                let text = alert?.textFields?.first?.text ?? ""
                finish { completionHandler(text) }
            })
        }
    }

    /// Popups stay closed: a local page has nowhere to open one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }

    /// WebKit raises an exception when a dialog's handler is never called or is called twice, so
    /// every path answers exactly once: a button, or `cancelled` when the dialog cannot be shown.
    private func present(_ alert: UIAlertController, over webView: WKWebView, cancelled: @escaping () -> Void,
                         actions: (_ finish: @escaping (() -> Void) -> Void) -> Void) {
        var answered = false
        let finish: (() -> Void) -> Void = { answer in
            guard !answered else { return }
            answered = true
            answer()
        }
        actions(finish)
        guard var presenter = webView.window?.rootViewController else { finish(cancelled); return }
        while let next = presenter.presentedViewController, !next.isBeingDismissed { presenter = next }
        // A page that asks again while its last dialog is still up gets the cancelled answer.
        guard !(presenter is UIAlertController) else { finish(cancelled); return }
        presenter.present(alert, animated: true)
    }
}
