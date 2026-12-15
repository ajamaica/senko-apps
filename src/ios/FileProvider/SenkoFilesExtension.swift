import FileProvider
import Foundation
import os
import UniformTypeIdentifiers

/// Shows the App Group's Senko folder in the Files app.
///
/// `Info.plist` names this class. It adapts the framework's calls to `FileProviderDisk`: every
/// change runs on one serial queue, lookups run beside it, each call completes exactly once,
/// and signals go out only after that.
final class FileProviderExtension: NSObject, NSFileProviderReplicatedExtension, @unchecked Sendable {
    private typealias Reply = (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void

    private struct Finished<Value> {
        var value: Value
        var signals: [NSFileProviderItemIdentifier] = []
        /// Undoes a result nobody will receive, such as a fetched copy after a cancel.
        var discard: (() -> Void)?
    }

    /// Who replies to one request. A cancel replies at once unless the work has started its
    /// commit; after that the work finishes and replies, so nothing is ever half applied.
    private final class Ticket: @unchecked Sendable {
        private enum State { case open, committing, closed }
        private let lock = NSLock()
        private var state = State.open

        var isCancelled: Bool { lock.withLock { state == .closed } }

        /// Right before the step that can't be taken back. Throws once a cancel has replied.
        /// A second call, as a retry at another name makes, is fine.
        func commit() throws {
            try lock.withLock {
                guard state != .closed else { throw FileProviderFailure.cancelled }
                state = .committing
            }
        }

        /// For the cancellation handler: true when it should reply.
        func cancel() -> Bool {
            lock.withLock {
                guard state == .open else { return false }
                state = .closed
                return true
            }
        }

        /// For the work: true when it should reply.
        func finish() -> Bool {
            lock.withLock {
                guard state != .closed else { return false }
                state = .closed
                return true
            }
        }
    }

    static let topLevelSubdirs = FileProviderRules.fixedFolders

    /// Resolved once. Without the App Group the extension still loads and shows nothing, where
    /// a crash would have the system relaunch it in a loop.
    static let providerRoot: URL = {
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app")
        if container == nil { logger.error("App Group is missing, using the temporary directory") }
        return FileProviderRules.providerRoot(container: container, temporary: FileManager.default.temporaryDirectory)
    }()

    private static let logger = Logger(subsystem: "com.usesenko.app.FileProvider", category: "Extension")
    private static let queue = DispatchQueue(label: "com.usesenko.app.FileProvider.operations", qos: .userInitiated)
    /// Lookups only read, so they never wait behind a long copy.
    private static let readQueue = DispatchQueue(label: "com.usesenko.app.FileProvider.lookups", qos: .userInitiated,
                                                 attributes: .concurrent)

    private let domain: NSFileProviderDomain
    private let disk = FileProviderDisk(root: FileProviderExtension.providerRoot)

    required init(domain: NSFileProviderDomain) {
        self.domain = domain
        super.init()
        Self.queue.sync { startUp() }
    }

    func invalidate() {
        Self.logger.info("invalidate")
    }

    private func startUp() {
        do {
            try disk.createFixedFolders()
        } catch {
            Self.logger.error("Fixed folders: \(error.localizedDescription, privacy: .public)")
        }
        FPSyncTraceLog.log(traceLine())

        let recovery = FileProviderRecovery(root: disk.root, log: { Self.logger.error("\($0, privacy: .public)") })
        recovery.recoverFakeTrash()
        recovery.removeOldLogFolders()
        recovery.removeMovedFolderList()
        do {
            try disk.clearStaging()
        } catch {
            Self.logger.error("Staging: \(error.localizedDescription, privacy: .public)")
        }
        let systemTemporary = try? NSFileProviderManager(for: domain)?.temporaryDirectoryURL()
        FileProviderDisk.clearFetchCopies(in: [FileManager.default.temporaryDirectory] + (systemTemporary.map { [$0] } ?? []))
    }

    private func traceLine() -> String {
        let info = Bundle.main.infoDictionary
        let executable = Bundle.main.executablePath
        let attributes = executable.flatMap { try? FileManager.default.attributesOfItem(atPath: $0) }
        return FileProviderRules.traceLine(FileProviderRules.Launch(
            domain: domain.identifier.rawValue,
            version: info?["CFBundleShortVersionString"] as? String,
            build: info?["CFBundleVersion"] as? String,
            executableDate: attributes?[.modificationDate] as? Date,
            runsOnMac: ProcessInfo.processInfo.isiOSAppOnMac,
            root: disk.root,
            folderCounts: disk.folderCounts()))
    }

    // MARK: Reading

    func item(for identifier: NSFileProviderItemIdentifier,
              request: NSFileProviderRequest,
              completionHandler: @escaping (NSFileProviderItem?, Error?) -> Void) -> Progress {
        schedule(on: Self.readQueue, reply: { result in
            switch result {
            case .success(let item): completionHandler(item, nil)
            case .failure(let error): completionHandler(nil, error)
            }
        }, work: { [disk] _ in
            Finished(value: Self.item(from: try disk.entry(for: identifier)))
        })
    }

    func enumerator(for containerItemIdentifier: NSFileProviderItemIdentifier,
                    request: NSFileProviderRequest) throws -> NSFileProviderEnumerator {
        switch containerItemIdentifier {
        case .workingSet:
            return FileProviderEnumerator(containerItemIdentifier: .rootContainer, recursive: true)
        case .rootContainer, .trashContainer:
            return FileProviderEnumerator(containerItemIdentifier: containerItemIdentifier)
        default:
            guard FileProviderRules.isSafeIdentifier(containerItemIdentifier) else {
                throw FileProviderFailure.noSuchItem
            }
            return FileProviderEnumerator(containerItemIdentifier: containerItemIdentifier)
        }
    }

    func fetchContents(for itemIdentifier: NSFileProviderItemIdentifier,
                       version requestedVersion: NSFileProviderItemVersion?,
                       request: NSFileProviderRequest,
                       completionHandler: @escaping (URL?, NSFileProviderItem?, Error?) -> Void) -> Progress {
        schedule(reply: { result in
            switch result {
            case .success(let fetched): completionHandler(fetched.url, fetched.item, nil)
            case .failure(let error): completionHandler(nil, nil, error)
            }
        }, work: { [disk, self] ticket -> Finished<(url: URL, item: FileProviderItem)> in
            let fetched = try disk.fetch(itemIdentifier, into: temporaryFolder(), shouldStop: { ticket.isCancelled })
            return Finished(value: (url: fetched.copy, item: Self.item(from: fetched.entry)),
                            discard: { try? FileManager.default.removeItem(at: fetched.copy) })
        })
    }

    /// The system's own folder, which it empties.
    private func temporaryFolder() -> URL {
        do {
            if let folder = try NSFileProviderManager(for: domain)?.temporaryDirectoryURL() { return folder }
        } catch {
            Self.logger.error("Temporary folder: \(error.localizedDescription, privacy: .public)")
        }
        return FileManager.default.temporaryDirectory
    }

    // MARK: Writing

    func createItem(basedOn itemTemplate: NSFileProviderItem,
                    fields: NSFileProviderItemFields,
                    contents url: URL?,
                    options: NSFileProviderCreateItemOptions = [],
                    request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        // Read on the caller's thread: the template belongs to the framework.
        let name = itemTemplate.filename
        let parent = itemTemplate.parentItemIdentifier
        let kind = FileProviderRules.newItem(contentType: itemTemplate.contentType ?? nil, hasContents: url != nil)
        return schedule(reply: Self.itemReply(completionHandler), work: { [disk] ticket in
            let outcome = try disk.create(named: name, in: parent, as: kind, contents: url,
                                          mayAlreadyExist: options.contains(.mayAlreadyExist),
                                          checkpoint: { try ticket.commit() }, shouldStop: { ticket.isCancelled })
            return Finished(value: (Self.item(from: outcome.entry), outcome.fetch), signals: outcome.signals)
        })
    }

    func modifyItem(_ item: NSFileProviderItem,
                    baseVersion version: NSFileProviderItemVersion,
                    changedFields: NSFileProviderItemFields,
                    contents newContents: URL?,
                    options: NSFileProviderModifyItemOptions = [],
                    request: NSFileProviderRequest,
                    completionHandler: @escaping (NSFileProviderItem?, NSFileProviderItemFields, Bool, Error?) -> Void) -> Progress {
        let identifier = item.itemIdentifier
        let isPackage = FileProviderRules.isPackage(contentType: item.contentType ?? nil, filename: item.filename)
        let change = FileProviderDisk.Change(fields: changedFields, filename: item.filename,
                                             parent: item.parentItemIdentifier, contents: newContents, isPackage: isPackage)
        return schedule(reply: Self.itemReply(completionHandler), work: { [disk] ticket in
            let outcome = try disk.modify(identifier, change, checkpoint: { try ticket.commit() },
                                          shouldStop: { ticket.isCancelled })
            return Finished(value: (Self.item(from: outcome.entry), outcome.fetch), signals: outcome.signals)
        })
    }

    func deleteItem(identifier: NSFileProviderItemIdentifier,
                    baseVersion version: NSFileProviderItemVersion,
                    options: NSFileProviderDeleteItemOptions = [],
                    request: NSFileProviderRequest,
                    completionHandler: @escaping (Error?) -> Void) -> Progress {
        schedule(reply: { result in
            switch result {
            case .success: completionHandler(nil)
            case .failure(let error): completionHandler(error)
            }
        }, work: { [disk] ticket -> Finished<Void> in
            let outcome = try disk.delete(identifier, recursive: options.contains(.recursive),
                                          checkpoint: { try ticket.commit() }, shouldStop: { ticket.isCancelled })
            return Finished(value: (), signals: outcome.signals)
        })
    }

    // MARK: Sequencing

    /// Runs `work` on a queue, replies once, then signals what it changed. A cancel replies at
    /// once, as the framework asks; work that has not started then never runs, and work that
    /// is running stops at its next check.
    private func schedule<Value>(on queue: DispatchQueue = FileProviderExtension.queue,
                                 reply: @escaping (Result<Value, Error>) -> Void,
                                 work: @escaping (Ticket) throws -> Finished<Value>) -> Progress {
        let progress = Progress(totalUnitCount: 1)
        let ticket = Ticket()
        nonisolated(unsafe) let reply = reply
        nonisolated(unsafe) let work = work
        progress.cancellationHandler = {
            if ticket.cancel() { reply(.failure(FileProviderFailure.cancelled)) }
        }
        queue.async { [self] in
            guard !ticket.isCancelled else { return }
            let result = Result { try work(ticket) }
            guard ticket.finish() else {
                if case .success(let finished) = result { finished.discard?() }
                return
            }
            progress.completedUnitCount = 1
            switch result {
            case .success(let finished):
                reply(.success(finished.value))
                signal(finished.signals)
            case .failure(let error as FileProviderFailure.Committed):
                Self.logger.error("Kept where it landed: \(error.landed, privacy: .public)")
                reply(.failure(Self.boundary(error.error)))
                signal(error.signals)
            case .failure(let error):
                reply(.failure(Self.boundary(error)))
            }
        }
        return progress
    }

    /// Errors the system knows. A refused delete carries the item, so the system restores it.
    private static func boundary(_ error: Error) -> Error {
        if let rejected = error as? FileProviderFailure.DeletionRejected {
            return NSError.fileProviderErrorForRejectedDeletion(of: item(from: rejected.entry))
        }
        return FileProviderFailure.boundary(error)
    }

    private func signal(_ containers: [NSFileProviderItemIdentifier]) {
        guard !containers.isEmpty, let manager = NSFileProviderManager(for: domain) else { return }
        for container in containers {
            manager.signalEnumerator(for: container) { error in
                if let error {
                    Self.logger.error("Signal: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private static func item(from entry: FileProviderDisk.Entry) -> FileProviderItem {
        FileProviderItem(url: entry.url, parentIdentifier: entry.parent, isRoot: entry.isRoot)
    }

    /// Writes finish everything themselves: no fields left. The system fetches only when the
    /// disk copy it holds is stale.
    private static func itemReply(_ completionHandler: @escaping Reply) -> (Result<(FileProviderItem, Bool), Error>) -> Void {
        { result in
            switch result {
            case .success(let (item, fetch)): completionHandler(item, [], fetch, nil)
            case .failure(let error): completionHandler(nil, [], false, error)
            }
        }
    }
}
