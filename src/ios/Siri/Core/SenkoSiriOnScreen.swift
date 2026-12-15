import AppIntents
import SwiftUI

/// Tells Siri and Apple Intelligence which document or image is on screen, so "this document" resolves to
/// the entity the suite intents take. Chats do the same in AIChatView.
enum SenkoSiriOnScreen {
    /// Declared in Info.plist NSUserActivityTypes.
    static let activityType = "com.usesenko.app.viewing"

    /// The entity for an Office file, when it is one of Documents' own files (the only ones the entities name).
    static func officeEntity(for url: URL) -> EntityIdentifier? {
        let name = url.lastPathComponent
        guard url.deletingLastPathComponent().standardizedFileURL.path == OfficeEnvironment.documentsURL.standardizedFileURL.path else { return nil }
        switch DocumentStore.Kind.of(url) {
        case .documents: return EntityIdentifier(for: SenkoDocumentEntity.self, identifier: name)
        case .spreadsheets: return EntityIdentifier(for: SenkoSpreadsheetEntity.self, identifier: name)
        case nil: return nil
        }
    }

    static func image(_ id: ImagesProjectID) -> EntityIdentifier {
        EntityIdentifier(for: SenkoPhotoEntity.self, identifier: id.rawValue.uuidString)
    }
}

extension View {
    /// Marks this screen as showing `entity` (nothing when nil).
    func siriOnScreen(_ entity: EntityIdentifier?, title: String) -> some View {
        userActivity(SenkoSiriOnScreen.activityType, isActive: entity != nil) { activity in
            guard let entity else { return }
            activity.title = title
            activity.isEligibleForHandoff = false
            activity.appEntityIdentifier = entity
        }
    }
}
