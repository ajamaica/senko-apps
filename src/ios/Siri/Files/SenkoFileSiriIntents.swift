import AppIntents
import Foundation

/// "Open my notes folder in Senko": a folder shows in Files; an image project or an Office document
/// opens in its editor, as a tap in Files does; any other file shows in its folder, highlighted.
@AppIntent(schema: .files.openFile)
struct SenkoOpenFileIntent: OpenIntent {
    static let supportedModes: IntentModes = .foreground
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoFileEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try SenkoSuiteSiriAccess.admit()
        let url = target.url
        guard SenkoFileSiri.contains(url) else { throw SenkoFileSiriError.outside }
        if target.isDirectory {
            SenkoSuiteSiriNavigation.shared.showFiles(folder: SenkoFileSiri.browserURL(url))
        } else if (try? ImagesStore(root: ImagesStore.applicationRoot()).projectID(for: url)) != nil {
            DeepLinkCoordinator.shared.requestImageProject(url)
        } else if let document = OfficeLinks.editableDocument(url) {
            OfficeOpenWith.open(document)
        } else {
            SenkoSuiteSiriNavigation.shared.showFiles(folder: SenkoFileSiri.browserURL(url.deletingLastPathComponent()),
                                                      highlight: url.lastPathComponent)
        }
        return .result()
    }
}

@AppIntent(schema: .files.createFolder)
struct SenkoCreateFolderIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var fileName: String?
    var target: SenkoFileEntity

    func perform() async throws -> some ReturnsValue<SenkoFileEntity> {
        try await SenkoSuiteSiriAccess.admit()
        let name = try SenkoFileSiri.validName(fileName ?? AppLocalized("New Folder"))
        try SenkoFileSiri.requireDestination(target.url)
        let folder = target.url.appendingPathComponent(name, isDirectory: true)
        try MountedFolderCoordinator.requireWritable(folder)
        try SenkoFileSiri.requireFree(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        FileBrowserSideEffects.traceHostWrite("mkdir", url: folder)
        guard let created = SenkoFileEntity(url: folder) else { throw SenkoFileSiriError.missing }
        return .result(value: created)
    }
}

/// Deletes files and folders for good, as Files' own Delete does, after asking.
@AppIntent(schema: .files.deleteFiles)
struct SenkoDeleteFilesIntent: DeleteIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoFileEntity]

    func perform() async throws -> some IntentResult {
        try await SenkoSuiteSiriAccess.admit()
        guard !entities.isEmpty else { return .result() }
        let urls = entities.map(\.url)
        for url in urls { try SenkoFileSiri.requireMutable(url) }
        let count = entities.count
        try await requestConfirmation(
            actionName: SenkoSuiteSiriAccess.deleteAction,
            dialog: count > 1 ? "Delete \(count) items from Senko's files? This can't be undone."
                : entities[0].isDirectory ? "Delete the folder “\(entities[0].name)” and everything in it? This can't be undone."
                : "Delete “\(entities[0].name)” from Senko's files? This can't be undone.")
        // The answer can take a while: the app may have locked, or the files changed, since the question.
        try await SenkoSuiteSiriAccess.admit()
        for url in urls { try SenkoFileSiri.requireMutable(url) }
        for url in urls {
            let guestPath = SenkoFileSiri.guestPath(url)
            try await FileBrowserViewModel.offMain {
                try SenkoFileSiri.requireMutable(url)
                try MountedFolderCoordinator.remove(at: url)
                FileBrowserSideEffects.traceHostWrite("delete", url: url)
            }
            FileBrowserSideEffects.guestItemDeleted(guestPath)
        }
        return .result()
    }
}

@AppIntent(schema: .files.moveFiles)
struct SenkoMoveFilesIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoFileEntity]
    var destinationFolder: SenkoFileEntity

    func perform() async throws -> some IntentResult {
        try await SenkoSuiteSiriAccess.admit()
        let destination = destinationFolder.url
        for entity in entities { try SenkoFileSiri.requireMutable(entity.url) }
        for entity in entities {
            let url = entity.url
            // The browser's own move: refuses a folder into itself and never overwrites.
            try await FileBrowserViewModel.offMain {
                try SenkoFileSiri.requireMutable(url)
                try SenkoFileSiri.requireDestination(destination)
                // Nothing lands in Documents or Images behind their libraries' backs either.
                try SenkoFileSiri.requireUnmanaged(destination.appendingPathComponent(url.lastPathComponent))
                try FileBrowserViewModel.transfer(url, to: destination, move: true)
            }
        }
        return .result()
    }
}

@AppIntent(schema: .files.renameFile)
struct SenkoRenameFileIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoFileEntity
    var newName: String

    func perform() async throws -> some IntentResult {
        try await SenkoSuiteSiriAccess.admit()
        let url = target.url
        try SenkoFileSiri.requireMutable(url)
        let parent = url.deletingLastPathComponent()
        let renamed = parent.appendingPathComponent(try SenkoFileSiri.validName(newName))
        guard renamed.lastPathComponent != url.lastPathComponent else { return .result() }
        try await FileBrowserViewModel.offMain {
            try SenkoFileSiri.requireMutable(url)
            try SenkoFileSiri.requireDestination(parent)
            try SenkoFileSiri.requireFree(renamed)
            try MountedFolderCoordinator.move(from: url, to: renamed)
            FileBrowserSideEffects.traceHostWrite("move", url: renamed)
        }
        return .result()
    }
}
