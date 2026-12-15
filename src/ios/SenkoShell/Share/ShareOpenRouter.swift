import Foundation
import UniformTypeIdentifiers

/// The share sheet's "Open in Senko" row, in the app: one shared item opens in the Senko app that edits
/// it. Several items at once, and anything no editor takes, go to a chat as the Senko icon sends them.
@MainActor
enum ShareOpenRouter {
    enum Destination: Equatable {
        /// Docs, Sheets or Slides: imported into Documents, then shown in its editor.
        case office(URL)
        /// A new Images project, shown in its editor.
        case image(URL)
        /// A new Videos project with the clip on its timeline.
        case video(URL)
        /// A new tab in Senko's browser.
        case web(URL)
        case chat
    }

    /// Where `share` goes. Its attachments are the names of files in `directory`.
    nonisolated static func destination(for share: PendingShare, directory: URL?) -> Destination {
        guard share.items.count == 1, let item = share.items.first else { return .chat }
        switch item.kind {
        case .inlineText:
            let text = item.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.contains(where: \.isWhitespace), let url = URL(string: text),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  url.host?.isEmpty == false else { return .chat }
            return .web(url)
        case .attachment:
            guard let file = directory?.appendingPathComponent(item.value) else { return .chat }
            if OfficeApp.of(file) != nil { return .office(file) }
            guard let type = UTType(filenameExtension: file.pathExtension.lowercased()) else { return .chat }
            if type.conforms(to: .image) { return .image(file) }
            if type.conforms(to: .movie) { return .video(file) }
            return .chat
        }
    }

    /// The name the file had in the app that shared it: the share's staging puts "shared-1A2B3C4D_" first.
    nonisolated static func originalName(_ staged: String) -> String {
        let prefix = "shared-"
        guard staged.hasPrefix(prefix) else { return staged }
        let rest = staged.dropFirst(prefix.count)
        guard let separator = rest.firstIndex(of: "_"), rest.distance(from: rest.startIndex, to: separator) == 8,
              rest[..<separator].allSatisfy(\.isHexDigit) else { return staged }
        let name = String(rest[rest.index(after: separator)...])
        return name.isEmpty ? staged : name
    }

    /// Opens `share`, or hands it to `coordinator`'s chat route. Call with the app unlocked.
    static func open(_ share: PendingShare, coordinator: ShareCoordinator) {
        switch destination(for: share, directory: SharedContainerStore.sharedFileDirectory) {
        case .chat:
            sendToChat(share, coordinator: coordinator)
        case .web(let url):
            Task { @MainActor in
                do {
                    let pool = try await SenkoBrowserSiri.pool()
                    SenkoBrowserSiri.show(try SenkoBrowserSiri.newTab(in: pool, url: url), in: pool)
                } catch {
                    // No tab to give it (the agent is browsing, or every tab is taken): the link still arrives.
                    sendToChat(share, coordinator: coordinator)
                }
            }
        case .office(let staged):
            guard let file = takeOut(staged) else { return sendToChat(share, coordinator: coordinator) }
            NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
            DeepLinkCoordinator.shared.pendingOfficeImport = OfficeOpenWith.Request(url: file)
        case .image(let staged):
            // Whatever full-screen tool is up closes first, or the editor would open behind it.
            NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
            Task { @MainActor in
                do {
                    let image = try ImagesImportedImage.decode(try Data(contentsOf: staged), name: originalName(staged.lastPathComponent))
                    let images = ImagesCoordinator.shared
                    let owner = UUID()
                    let snapshot = try await images.importImage(image, owner: owner)
                    // importImage already saved the new project; this only lets go of it.
                    try await images.close(snapshot.version.project, owner: owner, saving: false)
                    try? FileManager.default.removeItem(at: staged)
                    DeepLinkCoordinator.shared.requestImageProject(await images.projectURL(snapshot.version.project))
                } catch {
                    sendToChat(share, coordinator: coordinator)
                }
            }
        case .video(let staged):
            guard let file = takeOut(staged) else { return sendToChat(share, coordinator: coordinator) }
            NotificationCenter.default.post(name: .dismissAllImmersivePresentations, object: nil)
            DeepLinkCoordinator.shared.pendingVideoMedia = file
        }
    }

    /// Where a file waits between the share folder and the editor that imports it, one folder per file.
    nonisolated static var holdingDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ShareOpen", isDirectory: true)
    }

    /// Removes a file `takeOut` made, with its folder, once its import has finished or failed. The editors
    /// import a copy, so this one is ours to delete; any other file is left alone.
    nonisolated static func discard(_ file: URL, holding: URL = holdingDirectory) {
        let folder = file.standardizedFileURL.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().resolvingSymlinksInPath().path == holding.standardizedFileURL.resolvingSymlinksInPath().path
        else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Moves a staged file out of the share folder (the next share empties it) under the name it had, so
    /// the document or project made from it is named after it.
    private static func takeOut(_ staged: URL) -> URL? {
        let folder = holdingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(originalName(staged.lastPathComponent))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: staged, to: file)
            return file
        } catch {
            AppLogger(category: "ShareOpen").error("Could not take the shared file out of staging: \(error.localizedDescription)")
            return nil
        }
    }

    /// The Senko icon's route: the items wait as a plain share and a chat's composer takes them.
    private static func sendToChat(_ share: PendingShare, coordinator: ShareCoordinator) {
        SharedContainerStore.savePendingShare(PendingShare(items: share.items, timestamp: Date()))
        coordinator.raisePendingShare()
    }
}

/// The share sheet's "Save to Senko Files" row, in the app: what the row left in the app group moves into
/// Senko's shared folder, the one Files shows and every chat reads.
enum SavedFilesInbox {
    /// Moves every waiting file in; how many arrived. A name already taken gets a number ("Report 2.pdf").
    @discardableResult
    static func drain(from inbox: URL? = SharedContainerStore.savedFilesDirectory, into folder: URL = SenkoPaths.shared) -> Int {
        let files = FileManager.default
        guard let inbox, let batches = try? files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil),
              !batches.isEmpty else { return 0 }
        var moved = 0
        for batch in batches {
            for file in (try? files.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)) ?? [] {
                do {
                    try files.createDirectory(at: folder, withIntermediateDirectories: true)
                    try files.moveItem(at: file, to: SharedContainerStore.freeURL(for: file.lastPathComponent, in: folder))
                    moved += 1
                } catch {
                    AppLogger(category: "SavedFiles").error("Could not move a saved file into Files: \(error.localizedDescription)")
                }
            }
            // A file that couldn't move stays for the next try; an emptied share's folder goes.
            if ((try? files.contentsOfDirectory(atPath: batch.path)) ?? []).isEmpty { try? files.removeItem(at: batch) }
        }
        return moved
    }
}
