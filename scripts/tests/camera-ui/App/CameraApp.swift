import SwiftUI
@main struct CameraApp: App {
    @State private var camera = true
    @State private var result = ""
    init() { registerIdentityFonts() }
    var body: some Scene {
        WindowGroup {
            ScrollView {
                Text(result).accessibilityIdentifier("draft.result")
                Button("Open camera") { camera = true }
            }.fullScreenCover(isPresented: $camera) {
                SenkoCameraTaskView { prompt, attachment in
                    result = prompt + "\nATTACHMENT_EXISTS=" + String(FileManager.default.fileExists(atPath: attachment.cacheURL.path))
                    camera = false
                }
            }
        }
    }
}
