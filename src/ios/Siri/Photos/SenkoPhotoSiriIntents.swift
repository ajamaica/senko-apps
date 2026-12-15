import AppIntents
import Foundation

/// "Open my poster image in Senko": the Images library with that project in its editor.
@AppIntent(schema: .photos.openAsset)
struct SenkoOpenPhotoIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoPhotoEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SenkoPhotoSiri.open(target)
        return .result()
    }
}

/// "Edit …": Images opens every project in its editor, so this is the same door as Open.
@AppIntent(schema: .photos.editAsset)
struct SenkoEditPhotoIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var asset: SenkoPhotoEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SenkoPhotoSiri.open(asset)
        return .result()
    }
}

/// "Crop …": the editor on its Crop tool, with the frame on the whole canvas for the person to set.
@AppIntent(schema: .photos.crop)
struct SenkoCropPhotoIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoPhotoEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SenkoPhotoSiri.open(target, tool: .crop)
        return .result()
    }
}

/// "Straighten …": Crop's bar holds the Straighten slider.
@AppIntent(schema: .photos.straighten)
struct SenkoStraightenPhotoIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoPhotoEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SenkoPhotoSiri.open(target, tool: .crop)
        return .result()
    }
}

/// "Rotate … clockwise": a quarter turn, without opening the app.
@AppIntent(schema: .photos.setRotation)
struct SenkoRotatePhotoIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoPhotoEntity
    var direction: SenkoPhotoRotationDirection

    func perform() async throws -> some IntentResult {
        try await SenkoPhotoSiri.apply(.operation(direction.operation), to: target)
        return .result()
    }
}

/// "Apply the mono filter to …": one of Images' one-step looks, without opening the app.
@AppIntent(schema: .photos.setFilter)
struct SenkoApplyPhotoFilterIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var filterType: SenkoPhotoFilterType
    var target: SenkoPhotoEntity

    func perform() async throws -> some IntentResult {
        try await SenkoPhotoSiri.apply(.command(.init(id: filterType.command)), to: target)
        return .result()
    }
}

/// Files become new image projects, the way Import from Files does it.
@AppIntent(schema: .photos.createAssets)
struct SenkoCreatePhotosIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var files: [IntentFile]

    func perform() async throws -> some ReturnsValue<[SenkoPhotoEntity]> {
        try await IntentLockGate.admit(fileCount: files.count)
        try await SenkoSuiteSiriAccess.admit()
        let coordinator = ImagesCoordinator.shared
        var created: [SenkoPhotoEntity] = []
        for file in files {
            let image = try ImagesImportedImage.decode(file.data, name: file.filename)
            let owner = UUID()
            let snapshot = try await coordinator.importImage(image, owner: owner)
            // importImage already saved the new project; this only lets go of it.
            try await coordinator.close(snapshot.version.project, owner: owner, saving: false)
            if let entity = await SenkoPhotoSiri.entity(snapshot.version.project) { created.append(entity) }
        }
        return .result(value: created)
    }
}

/// Deletes image projects, after asking. A project open in its editor refuses.
@AppIntent(schema: .photos.deleteAssets)
struct SenkoDeletePhotosIntent: DeleteIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoPhotoEntity]

    func perform() async throws -> some IntentResult {
        try await SenkoSuiteSiriAccess.admit()
        guard !entities.isEmpty else { return .result() }
        let count = entities.count
        try await requestConfirmation(
            actionName: SenkoSuiteSiriAccess.deleteAction,
            dialog: count == 1 ? "Delete the image “\(entities[0].title)” from Senko? This can't be undone."
                               : "Delete \(count) images from Senko? This can't be undone.")
        // The answer can take a while: the app may have locked, or an image gone, since the question.
        try await SenkoSuiteSiriAccess.admit()
        var ids: [ImagesProjectID] = []
        for entity in entities {
            guard let id = entity.projectID, await SenkoPhotoSiri.entity(id) != nil else { throw SenkoPhotoSiriError.missing }
            ids.append(id)
        }
        for id in ids { try await ImagesCoordinator.shared.delete(id) }
        return .result()
    }
}
