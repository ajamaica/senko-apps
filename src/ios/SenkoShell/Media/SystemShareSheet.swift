import SwiftUI
import UIKit

struct SenkoShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [Self.sanitizedShareURL(url) ?? url], applicationActivities: nil)
        // A record's private copy stays until the share is over, even if the sheet closes first.
        let lease = SenkoOpenRecord.lease(url)
        controller.completionWithItemsHandler = { _, _, _, _ in lease?.release() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    static func sanitizedShareURL(_ url: URL) -> URL? { ShareURLPreparation.prepare(url) }
}
