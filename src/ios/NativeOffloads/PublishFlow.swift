import Foundation

/// Publishing and deleting an app, shared by everything that can start one: the `senko-publish`
/// command, the web preview's menu and the Published apps list. One flow, so the rules about who
/// has to be there, what is asked, and which app a folder is are the same whoever started it.
enum PublishFlow {
    struct Options: Sendable {
        var name: String?
        /// An app id or URL to replace, published from another folder or device.
        var app: String?
        var deleteClasses: [String] = []
    }

    struct Deployed: Sendable {
        let app: PublishedApp
        let files: Int
        let bytes: Int
        let skipped: [String]
        let created: Bool
    }

    /// Posted whenever this device changed what is published (a deploy, pause, resume or delete),
    /// so screens that list the apps can catch up.
    static let changed = Notification.Name("SenkoPublishedAppsChanged")

    static func noteChange() {
        NotificationCenter.default.post(name: changed, object: nil)
    }

    /// The folder is not there, is not a folder, or part of its path is a link.
    enum FolderProblem: Error { case notAFolder }

    static let needsUser = PublishError(
        code: "needs_user",
        message: "Nobody is there to confirm right now. Nothing was changed. Tell the person it is ready, and run this again when they ask with Senko open.")

    static func deploy(_ path: PublishFolder.Path, options: Options = Options(),
                       environment: PublishTool.Environment) async throws -> Deployed {
        guard let root = environment.root(path.root), let opened = PublishFolder.open(root: root, below: path.below) else {
            throw FolderProblem.notAFolder
        }
        let folder = path.folder

        // One deploy of a folder at a time: a second one would ask twice, or publish a second app.
        let claim = "\(environment.chat)\n\(folder)"
        guard InFlight.shared.begin(claim) else {
            throw PublishError(code: "deploy_in_progress", message: "This folder is being published. Try again shortly.")
        }
        defer { InFlight.shared.end(claim) }

        // Packed before asking: what goes out is exactly what the sheet described.
        let package = try withExtendedLifetime(opened) {
            try environment.pack(opened.descriptor, path.below[path.below.count - 1])
        }
        let name = PublishPacker.cleanName(options.name) ?? package.name
        // Nobody there: nothing is asked of the backend, with or without a sheet to show. An agent
        // running on its own must not change, or probe, what a public address serves.
        guard await environment.attended() else { throw needsUser }
        let backend = environment.backend
        let links = environment.links

        func result(_ app: PublishedApp, created: Bool) -> Deployed {
            links.set(app.id, chat: environment.chat, folder: folder, url: app.url)
            links.clearPending(chat: environment.chat, folder: folder)
            noteChange()
            return Deployed(app: app, files: package.files.count, bytes: package.bytes, skipped: package.skipped, created: created)
        }

        var list: PublishList?
        // A folder this device already published goes to its app without a sheet.
        if options.app == nil, let linked = links.appID(chat: environment.chat, folder: folder) {
            do {
                return result(try await backend.deploy(appID: linked, name: name, deleteClasses: options.deleteClasses,
                                                       files: package.files), created: false)
            } catch let error as PublishError where error.code == "not_found" && error.status == 404 {
                // Deleted somewhere else, or publishing is switched off (every route answers 404 then).
                // Only a list that arrives without the app says it is gone; otherwise the record stays.
                let fetched = try await backend.list()
                guard !fetched.apps.contains(where: { $0.id == linked }) else { throw error }
                // Gone for every folder that was that app, in every chat.
                links.forget(appID: linked)
                list = fetched
            }
        }

        let account: PublishList
        if let list { account = list } else { account = try await backend.list() }
        guard account.canPublish else {
            throw PublishError(code: "subscription_required", message: "Subscribe to Senko to publish apps.")
        }
        var target = try options.app.map { try PublishTool.find($0, in: account.apps) }
        // An earlier first deploy of this folder got no answer. If it made an app, that app is the
        // one to publish to, or the person would end up with two.
        let lost = target == nil ? lostApp(environment, folder: folder, in: account.apps) : nil
        var kind = PublishConsentRequest.Kind.publish
        if let target { kind = .replace(url: target.url ?? "") }
        // Publishing to the lost app replaces what its address serves, so the sheet says which
        // address. Until it has one there is nothing to replace.
        if let url = lost?.url, !url.isEmpty { kind = .replace(url: url) }
        let showsTerms = !account.termsAccepted
        let request = PublishConsentRequest(kind: kind, chat: environment.chat, name: name, folder: folder,
                                            files: package.files.count, bytes: package.bytes, showsTerms: showsTerms)
        try await confirm(request, environment)
        // Tapping Publish on a sheet that showed the terms is what accepts them.
        if showsTerms { try await backend.acceptTerms() }

        let created = target == nil && lost == nil
        target = target ?? lost
        // Noted with the apps that exist now: on a retry none of them is the app this attempt made.
        if created { links.setPending(name, known: account.apps.map(\.id), chat: environment.chat, folder: folder) }
        do {
            return result(try await backend.deploy(appID: target?.id, name: name, deleteClasses: options.deleteClasses,
                                                   files: package.files), created: created)
        } catch let error as PublishError where created && (400..<500).contains(error.status) {
            // A new app that the backend refused outright: it kept nothing. After no reply or a
            // failure on its side the app may exist, and a deploy that was catching up with a
            // pending app says nothing about whether that app is there, so the note stays then.
            links.clearPending(chat: environment.chat, folder: folder)
            throw error
        }
    }

    /// Asks the person, deletes the app and forgets every folder that was it.
    static func delete(_ app: PublishedApp, environment: PublishTool.Environment) async throws {
        let request = PublishConsentRequest(
            kind: .delete(url: app.url ?? ""), chat: environment.chat, name: app.name ?? app.id,
            folder: environment.links.folder(for: app.id, chat: environment.chat) ?? "")
        try await confirm(request, environment)
        try await environment.backend.delete(app.id)
        environment.links.forget(appID: app.id)
        noteChange()
    }

    /// The app a pending first deploy of `folder` most likely made: same name, linked to no folder
    /// on this device, and not one the owner already had before that attempt, the most recently
    /// updated first. A name alone proves nothing: another app may simply be called the same.
    private static func lostApp(_ environment: PublishTool.Environment, folder: String, in apps: [PublishedApp]) -> PublishedApp? {
        guard let name = environment.links.pendingName(chat: environment.chat, folder: folder) else { return nil }
        let known = Set(environment.links.pendingKnown(chat: environment.chat, folder: folder))
        return apps.enumerated()
            .filter { $0.element.name == name && !known.contains($0.element.id) && !environment.links.isLinked(appID: $0.element.id) }
            .max { lhs, rhs in
                let left = updated(lhs.element), right = updated(rhs.element)
                // Equal times keep the backend's order: the earlier entry wins.
                return left == right ? lhs.offset > rhs.offset : left < right
            }?.element
    }

    private static func updated(_ app: PublishedApp) -> Date {
        guard let text = app.updatedAt else { return .distantPast }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? .distantPast
    }

    private static func confirm(_ request: PublishConsentRequest, _ environment: PublishTool.Environment) async throws {
        switch await environment.ask(request) {
        case .accepted:
            return
        case .cancelled:
            throw PublishError(code: "cancelled", message: "The person chose Cancel. Nothing was changed. Do not try again unless they ask.")
        case .needsUser:
            throw needsUser
        }
    }
}

/// The folders being deployed right now, across every running command.
private final class InFlight: @unchecked Sendable {
    static let shared = InFlight()
    private let lock = NSLock()
    private var claims: Set<String> = []

    func begin(_ claim: String) -> Bool { lock.withLock { claims.insert(claim).inserted } }
    func end(_ claim: String) { lock.withLock { _ = claims.remove(claim) } }
}
