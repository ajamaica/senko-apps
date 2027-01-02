import Foundation
import CryptoKit

/// App lifecycle and mount ownership for the shared Rust interpreter.
/// The old Alpine tree is a read-only migration source, never a live filesystem.
final class SandboxKernel: @unchecked Sendable {
    static let shared = SandboxKernel()
    private let lock = NSRecursiveLock()
    private let stateLock = NSLock()
    private var ready = false
    private var runtime: RustRuntimeKernel?
    private let governor = RuntimeCPUGovernor(readCPU: SenkoRuntimeCPUSeconds)
    func beginBackgroundCPUGovernor() { governor.begin() }
    func endBackgroundCPUGovernor() { governor.end() }
    private var executor: RustCommandExecutor?
    private var extraMounts: [String: RustRuntimeSession.Mount] = [:]
    private let terminalLock = NSLock()
    private var terminal: RustRuntimeProcess?
    /// Shells that outlive their screen, by terminal id (see "Kept terminals").
    private var keptTerminals: [String: RustRuntimeProcess] = [:]
    /// One input queue per kept shell: a shell that stops reading must not hold up typing in another.
    private var keptInputQueues: [String: DispatchQueue] = [:]
    /// When the shared folders were last walked for a terminal line (uptime; under `lock`). Lines sent in a burst (a
    /// paste, key repeat) share one walk.
    private var lastHostImport: TimeInterval = 0
    private static let hostImportGap: TimeInterval = 0.1
    private var terminalGeneration: UInt64 = 0
    private let inputQueue = DispatchQueue(label: "senko.terminal.input")
    private var columns: UInt16 = 80
    private var rows: UInt16 = 24
    private var callback: ((Data) -> Void)?
    private var environment: [String: String] = [:]
    private init() {}

    var isBooted: Bool { stateLock.withLock { ready } }
    var customEnvironment: [String: String]? {
        get { stateLock.withLock { environment } }
        set { stateLock.withLock { environment = newValue ?? [:] } }
    }
    var baseDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("senko-runtime", isDirectory: true)
    }
    func activeDirectory() throws -> URL {
        let pointer = baseDirectory.appendingPathComponent("current")
        guard FileManager.default.fileExists(atPath: pointer.path) else { return baseDirectory }
        let name = try String(contentsOf: pointer, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.hasPrefix("generation-"), UUID(uuidString: String(name.dropFirst(11))) != nil,
              !name.contains("/"), name.count == 47 else {
            throw RustRuntimeSession.Failure(message: "Invalid runtime generation pointer")
        }
        let directory = baseDirectory.appendingPathComponent(name, isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.appendingPathComponent("store/rootfs.bin").path) else {
            throw RustRuntimeSession.Failure(message: "Active runtime storage is missing; original generations retained")
        }
        return directory
    }

    private var linkSweepStarted = false
    private let linkSweep = DispatchGroup()

    /// Starts the launch link sweep once, on a worker queue. Called at app launch; boot waits for it,
    /// and starts it itself if launch did not.
    func startLaunchLinkSweep() {
        let start = stateLock.withLock { () -> Bool in
            defer { linkSweepStarted = true }
            return !linkSweepStarted
        }
        guard start else { return }
        linkSweep.enter()
        DispatchQueue.global(qos: .utility).async { [linkSweep] in
            defer { linkSweep.leave() }
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
            guard let swept = Self.sweepAppFolderLinksOncePerVersion(marker: Self.linkSweepMarker, version: version, shared: [
                AIChatViewModel.senkoMemoryPersistentDir, AIChatViewModel.senkoSkillsPersistentDir,
                AIChatViewModel.senkoSharedPersistentDir, AIChatViewModel.senkoMcpServersPersistentDir,
            ], sessionsRoot: AIChatViewModel.senkoPersistentBase) else { return }
            // Counts only: which links, and where they pointed, stay out of the log.
            if swept.removed > 0 || swept.failed > 0 {
                AppLogger(category: "Sandbox").warning("[Sandbox] startup link sweep: removed \(swept.removed), failed \(swept.failed)")
            }
        }
    }

    /// In Application Support: outside every mount (App Group folders and Library/SenkoChat) and
    /// every Senko backup, and excluded from device backups.
    static var linkSweepMarker: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("senko-link-sweep-version")
    }

    /// `sweepAppFolderLinks` once per app version: `marker` names the version whose sweep completed
    /// and is written only after it did. Later links are the runtime's, which cleans app-owned
    /// mounts on attach and refresh. Nil when skipped.
    static func sweepAppFolderLinksOncePerVersion(marker: URL, version: String, shared: [URL], sessionsRoot: URL) -> (removed: Int, failed: Int)? {
        if GuestFolderFile.text(at: marker) == version { return nil }
        let swept = sweepAppFolderLinks(shared: shared, sessionsRoot: sessionsRoot)
        if swept.failed == 0 {
            try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? GuestFolderFile.write(Data(version.utf8), to: marker)
            var url = marker
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        }
        return swept
    }

    /// One pass over the app-owned mount folders (the four shared ones and
    /// each chat's) removing links that break the runtime's rule, for links
    /// made before the rule existed. Connected folders are never touched.
    static func sweepAppFolderLinks(shared: [URL], sessionsRoot: URL) -> (removed: Int, failed: Int) {
        var folders = shared
        let sessions = (try? FileManager.default.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: nil)) ?? []
        for session in sessions where !GuestFolderFile.isLink(session) {
            for bucket in ["attachments", "offloads", "workspace", "browser"] { folders.append(session.appendingPathComponent(bucket)) }
        }
        return folders.reduce(into: (removed: 0, failed: 0)) { total, folder in
            let swept = GuestFolderFile.removeRuleBreakingLinks(in: folder)
            total.removed += swept.removed
            total.failed += swept.failed
        }
    }

    /// Blocking; callers perform boot on a worker queue.
    func boot() throws {
        lock.lock(); defer { lock.unlock() }
        if isBooted { return }
        // Before the first runtime attaches to an app folder; host readers before this never follow links.
        startLaunchLinkSweep()
        linkSweep.wait()
        let directory = try activeDirectory()
        let source = directory == baseDirectory ? RootfsManager.shared.rootfsPath : directory.appendingPathComponent("import")
        if !FileManager.default.fileExists(atPath: directory.appendingPathComponent("store/rootfs.bin").path) {
            try RootfsManager.shared.installIfNeeded()
        }
        NativeToolCatalog.registerAll()
        extraMounts = Dictionary(ExecutionCoordinator.runtimeExternalMounts.map { ($0.target, $0) }, uniquingKeysWith: { _, new in new })
        let candidate: RustRuntimeKernel
        if let retained = runtime { candidate = retained }
        else {
            candidate = try makeRuntime(directory: directory, source: source)
            runtime = candidate // Retain failed checkpoints so the next boot can retry.
        }
        try candidate.boot()
        let recovered = directory.appendingPathComponent("global-mounts-migrated")
        if FileManager.default.fileExists(atPath: source.appendingPathComponent("meta.db").path),
           !FileManager.default.fileExists(atPath: recovered.path) {
            let globalTargets: Set<String> = ["/var/senko/memory", "/var/senko/skills", "/var/senko/shared", "/var/senko/mcp-servers"]
            try candidate.migrateLegacyDirectories(try mounts(sessionID: nil).filter { globalTargets.contains($0.target) })
            try Data("1\n".utf8).write(to: recovered, options: .atomic)
        }
        stateLock.withLock { executor = RustCommandExecutor(kernel: candidate) }
        stateLock.withLock { ready = true }
        // Boot copies the bundled /etc files (pip.conf among them) over the guest, so
        // put the user's active mirrors back once the runtime is up.
        Task { @MainActor in MirrorSpeedTestViewModel.shared.applyAllActiveMirrors() }
    }

    private func makeRuntime(directory: URL, source: URL) throws -> RustRuntimeKernel {
        let assets = try stageAssets(in: directory)
        let manifest = source.appendingPathComponent("metadata.json")
        let database = source.appendingPathComponent("meta.db")
        let fresh = FileManager.default.fileExists(atPath: manifest.path)
        var legacyMounts = ["/etc/resolv.conf"] + ["attachments", "offloads", "workspace", "browser", "memory", "skills", "shared", "mcp-servers"].map { "/var/minis/" + $0 }
        // The old mount manager used one directory symlink per external folder.
        // Enumerate only names; never resolve or read the linked host contents.
        let oldMounts = source.appendingPathComponent("data/var/minis/mounts")
        if let values = try? oldMounts.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]),
           values.isSymbolicLink != true, values.isDirectory == true {
            for name in (try FileManager.default.contentsOfDirectory(atPath: oldMounts.path)) {
                legacyMounts.append("/var/minis/mounts/" + name)
            }
        }
        let configuration = RustRuntimeKernel.Configuration(source: source.appendingPathComponent("data"),
            legacyDatabase: fresh ? nil : database, directory: directory, assets: assets,
            nativeCommands: RustNativeRegistry.commands, seedMetadata: fresh ? manifest : nil, legacyMounts: legacyMounts, governor: governor,
            mountChanges: { mounts, changes in
                let changed = RuntimeMountChange.hostChanges(changes, mounts: mounts)
                if !changed.isEmpty { recordRuntimeMountChanges(changed) }
            })
        return RustRuntimeKernel(configuration: configuration)
    }

    private func stageAssets(in directory: URL) throws -> URL {
        let fm = FileManager.default
        let assets = directory.appendingPathComponent("assets", isDirectory: true)
        if fm.fileExists(atPath: assets.path) { try fm.removeItem(at: assets) }
        try fm.createDirectory(at: assets, withIntermediateDirectories: true)
        guard let bundle = Bundle.main.url(forResource: "default_mount", withExtension: nil),
              let entries = fm.enumerator(at: bundle, includingPropertiesForKeys: [.isRegularFileKey]) else {
            throw RustRuntimeSession.Failure(message: "Bundled runtime tools are missing")
        }
        for case let file as URL in entries {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let relative = String(file.path.dropFirst(bundle.path.count + 1))
            let destination = assets.appendingPathComponent(relative)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: destination)
            let executable = ["bin/", "sbin/", "usr/bin/", "usr/sbin/", "usr/local/bin/", "usr/local/sbin/"].contains { relative.hasPrefix($0) }
            try fm.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: destination.path)
        }
        let dns = assets.appendingPathComponent("etc/resolv.conf")
        try fm.createDirectory(at: dns.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SenkoRuntimeDNS().write(to: dns, atomically: true, encoding: .utf8)
        return assets
    }

    func mounts(sessionID: String?) throws -> [RustRuntimeSession.Mount] {
        lock.lock(); defer { lock.unlock() }
        var mounts: [RustRuntimeSession.Mount] = [
            .init(source: AIChatViewModel.senkoMemoryPersistentDir, target: AIChatViewModel.senkoMemoryLinuxDir, readOnly: false, appOwned: true),
            .init(source: AIChatViewModel.senkoSkillsPersistentDir, target: AIChatViewModel.senkoSkillsLinuxDir, readOnly: false, appOwned: true),
            .init(source: AIChatViewModel.senkoSharedPersistentDir, target: AIChatViewModel.senkoSharedLinuxDir, readOnly: false, appOwned: true),
            .init(source: AIChatViewModel.senkoMcpServersPersistentDir, target: AIChatViewModel.senkoMcpServersLinuxDir, readOnly: false, appOwned: true),
        ]
        if let sessionID {
            guard !sessionID.isEmpty, sessionID.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else {
                throw RustRuntimeSession.Failure(message: "Invalid chat session identifier")
            }
            for bucket in ["attachments", "offloads", "workspace", "browser"] {
                mounts.append(.init(source: AIChatViewModel.senkoPersistentBase.appendingPathComponent(sessionID).appendingPathComponent(bucket),
                                    target: "/var/senko/\(bucket)", readOnly: false, appOwned: true))
            }
        }
        for mount in mounts { try FileManager.default.createDirectory(at: mount.source, withIntermediateDirectories: true) }
        mounts += extraMounts.values.sorted { $0.target < $1.target }
        return Self.readOnlyWhereNested(mounts.map { .init(source: $0.source.resolvingSymlinksInPath(), target: $0.target, readOnly: $0.readOnly, appOwned: $0.appOwned) })
    }

    /// Every writable mount whose folder holds a read-only mount's folder is
    /// made read-only, or the guest could write the read-only folder through
    /// it. A writable folder inside a read-only one stays writable: the user
    /// allowed writes to exactly that folder. Sources are resolved paths.
    static func readOnlyWhereNested(_ mounts: [RustRuntimeSession.Mount]) -> [RustRuntimeSession.Mount] {
        let locked = mounts.filter { $0.readOnly }.map { $0.source.standardizedFileURL.path }
        return mounts.map { mount in
            let folder = mount.source.standardizedFileURL.path
            let prefix = folder.hasSuffix("/") ? folder : folder + "/"
            // The same folder under two names counts too: read-only wins there as well.
            guard !mount.readOnly, locked.contains(where: { $0 == folder || $0.hasPrefix(prefix) }) else { return mount }
            return RustRuntimeSession.Mount(source: mount.source, target: mount.target, readOnly: true, appOwned: mount.appOwned)
        }
    }

    func setExternalMounts(_ mounts: [RustRuntimeSession.Mount]) {
        lock.lock(); defer { lock.unlock() }
        let next = Dictionary(mounts.map { ($0.target, $0) }, uniquingKeysWith: { _, last in last })
        let changed = next.count != extraMounts.count || next.contains { key, value in
            extraMounts[key]?.source != value.source || extraMounts[key]?.readOnly != value.readOnly
        }
        if changed { executor?.cancelAll(); stopTerminal(); stopAllKeptTerminals(); runtime?.cancelAll() }
        extraMounts = next
    }

    func withFiles<T>(sessionID: String? = nil, writing: Bool = false, _ body: (RustRuntimeFiles) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try boot()
        return try runtime!.withFiles(mounts: mounts(sessionID: sessionID), writing: writing, body)
    }

    /// Preview URLs contain immutable copies. They never become writable aliases
    /// to either the legacy source tree or a runtime checkout after it closes.
    func cachedReadFile(_ path: String, sessionID: String? = nil) throws -> URL {
        try withFiles(sessionID: sessionID) { files in
            let info = try files.stat(path)
            guard !info.isDirectory, info.size <= 512 << 20 else {
                throw RustRuntimeSession.Failure(message: "Preview requires a file smaller than 512 MiB")
            }
            let source = try files.path(path)
            let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("runtime-previews", isDirectory: true)
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let temporary = cache.appendingPathComponent(UUID().uuidString)
            guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
                throw RustRuntimeSession.Failure(message: "Could not create preview")
            }
            defer { try? FileManager.default.removeItem(at: temporary) }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: temporary)
            defer { try? output.close() }
            var digest = SHA256()
            var copied = 0
            while let chunk = try input.read(upToCount: 65536), !chunk.isEmpty {
                copied += chunk.count
                guard copied <= 512 << 20 else { throw RustRuntimeSession.Failure(message: "Preview exceeds size limit") }
                digest.update(data: chunk)
                try output.write(contentsOf: chunk)
            }
            try output.close()
            let ext = (path as NSString).pathExtension
                .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(16)
            let name = digest.finalize().map { String(format: "%02x", $0) }.joined() + (ext.isEmpty ? "" : "." + ext)
            let destination = cache.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.moveItem(at: temporary, to: destination) }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: destination.path)
            let entries = try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])
                .compactMap { url -> (URL, Int, Date)? in
                    guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
                    return (url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast)
                }.sorted { $0.2 < $1.2 }
            var total = entries.reduce(0) { $0 + $1.1 }
            for (url, size, _) in entries where total > 256 << 20 && url != destination {
                if (try? FileManager.default.removeItem(at: url)) != nil { total -= size }
            }
            return destination
        }
    }

    @discardableResult
    /// `confinement`: a Code project's shell (`CodeShellConfinement`). It gets the conversation's private scratch folder
    /// at `/tmp`, and the runtime confines the session's view.
    func execute(arguments: [String], environment: [String: String] = [:], input: Data? = nil,
                 sessionID: String? = nil, runID: String? = nil, fsContext: UInt64 = 0, backgroundCheck: Bool = false,
                 confinement: RustRuntimeSession.Confinement? = nil,
                 line: ((String, Bool) -> Void)? = nil, completion: @escaping (RustCommandExecutor.Result) -> Void) throws -> Int32 {
        lock.lock(); defer { lock.unlock() }
        try boot()
        try runtime!.refreshMounts()
        var env = stateLock.withLock { self.environment }.merging(environment) { _, new in new }
        env["TZ"] = Self.posixTimezone
        var sessionMounts = try mounts(sessionID: sessionID)
        if confinement != nil {
            // mounts(sessionID:) has checked the identifier; a confined shell always belongs to a conversation.
            guard let sessionID else { throw RustRuntimeSession.Failure(message: "A confined shell needs its conversation") }
            let scratch = CodeShellConfinement.scratchDirectory(sessionId: sessionID)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            sessionMounts.append(.init(source: scratch.resolvingSymlinksInPath(), target: CodeShellConfinement.scratch, readOnly: false))
        }
        let scope = RustNativeScope(sessionID: sessionID, runID: runID, fsContext: fsContext,
                                    backgroundCheck: backgroundCheck, mounts: sessionMounts, confinement: confinement)
        return try executor!.execute(arguments: arguments, environment: env, input: input, scope: scope, line: line, completion: completion)
    }
    @discardableResult
    func cancel(_ id: Int32) -> Bool { stateLock.withLock { executor }?.cancel(id) ?? false }
    var activeCommandCount: Int { stateLock.withLock { executor }?.activeCount ?? 0 }
    func checkpoint() throws { lock.lock(); let owner = runtime; lock.unlock(); try owner?.checkpoint() }

    func refreshDNS() {
        DispatchQueue.global(qos: .utility).async { [self] in
            do {
                guard isBooted else { return }
                try withFiles(writing: true) { files in
                    try SenkoRuntimeDNS().write(to: files.path("/etc/resolv.conf", writing: true), atomically: false, encoding: .utf8)
                }
            } catch { NSLog("Runtime DNS refresh failed: %@", error.localizedDescription) }
        }
    }

    @discardableResult
    func reset(keepUserData: Bool) throws -> URL? {
        lock.lock(); defer { lock.unlock() }
        if keepUserData { try boot() }
        NativeToolCatalog.registerAll()
        let previous = runtime
        let candidateDirectory = baseDirectory.appendingPathComponent("generation-\(UUID().uuidString.lowercased())")
        try FileManager.default.createDirectory(at: candidateDirectory, withIntermediateDirectories: true)
        var candidate: RustRuntimeKernel?
        do {
            stopTerminal()
            stopAllKeptTerminals()
            try previous?.quiesce()
            executor?.cancelAll()
            var backup: URL?
            if keepUserData {
                let destination = baseDirectory.appendingPathComponent("backups/\(UUID().uuidString)")
                try previous!.homeArchive(at: destination, restore: false)
                backup = destination
            }
            let source = candidateDirectory.appendingPathComponent("import")
            try RootfsManager.shared.extractFreshRuntime(to: source)
            let next = try makeRuntime(directory: candidateDirectory, source: source)
            candidate = next
            try next.boot()
            try next.quiesce()
            if let backup { try next.homeArchive(at: backup, restore: true) }
            try candidateDirectory.lastPathComponent.write(to: baseDirectory.appendingPathComponent("current"), atomically: true, encoding: .utf8)
            runtime = next
            stateLock.withLock { executor = RustCommandExecutor(kernel: next) }
            next.resumeAfterMaintenance()
            stateLock.withLock { ready = true }
            // A reset is a fresh environment: re-apply the active mirrors and let mirror
            // auto-detection run again, as after a first install.
            UserDefaults.standard.set(true, forKey: "rootfs.freshInstall")
            Task { @MainActor in
                MirrorSpeedTestViewModel.shared.applyAllActiveMirrors()
                MirrorSpeedTestViewModel.shared.autoDetectOnceIfNeeded()
            }
            // Keep the migration seed and previous generations available for recovery.
            return backup
        } catch {
            candidate?.cancelAll()
            previous?.resumeAfterMaintenance()
            throw error
        }
    }
    func restoreHome(from backup: URL) throws {
        lock.lock(); defer { lock.unlock() }
        try boot()
        stopTerminal()
        stopAllKeptTerminals()
        try runtime!.quiesce()
        defer { runtime!.resumeAfterMaintenance() }
        executor?.cancelAll()
        try runtime!.homeArchive(at: backup, restore: true)
    }

    func startTerminal(arguments: [String] = ["/bin/sh", "-l", "-i"], sessionID: String? = nil, request: UInt64? = nil) throws {
        let generation = request ?? prepareTerminal()
        lock.lock(); defer { lock.unlock() }
        try boot()
        terminalLock.lock(); let currentRequest = terminalGeneration == generation; let size = (columns, rows); terminalLock.unlock()
        guard currentRequest else { throw CancellationError() }
        let scope = RustNativeScope(sessionID: sessionID, mounts: try mounts(sessionID: sessionID))
        let env = Self.terminalEnvironment(stateLock.withLock { environment }, sessionID: sessionID)
        let process = try runtime!.startProcess(arguments: arguments, environment: env, mounts: scope.mounts,
            terminal: size, handler: RustNativeRegistry.handler(scope: { scope }), output: { [weak self] stdout, stderr in
                guard let self else { return }
                self.terminalLock.lock(); let output = self.terminalGeneration == generation ? self.callback : nil; self.terminalLock.unlock()
                if !stdout.isEmpty { output?(stdout) }
                if !stderr.isEmpty { output?(stderr) }
            })
        terminalLock.lock()
        let current = terminalGeneration == generation
        if current { terminal = process }
        terminalLock.unlock()
        if !current { process.cancel() }
    }
    /// A terminal's environment: the runtime's, the terminal's own settings, and
    /// for a chat's terminal the chat's id (`SENKO_CHAT_SESSION_ID`), as the
    /// agent's commands get it (`ExecutionCoordinator.execute`), so programs
    /// that keep per-chat state find the same chat. A terminal outside a chat
    /// has none.
    static func terminalEnvironment(_ base: [String: String], sessionID: String?) -> [String: String] {
        var env = base.merging(["TERM": "xterm-256color", "PS1": "\\u@senko:\\w\\$ ", "TZ": posixTimezone]) { _, new in new }
        if let sessionID { env["SENKO_CHAT_SESSION_ID"] = sessionID } else { env.removeValue(forKey: "SENKO_CHAT_SESSION_ID") }
        return env
    }

    /// Reserve before asynchronous boot so an older view cannot replace a newer shell.
    @discardableResult func prepareTerminal() -> UInt64 {
        terminalLock.lock(); terminalGeneration &+= 1; let generation = terminalGeneration
        let old = terminal; terminal = nil; terminalLock.unlock()
        old?.cancel()
        return generation
    }
    func isTerminalRequestActive(_ request: UInt64) -> Bool {
        terminalLock.withLock { terminalGeneration == request }
    }
    func setTerminalOutput(_ output: ((Data) -> Void)?, request: UInt64) {
        terminalLock.lock(); defer { terminalLock.unlock() }
        if terminalGeneration == request { callback = output }
    }
    func stopTerminal(request: UInt64? = nil) {
        terminalLock.lock()
        if let request, terminalGeneration != request { terminalLock.unlock(); return }
        terminalGeneration &+= 1; let old = terminal; terminal = nil; callback = nil; terminalLock.unlock()
        old?.cancel()
    }
    func sendInput(_ data: Data) {
        terminalLock.lock(); let process = terminal; terminalLock.unlock()
        guard let process else { return }
        write(data, to: process, on: inputQueue)
    }
    private func write(_ data: Data, to process: RustRuntimeProcess, on queue: DispatchQueue) {
        queue.async {
            // A line is about to run: it must see the files as they are now. The editor, Files and the other apps change
            // the shared folders from outside the runtime, and a shell that has stayed open since would otherwise be
            // refused those files (a replaced file is "stale", a new one is missing).
            if data.contains(where: { $0 == 0x0D || $0 == 0x0A }) { self.importHostChanges() }
            var offset = 0
            while offset < data.count && process.isAlive {
                let bytes = data.subdata(in: offset..<min(data.count, offset + 65536))
                let count = process.write(bytes)
                offset += count
                if count == 0 { Thread.sleep(forTimeInterval: 0.002) }
            }
        }
    }
    /// Brings what changed in the shared folders outside the runtime into every running shell. Safe to call from any
    /// queue, and often: a walk that started less than a moment ago is not repeated.
    func importHostChanges() {
        guard isBooted else { return }
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastHostImport >= Self.hostImportGap else { return }
        try? runtime?.refreshMounts()
        lastHostImport = ProcessInfo.processInfo.systemUptime
    }
    func setTerminalSize(_ columns: Int32, rows: Int32) {
        terminalLock.lock()
        self.columns = UInt16(clamping: max(1, columns)); self.rows = UInt16(clamping: max(1, rows))
        let process = terminal; let size = (self.columns, self.rows)
        terminalLock.unlock()
        try? process?.resize(columns: size.0, rows: size.1)
    }
    // MARK: Code runs (Phase 4 Task 9)

    /// A command the person started from a Code project's Run tab, on a terminal of `columns` × `rows`. It is confined
    /// exactly as the project's shell is (`CodeShellConfinement`): it writes only the project (`projectRoot`, a guest
    /// path), its private `home` and its own scratch folder at `/tmp` (one per `runID`); `.git/config`, hooks, info and
    /// `objects/info` stay read-only; the chats' home and Senko's folders are hidden; no native host tool; network
    /// `external` (`RustRuntimeKernel.createProcess`, which also keeps only `CodeShellEnvironment.allowed` of
    /// `environment`). The runtime's own environment (`customEnvironment`) is never merged in: `environment` is all it
    /// gets beside the runtime defaults. The script starts in the project with HOME made (`ShellScope.codeProject`).
    /// Never the person's Terminal shells (`startTerminal`, `startKeptTerminal`), which are unconfined. Blocking (boot):
    /// call it off the main thread.
    func startCodeRun(runID: String, projectRoot: String, home: String, command: String, environment: [String: String],
                      columns: UInt16, rows: UInt16, output: @escaping (Data) -> Void,
                      onExit: @escaping (Int) -> Void) throws -> RustRuntimeProcess {
        // Only a project folder of Code's library (one name under it): the confinement's write root is never anything
        // wider.
        guard projectRoot.hasPrefix(CodeProject.guestLibrary),
              case let name = projectRoot.dropFirst(CodeProject.guestLibrary.count),
              !name.isEmpty, !name.contains("/"), name != ".", name != ".." else {
            throw RustRuntimeSession.Failure(message: "Invalid project folder")
        }
        lock.lock(); defer { lock.unlock() }
        try boot()
        try runtime!.refreshMounts()
        // mounts(sessionID:) checks the identifier's characters; no chat's buckets are bound (nil), the confinement hides
        // the rest of Senko's folders anyway.
        guard !runID.isEmpty, runID.utf8.allSatisfy({ (48...57).contains($0) || (97...122).contains($0) || $0 == 45 }) else {
            throw RustRuntimeSession.Failure(message: "Invalid run identifier")
        }
        var runMounts = try mounts(sessionID: nil)
        let scratch = CodeShellConfinement.scratchDirectory(sessionId: runID)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        runMounts.append(.init(source: scratch.resolvingSymlinksInPath(), target: CodeShellConfinement.scratch, readOnly: false))
        ShellScopeRegistry.markOwned(runID)
        var env = environment
        env["TERM"] = "xterm-256color"
        env["TZ"] = Self.posixTimezone
        let script = ShellScope.codeProject(guestRoot: projectRoot, home: home).startLine + "\n" + command + "\n"
        return try runtime!.startProcess(arguments: ["/bin/sh", "-c", script], environment: env, mounts: runMounts,
            confinement: CodeShellConfinement.confinement(projectRoot: projectRoot, home: home),
            terminal: (max(1, columns), max(1, rows)), handler: { _, _ in 127 }, output: { stdout, stderr in
                if !stdout.isEmpty { output(stdout) }
                if !stderr.isEmpty { output(stderr) }
            }, onExit: onExit)
    }

    // MARK: Kept terminals

    /// A shell that keeps running after its screen closes, so the person can
    /// come back to it. Several can run at once. Each ends when it exits, when
    /// it is stopped here, or when the environment is rebuilt or restored.
    /// `directory` (a path inside the environment) is where the shell starts; one that is gone starts as usual.
    func startKeptTerminal(id: String, directory: String? = nil, columns: UInt16, rows: UInt16,
                           output: @escaping (Data) -> Void, onExit: @escaping () -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        try boot()
        if terminalLock.withLock({ keptTerminals[id]?.isAlive == true }) { return }
        let scope = RustNativeScope(sessionID: nil, mounts: try mounts(sessionID: nil))
        let env = Self.terminalEnvironment(stateLock.withLock { environment }, sessionID: nil)
        let started = KeptTerminalStart()
        // The folder is an argument, never part of the script.
        let arguments = directory.map { ["/bin/sh", "-c", #"cd -- "$0" 2>/dev/null; exec /bin/sh -l -i"#, $0] } ?? ["/bin/sh", "-l", "-i"]
        let process = try runtime!.startProcess(arguments: arguments, environment: env, mounts: scope.mounts,
            terminal: (max(1, columns), max(1, rows)), handler: RustNativeRegistry.handler(scope: { scope }), output: { stdout, stderr in
                if !stdout.isEmpty { output(stdout) }
                if !stderr.isEmpty { output(stderr) }
            }, onExit: { [weak self] _ in
                guard let self else { return }
                // Only this shell's own entry: a newer shell may hold the id by now.
                self.terminalLock.lock()
                if let own = started.process, self.keptTerminals[id] === own { self.keptTerminals[id] = nil }
                self.terminalLock.unlock()
                onExit()
            })
        started.process = process
        terminalLock.lock(); let previous = keptTerminals[id]; keptTerminals[id] = process; terminalLock.unlock()
        previous?.cancel()
    }
    func isKeptTerminalAlive(id: String) -> Bool {
        terminalLock.withLock { keptTerminals[id]?.isAlive == true }
    }
    func sendInput(_ data: Data, toKeptTerminal id: String) {
        terminalLock.lock()
        let process = keptTerminals[id]
        let queue = keptInputQueues[id] ?? DispatchQueue(label: "senko.terminal.input.\(id)")
        keptInputQueues[id] = queue
        terminalLock.unlock()
        guard let process else { return }
        write(data, to: process, on: queue)
    }
    func setKeptTerminalSize(id: String, columns: Int32, rows: Int32) {
        guard let process = terminalLock.withLock({ keptTerminals[id] }) else { return }
        try? process.resize(columns: UInt16(clamping: max(1, columns)), rows: UInt16(clamping: max(1, rows)))
    }
    func stopKeptTerminal(id: String) {
        terminalLock.lock()
        let process = keptTerminals.removeValue(forKey: id); keptInputQueues[id] = nil
        terminalLock.unlock()
        process?.cancel()
    }
    func stopAllKeptTerminals() {
        terminalLock.lock()
        let all = Array(keptTerminals.values); keptTerminals.removeAll(); keptInputQueues.removeAll()
        terminalLock.unlock()
        all.forEach { $0.cancel() }
    }
    /// Lets a shell's exit handler recognise its own process.
    private final class KeptTerminalStart: @unchecked Sendable {
        private let lock = NSLock()
        private var value: RustRuntimeProcess?
        var process: RustRuntimeProcess? {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private static var posixTimezone: String {
        let offset = -TimeZone.current.secondsFromGMT()
        return String(format: "LCL%@%d:%02d", offset < 0 ? "-" : "+", abs(offset) / 3600, abs(offset % 3600) / 60)
    }
}

/// Guest paths: the Linux environment's app folders live under `root`.
enum GuestPaths {
    static let root = "/var/senko"
    /// The pre-rename root. The environment keeps it as a symlink to `root`, so skills,
    /// saved shortcuts and older chats that name it still work.
    private static let legacyRoot = "/var/minis"

    /// Map a legacy `/var/minis[/...]` path onto `root`; anything else is returned as is.
    static func normalize(_ path: String) -> String {
        guard path == legacyRoot || path.hasPrefix(legacyRoot + "/") else { return path }
        return root + path.dropFirst(legacyRoot.count)
    }
}
