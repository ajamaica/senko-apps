import SwiftUI
import UIKit

struct GalleryItem: Identifiable, Equatable {
    let id: String
    let title: String
    let load: () async -> UIImage?
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

struct GalleryPresentation: Identifiable {
    let id = UUID()
    let items: [GalleryItem]
    let startIndex: Int
}

struct OpenImageGalleryAction {
    let perform: (GalleryPresentation) -> Void
    func callAsFunction(_ presentation: GalleryPresentation) { perform(presentation) }
}

private enum GalleryActionEnvironmentKey: EnvironmentKey {
    static let defaultValue = OpenImageGalleryAction(perform: { _ in })
}

extension EnvironmentValues {
    var openImageGallery: OpenImageGalleryAction {
        get { self[GalleryActionEnvironmentKey.self] }
        set { self[GalleryActionEnvironmentKey.self] = newValue }
    }
}

enum MarkdownImageTapRouter {
    static let tappedNotification = Notification.Name("senko.markdownImageTapped")
    static let messageIdKey = "messageId"
    static let sourceURLKey = "sourceURL"
    static func postTap(messageId: UUID, sourceURL: String) {
        NotificationCenter.default.post(name: tappedNotification, object: nil,
            userInfo: [messageIdKey: messageId, sourceURLKey: sourceURL])
    }
}
