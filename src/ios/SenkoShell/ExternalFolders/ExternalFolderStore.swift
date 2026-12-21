import Foundation
import Combine
#if !targetEnvironment(macCatalyst)
import FileProvider
#endif

@MainActor final class MountedFoldersManager: ObservableObject {
    static let shared = MountedFoldersManager()
    static let maxMountCount = 10
    @Published private(set) var revision: UInt64 = 0
    private(set) var entries: [MountedFolderEntry] = []
    private(set) var activationStates: [UUID: MountActivationState] = [:]
    private struct Scope { let url: URL;var canonical: String? }
    nonisolated enum MaterializationOutcome: Sendable { case alreadyPresent,materialized,unavailable }
    private var scopes: [UUID: Scope] = [:]
    private var versions: [UUID: UInt64] = [:]
    private let logger = AppLogger(category: "ExternalFolders")
    private let storeURL: URL
    private let resolve: @Sendable (Data) throws -> (URL,Bool)
    private let scopeStart: @Sendable (URL) -> Bool
    private let scopeStop: @Sendable (URL) -> Void
    private let bookmark: @Sendable (URL) throws -> Data
    private let canonical: @Sendable (URL) -> String
    private let materialize: @Sendable (URL,UInt64) async -> MaterializationOutcome
    private let now: @Sendable () -> UInt64
    private let probe: (URL) -> Bool
    private let snapshot: @MainActor ([ExecutionCoordinator.ExternalMountSpec]) -> Void
    private let mention: @MainActor () -> Void
    private let schedule: MountDeadline.Scheduler
    init(storeURL: URL? = nil,legacyStoreURL: URL? = nil,
         resolve: @escaping @Sendable (Data) throws -> (URL,Bool) = MountedFoldersManager.resolveBookmark,
         scopeStart: @escaping @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
         scopeStop: @escaping @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() },
         bookmark: @escaping @Sendable (URL) throws -> Data = { try $0.bookmarkData(options: .minimalBookmark,includingResourceValuesForKeys: nil,relativeTo: nil) },
         canonical: @escaping @Sendable (URL) -> String = { $0.resolvingSymlinksInPath().standardized.path },
         materialize: (@Sendable (URL,UInt64) async -> MaterializationOutcome)? = nil,
         materializationIO: MaterializationIO = .init(),
         probe: @escaping (URL) -> Bool = MountedFoldersManager.probeWritable,
         snapshot: @escaping @MainActor ([ExecutionCoordinator.ExternalMountSpec]) -> Void = MountedFoldersManager.applySnapshot,
         mention: @escaping @MainActor () -> Void = { FileMentionIndex.shared.invalidateCache(reason: "external folders updated") },
         schedule: @escaping MountDeadline.Scheduler = MountDeadline.schedule,
         move: (URL,URL) throws -> Void = { try FileManager.default.moveItem(at: $0,to: $1) },
         copy: (URL,URL) throws -> Void = { try FileManager.default.copyItem(at: $0,to: $1) }) {
        self.storeURL = storeURL ?? AIChatViewModel.senkoConfigRoot.appendingPathComponent("mounted-folders.json")
        self.resolve = resolve;self.scopeStart = scopeStart;self.scopeStop = scopeStop;self.bookmark = bookmark
        self.canonical = canonical;self.probe = probe;self.snapshot = snapshot;self.mention = mention;self.schedule = schedule
        self.now = materializationIO.now
        self.materialize = materialize ?? { url,deadline in await Self.materializeContents(url: url,expires: deadline,io: materializationIO) }
        let legacy = legacyStoreURL ?? (storeURL == nil ? AIChatViewModel.senkoAppGroupRoot.appendingPathComponent("mounted-folders.json") : nil)
        if let legacy,legacy != self.storeURL,FileManager.default.fileExists(atPath: legacy.path) {
            if FileManager.default.fileExists(atPath: self.storeURL.path) {
                do { try FileManager.default.removeItem(at: legacy) }
                catch { logger.error("Could not remove obsolete mount settings: \(error.localizedDescription)") }
            }
            else {
                try? FileManager.default.createDirectory(at: self.storeURL.deletingLastPathComponent(),withIntermediateDirectories: true)
                do { try move(legacy,self.storeURL) }
                catch {
                    logger.error("Could not move mount settings: \(error.localizedDescription)")
                    do { try copy(legacy,self.storeURL);try FileManager.default.removeItem(at: legacy) }
                    catch { logger.error("Could not finish copying mount settings: \(error.localizedDescription)") }
                }
            }
        }
        if FileManager.default.fileExists(atPath: self.storeURL.path) {
            do { entries = try JSONDecoder().decode([MountedFolderEntry].self,from: Data(contentsOf: self.storeURL)) }
            catch { logger.error("Could not load mount settings: \(error.localizedDescription)") }
        }
    }
    private func changed() { revision &+= 1 }
    private func save() {
        do {
            try FileManager.default.createDirectory(at: storeURL.deletingLastPathComponent(),withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: storeURL,options: .atomic)
        } catch { logger.error("Could not save mount settings: \(error.localizedDescription)") }
        mention();changed()
    }
    func isNameAvailable(_ name: String,excludingId: UUID? = nil) -> Bool { !entries.contains { $0.id != excludingId && $0.name == name } }
    enum AddError: Error,LocalizedError {
        case invalidName,nameTaken,limitReached
        var errorDescription: String? {
            switch self {
            case .invalidName: AppLocalized("Choose a folder name without slashes.")
            case .nameTaken: AppLocalized("Another folder already uses this name.")
            case .limitReached: AppLocalized("Disconnect a folder before adding another.")
            }
        }
    }
    func add(pickedURL: URL,customName: String,userAllowWrite: Bool) throws -> MountedFolderEntry {
        let name = customName.trimmingCharacters(in: .whitespaces)
        guard MountedFolderEntry.isValidMountName(name) else { throw AddError.invalidName }
        guard isNameAvailable(name) else { throw AddError.nameTaken }
        guard entries.count < Self.maxMountCount else { throw AddError.limitReached }
        let temporary = scopeStart(pickedURL)
        defer { if temporary { scopeStop(pickedURL) } }
        let entry = MountedFolderEntry(id: UUID(),name: name,sourceDisplayName: Self.humanReadableSourceName(for: pickedURL),
                                       bookmark: try bookmark(pickedURL),createdAt: Date(),isWritable: probe(pickedURL),userAllowWrite: userAllowWrite)
        entries.append(entry);save()
        let version = advance(entry.id)
        _ = attach(id: entry.id,version: version,url: pickedURL,stale: false,checkContents: false)
        pushExternalMountSnapshot()
        return entry
    }
    func rename(id: UUID,to newName: String) throws {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard MountedFolderEntry.isValidMountName(name) else { throw AddError.invalidName }
        guard isNameAvailable(name,excludingId: id) else { throw AddError.nameTaken }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].name = name;save();pushExternalMountSnapshot()
    }
    func setUserAllowWrite(id: UUID,to allow: Bool) {
        guard let index = entries.firstIndex(where: { $0.id == id }),entries[index].userAllowWrite != allow else { return }
        entries[index].userAllowWrite = allow;save();pushExternalMountSnapshot()
    }
    func refreshWritability(id: UUID) {
        guard let url = scopes[id]?.url,let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let writable = probe(url)
        guard entries[index].isWritable != writable else { return }
        entries[index].isWritable = writable;save();pushExternalMountSnapshot()
    }
    func refreshAllWritability() { for entry in entries { refreshWritability(id: entry.id) } }
    private func advance(_ id: UUID) -> UInt64 { versions[id,default: 0] &+= 1;return versions[id]! }
    private func current(_ id: UUID,_ version: UInt64) -> Bool { versions[id] == version && entries.contains { $0.id == id } }
    private func release(_ id: UUID) { if let scope = scopes.removeValue(forKey: id) { scopeStop(scope.url) } }
    func remove(id: UUID) {
        _ = advance(id);release(id);activationStates[id] = nil;entries.removeAll { $0.id == id };save();pushExternalMountSnapshot()
    }
    private struct Resolution: Sendable { let url: URL;let stale: Bool }
    func activateAll() {
        let candidates = entries
        Task {
            for entry in candidates where scopes[entry.id] == nil {
                guard entries.contains(where: { $0.id == entry.id }) else { continue }
                let version = advance(entry.id),resolver = resolve,data = entry.bookmark
                do {
                    let resolved: Resolution = try await MountDeadline.run(seconds: 5,schedule: schedule) { finish in
                        DispatchQueue.global(qos: .utility).async { finish(Result { let result = try resolver(data);return Resolution(url: result.0,stale: result.1) }) }
                    }
                    guard current(entry.id,version) else { continue }
                    _ = attach(id: entry.id,version: version,url: resolved.url,stale: resolved.stale,checkContents: true)
                } catch {
                    guard current(entry.id,version) else { continue }
                    let message = error is MountDeadlineError ? AppLocalized("The file provider did not respond. Try reconnecting the folder.") : error.localizedDescription
                    activationStates[entry.id] = .failed(message);changed()
                }
            }
            pushExternalMountSnapshot()
        }
    }
    nonisolated private static func resolveBookmark(_ data: Data) throws -> (URL,Bool) {
        var stale = false
        let url = try URL(resolvingBookmarkData: data,options: .withoutUI,relativeTo: nil,bookmarkDataIsStale: &stale)
        return (url,stale)
    }
    func activate(entry: MountedFolderEntry) -> MountActivationState {
        if let scope = scopes[entry.id] { let state = MountActivationState.active(resolvedURL: scope.url);activationStates[entry.id] = state;changed();return state }
        let version = advance(entry.id)
        do {
            let (url,stale) = try resolve(entry.bookmark)
            return attach(id: entry.id,version: version,url: url,stale: stale,checkContents: false)
        } catch { let state = MountActivationState.failed(error.localizedDescription);activationStates[entry.id] = state;changed();return state }
    }
    private func attach(id: UUID,version: UInt64,url: URL,stale: Bool,checkContents: Bool) -> MountActivationState {
        guard scopeStart(url) else { activationStates[id] = .permissionDenied;changed();return .permissionDenied }
        scopes[id] = Scope(url: url)
        if stale {
            do {
                let renewed = try bookmark(url)
                if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].bookmark = renewed;save() }
            } catch { activationStates[id] = .stale;changed();return .stale }
        }
        scopes[id]?.canonical = url.standardizedFileURL.path
        activationStates[id] = .active(resolvedURL: url);changed()
        let canonicalize = canonical
        DispatchQueue.global(qos: .utility).async {
            let path = canonicalize(url)
            Task { @MainActor in
                guard self.current(id,version),self.scopes[id] != nil else { return }
                self.scopes[id]?.canonical = path;self.changed()
            }
        }
        if checkContents { checkContentsOfMount(id: id,version: version,url: url) }
        return .active(resolvedURL: url)
    }
    private func checkContentsOfMount(id: UUID,version: UInt64,url: URL) {
        let start = scopeStart,stop = scopeStop,work = materialize,deadline = now() &+ 10_000_000_000,scheduler = schedule
        Task {
            let outcome: MaterializationOutcome
            do {
                outcome = try await MountDeadline.run(seconds: 10,schedule: scheduler) { finish in
                    Task.detached(priority: .utility) {
                        guard start(url) else { finish(.success(.unavailable));return }
                        defer { stop(url) }
                        finish(.success(await work(url,deadline)))
                    }
                }
            } catch { outcome = .unavailable }
            guard current(id,version),scopes[id] != nil else { return }
            if case .unavailable = outcome {
                _ = advance(id);release(id);activationStates[id] = .contentsUnavailable;changed();pushExternalMountSnapshot()
            }
        }
    }
    func pushExternalMountSnapshot() {
        let mounts = entries.compactMap { entry -> ExecutionCoordinator.ExternalMountSpec? in
            guard case .active = activationStates[entry.id],let scope = scopes[entry.id] else { return nil }
            return .init(linuxDir: "\(AIChatViewModel.senkoMountsLinuxDir)/\(entry.name)",hostPath: scope.canonical ?? scope.url.path,readOnly: !entry.effectiveWritable)
        }
        snapshot(mounts)
    }
    private static func applySnapshot(_ specs: [ExecutionCoordinator.ExternalMountSpec]) {
        ExecutionCoordinator.setExternalMountSnapshot(specs)
        Task { await ExecutionCoordinator.shared.applyExternalMountSnapshot() }
    }
    func resolvedURL(for id: UUID) -> URL? { scopes[id]?.url }
    func canonicalPath(for id: UUID) -> String? { scopes[id]?.canonical }
    func resolvedURL(forName name: String) -> URL? { entries.first { $0.name == name }.flatMap { scopes[$0.id]?.url } }
    nonisolated static func humanReadableSourceName(for url: URL) -> String {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(where: { $0.hasPrefix("iCloud~") }) else { return url.lastPathComponent }
        let container = parts[index].split(separator: "~").last.map(String.init) ?? parts[index]
        return ([container] + Array(parts.dropFirst(index + 1))).joined(separator: " › ")
    }
    nonisolated static func probeWritable(at url: URL) -> Bool {
        var coordinationError: NSError?
        var writable = false
        NSFileCoordinator().coordinate(writingItemAt: url,options: [],error: &coordinationError) { coordinated in
            let probe = coordinated.appendingPathComponent(".senko-probe-" + UUID().uuidString)
            do { try Data().write(to: probe,options: .atomic);try FileManager.default.removeItem(at: probe);writable = true } catch {}
        }
        return coordinationError == nil && writable
    }

    nonisolated struct MaterializationIO: Sendable {
        var now: @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }
        var reachable: @Sendable (URL) -> Bool = {
            var info = stat()
            return stat($0.path, &info) == 0
        }
        var coordinate: @Sendable (URL) -> Void = {
            var error: NSError?
            NSFileCoordinator().coordinate(readingItemAt: $0, options: [.withoutChanges], error: &error) { _ in }
        }
        #if !targetEnvironment(macCatalyst)
        var domains: @Sendable () async -> [NSFileProviderDomain] = {
            await withCheckedContinuation { continuation in
                NSFileProviderManager.getDomainsWithCompletionHandler { domains, _ in
                    continuation.resume(returning: domains)
                }
            }
        }
        var signal: @Sendable (NSFileProviderDomain) async -> Void = { domain in
            guard let manager = NSFileProviderManager(for: domain) else { return }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                manager.signalEnumerator(for: .rootContainer) { _ in continuation.resume() }
            }
        }
        #endif
        var pause: @Sendable () async -> Void = { try? await Task.sleep(nanoseconds: 250_000_000) }
    }
    nonisolated private static func materializeContents(
        url: URL, expires: UInt64, io: MaterializationIO
    ) async -> MaterializationOutcome {
        guard io.now() < expires else { return .unavailable }
        let present = io.reachable(url)
        guard io.now() < expires else { return .unavailable }
        if present { return .alreadyPresent }
        io.coordinate(url)
        guard io.now() < expires else { return .unavailable }
        let coordinated = io.reachable(url)
        guard io.now() < expires else { return .unavailable }
        if coordinated { return .materialized }
        #if !targetEnvironment(macCatalyst)
        let domains = await io.domains()
        guard io.now() < expires else { return .unavailable }
        let components = Set(url.pathComponents)
        let domain = domains.first { components.contains($0.identifier.rawValue) }
            ?? domains.first { url.path.contains($0.identifier.rawValue) }
        if let domain { await io.signal(domain) }
        #endif
        while io.now() < expires {
            let available = io.reachable(url)
            guard io.now() < expires else { return .unavailable }
            if available { return .materialized }
            await io.pause()
        }
        return .unavailable
    }
}
