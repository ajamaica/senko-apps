import UIKit
import WebKit

@MainActor
enum PrintHelper {
    enum Content {
        case web(WKWebView)
        case image(UIImage)
        case text(String)
    }
    private static let logger = AppLogger(category: "Print")

    nonisolated static func printWebView(_ webView: WKWebView, jobName: String) {
        Task { @MainActor in present(.web(webView), jobName: jobName) }
    }
    nonisolated static func printImage(_ image: UIImage, jobName: String) {
        Task { @MainActor in present(.image(image), jobName: jobName) }
    }
    nonisolated static func printText(_ text: String, jobName: String) {
        Task { @MainActor in present(.text(text), jobName: jobName) }
    }

    static func preparedController(for content: Content, jobName: String) -> UIPrintInteractionController {
        let controller = UIPrintInteractionController.shared
        controller.printFormatter = nil
        controller.printingItem = nil
        controller.printingItems = nil
        controller.printPageRenderer = nil
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = jobName.isEmpty ? "Senko" : jobName
        switch content {
        case .web(let view):
            info.outputType = .general
            controller.printFormatter = view.viewPrintFormatter()
        case .image(let image):
            info.outputType = .photo
            controller.printingItem = image
        case .text(let text):
            info.outputType = .general
            controller.printFormatter = UISimpleTextPrintFormatter(text: text)
        }
        controller.printInfo = info
        return controller
    }

    private static func present(_ content: Content, jobName: String) {
        preparedController(for: content, jobName: jobName).present(animated: true) { _, completed, error in
            if let error { logger.error("Print failed: \(error.localizedDescription)") }
            else if completed { logger.info("Print completed") }
            else { logger.info("Print cancelled") }
        }
    }
}
