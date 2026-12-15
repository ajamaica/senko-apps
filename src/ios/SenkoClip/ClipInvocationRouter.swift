import SwiftUI

@MainActor
final class ClipInvocationRouter: ObservableObject {
    static let shared = ClipInvocationRouter()
    @Published var artifact: ClipArtifact?

    func handle(_ activity: NSUserActivity) {
        guard activity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = activity.webpageURL, let artifact = ClipArtifact.parse(url) else { return }
        self.artifact = artifact
    }
}
