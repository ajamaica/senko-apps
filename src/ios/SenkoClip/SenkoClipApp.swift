import SwiftUI

@main
struct SenkoClipApp: App {
    @State private var invalidLink = false

    var body: some Scene {
        WindowGroup {
            Group {
                if invalidLink {
                    ContentUnavailableView {
                        Label("This demo link isn’t available", systemImage: "link")
                    } description: { Text("Try a short conversation with Senko.") }
                    actions: { Button("Try Senko chat") { invalidLink = false } }
                } else { ClipExperienceView() }
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                invalidLink = activity.webpageURL.flatMap(ClipArtifact.parse) == nil
            }
            #if DEBUG
            .task {
                // Also supports a direct simctl launch for local invocation testing.
                if let value = ProcessInfo.processInfo.environment["_XCAppClipURL"] {
                    invalidLink = URL(string: value).flatMap(ClipArtifact.parse) == nil
                }
            }
            #endif
        }
    }
}
