import SwiftUI
import UIKit
import WebKit

struct ReusableWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView {
        webView.removeFromSuperview()
        return webView
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
final class SheetDismissArbiter: NSObject, UIGestureRecognizerDelegate {
    private weak var webView: WKWebView?
    private weak var sheetPan: UIPanGestureRecognizer?
    private weak var previousDelegate: UIGestureRecognizerDelegate?
    private var discovery: Task<Void, Never>?

    func attach(to view: WKWebView) {
        if webView === view { return }
        detach()
        webView = view
        discovery = Task { @MainActor [weak self] in
            for _ in 0..<40 {
                guard !Task.isCancelled, let self else { return }
                if install() { return }
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
        }
    }

    func detach() {
        discovery?.cancel(); discovery = nil
        if let sheetPan, sheetPan.delegate === self { sheetPan.delegate = previousDelegate }
        sheetPan = nil; previousDelegate = nil; webView = nil
    }

    private func install() -> Bool {
        guard let webView else { return true }
        var ancestor = webView.superview
        while let host = ancestor {
            for recognizer in host.gestureRecognizers ?? [] {
                guard let pan = recognizer as? UIPanGestureRecognizer,
                      pan !== webView.scrollView.panGestureRecognizer else { continue }
                let labels = [String(describing: type(of: host)), String(describing: pan.delegate), pan.description]
                guard labels.contains(where: { label in ["Sheet", "Dismiss", "Dimming"].contains(where: label.contains) }) else { continue }
                previousDelegate = pan.delegate
                sheetPan = pan
                pan.delegate = self
                return true
            }
            ancestor = host.superview
        }
        return false
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let webView, webView.bounds.contains(gestureRecognizer.location(in: webView)) { return false }
        return previousDelegate?.gestureRecognizerShouldBegin?(gestureRecognizer) ?? true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldReceive: touch) ?? true
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldRecognizeSimultaneouslyWith: otherGestureRecognizer) ?? false
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldRequireFailureOf: otherGestureRecognizer) ?? false
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        previousDelegate?.gestureRecognizer?(gestureRecognizer, shouldBeRequiredToFailBy: otherGestureRecognizer) ?? false
    }
}

struct WebViewDismissArbiterGate: UIViewRepresentable {
    let webView: WKWebView
    func makeCoordinator() -> SheetDismissArbiter { SheetDismissArbiter() }
    func makeUIView(context: Context) -> UIView {
        context.coordinator.attach(to: webView)
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.attach(to: webView) }
    static func dismantleUIView(_ uiView: UIView, coordinator: SheetDismissArbiter) { coordinator.detach() }
}
