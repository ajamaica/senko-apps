import Foundation

/// Owns shared durable storage, migration and process lifetimes. The app must
/// stop legacy guest/host writers before boot. The original tree and SQLite
/// database remain untouched, including after a failed import or bootstrap.
final class RustRuntimeKernel: @unchecked Sendable {
    struct Configuration {
        let source: URL
        let legacyDatabase: URL?
        let directory: URL
        /// Trusted staged app overlay, including the current resolv.conf.
        let assets: URL
        var nativeCommands: [RustRuntimeSession.NativeCommand] = []
        /// Fresh app seeds carry metadata directly; existing installs export SQLite.
        var seedMetadata: URL? = nil
        var legacyMounts: [String] = []
        var governor: RuntimeCPUGovernor? = nil
        /// Told what changed in a session's or file view's mounted folders, with its mounts, on the worker that
        /// ran it (`RustRuntimeSession.mountChanges`).
        var mountChanges: (([RustRuntimeSession.Mount], [RustRuntimeSession.MountChange]) -> Void)? = nil
    }
    private final class Owner {
        let session: RustRuntimeSession
        var process: RustRuntimeProcess?
        var closeFailed = false
        init(_ session: RustRuntimeSession) { self.session = session }
    }
    private let configuration: Configuration
    private let bootLock = NSLock()
    private let lifecycle = NSLock()
    private var accepting = true
    private let lock = NSLock()
    private var booted = false
    private var owners: [ObjectIdentifier: Owner] = [:]
    private var failedFiles: [ObjectIdentifier: RustRuntimeFiles] = [:]
    private var metadata: URL?
    private var storage: URL { configuration.directory.appendingPathComponent("store", isDirectory: true) }
    private var nativeDirectory: URL { configuration.directory.appendingPathComponent("native", isDirectory: true) }

    init(configuration: Configuration) {
        self.configuration = configuration
        metadata = configuration.seedMetadata
    }
    var isBooted: Bool { lock.lock(); defer { lock.unlock() }; return booted }

    /// Blocking, worker-only setup. Existing invalid stores fail closed; they
    /// are never replaced by reimporting the old installation.
    func boot() throws {
        bootLock.lock(); defer { bootLock.unlock() }
        if isBooted { return }
        try retryFailedCloses()
        try FileManager.default.createDirectory(at: nativeDirectory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: storage.appendingPathComponent("rootfs.bin").path),
           let database = configuration.legacyDatabase {
            let manifest = configuration.directory.appendingPathComponent("legacy-metadata.json")
            try RustRuntimeLegacyImport.export(database: database, to: manifest, mounts: configuration.legacyMounts)
            metadata = manifest
        }
        let mountMarker = configuration.directory.appendingPathComponent("legacy-mounts-prepared")
        let prepareMounts = configuration.legacyDatabase != nil && !FileManager.default.fileExists(atPath: mountMarker.path)
        // Some old app-created host mount links have no iSH fakefs metadata row.
        // Import preserves them as guest symlinks. Remove only declared mount
        // links in the new store, never their targets or the original data tree.
        let mountSetup = prepareMounts ? configuration.legacyMounts.map { path in
            let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            return "if [ -L \(quoted) ]; then rm -f -- \(quoted); fi; "
        }.joined() : ""
        let capture = BootstrapOutput()
        let process = try createProcess(
            arguments: ["/bin/sh", "-c", "set -e; " + mountSetup + Self.bootstrap], environment: Self.defaultEnvironment,
            mounts: [.init(source: configuration.assets, target: "/run/senko-assets")],
            renewableBudget: true, handler: { _, _ in 127 }, output: capture.append
        )
        guard let status = process.wait(timeout: 120) else {
            process.cancel()
            _ = process.wait(timeout: 2)
            throw RustRuntimeSession.Failure(message: "Rust runtime setup timed out; original files were retained")
        }
        guard status == 0 else {
            throw RustRuntimeSession.Failure(message: "Rust runtime setup failed (\(status)): \(capture.text)")
        }
        if prepareMounts { try Data("1\n".utf8).write(to: mountMarker, options: .atomic) }
        lock.lock(); booted = true; lock.unlock()
    }

    func startProcess(
        arguments: [String], environment: [String: String] = [:], mounts: [RustRuntimeSession.Mount] = [],
        confinement: RustRuntimeSession.Confinement? = nil,
        terminal: (columns: UInt16, rows: UInt16)? = nil, renewableBudget: Bool = true,
        input: Data? = nil,
        handler: @escaping RustRuntimeProcess.NativeHandler,
        output: @escaping (Data, Data) -> Void,
        onMountChanges: @escaping ([RustRuntimeSession.MountChange]) -> Void = { _ in },
        onExit: @escaping (Int) -> Void = { _ in }
    ) throws -> RustRuntimeProcess {
        lifecycle.lock(); defer { lifecycle.unlock() }
        guard accepting else { throw RustRuntimeSession.Failure(message: "Runtime maintenance is in progress") }
        guard isBooted else { throw RustRuntimeSession.Failure(message: "Rust runtime must be booted before starting a process") }
        try retryFailedCloses()
        return try createProcess(
            arguments: arguments, environment: Self.defaultEnvironment.merging(environment) { _, new in new },
            mounts: mounts, confinement: confinement, terminal: terminal, renewableBudget: renewableBudget,
            input: input, handler: handler, output: output, onMountChanges: onMountChanges, onExit: onExit
        )
    }

    /// Recover older installs that kept real directories at global mount
    /// points. Copy from the imported guest view before those paths are hidden
    /// by mounts. Existing canonical files win; the source is never removed.
    func migrateLegacyDirectories(_ destinations: [RustRuntimeSession.Mount]) throws {
        for (index, destination) in destinations.enumerated() {
            let target = "/run/senko-migrate-\(index)"
            func quote(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            let source = quote(destination.target)
            let capture = BootstrapOutput()
            let process = try startProcess(
                arguments: ["/bin/sh", "-c", Self.mergeLegacyDirectories + "; if [ -d \(source) ]; then merge_legacy \(source) \(quote(target)); fi"],
                mounts: [.init(source: destination.source, target: target, readOnly: false)],
                handler: { _, _ in 127 }, output: capture.append)
            guard let status = process.wait(timeout: 120) else {
                process.cancel()
                _ = process.wait(timeout: 2)
                throw RustRuntimeSession.Failure(message: "Legacy shared-file recovery timed out; sources retained")
            }
            guard status == 0 else {
                throw RustRuntimeSession.Failure(message: "Legacy shared-file recovery failed: \(capture.text)")
            }
        }
    }

    // BusyBox cp -n skips an entire directory if its destination exists.
    // Walk existing directories explicitly and use no-clobber only for leaves.
    private static let mergeLegacyDirectories = """
    set -e
    merge_legacy() {
        local file destination
        for file in "$1"/* "$1"/.[!.]* "$1"/..?*; do
            [ -e "$file" ] || [ -L "$file" ] || continue
            destination="$2/${file##*/}"
            if [ -d "$file" ] && [ ! -L "$file" ]; then
                if [ ! -e "$destination" ] && [ ! -L "$destination" ]; then mkdir -p -- "$destination"; fi
                if [ -d "$destination" ] && [ ! -L "$destination" ]; then merge_legacy "$file" "$destination"; fi
            else
                cp -an -- "$file" "$destination"
            fi
        done
    }
    """

    /// File tools run without a guest process and share the session's mount view.
    /// The closure must finish using checkout URLs before returning.
    func withFiles<T>(mounts: [RustRuntimeSession.Mount] = [], writing: Bool = false,
                      _ body: (RustRuntimeFiles) throws -> T) throws -> T {
        lifecycle.lock(); defer { lifecycle.unlock() }
        guard accepting else { throw RustRuntimeSession.Failure(message: "Runtime maintenance is in progress") }
        guard isBooted else { throw RustRuntimeSession.Failure(message: "Rust runtime is not booted") }
        try retryFailedCloses()
        let files = try RustRuntimeFiles(rootfs: configuration.source, storage: storage,
            nativeDirectory: nativeDirectory, legacyMetadata: metadata, mounts: mounts)
        func close() throws {
            do { try files.close() }
            catch {
                lock.lock(); failedFiles[ObjectIdentifier(files)] = files; lock.unlock()
                throw error
            }
        }
        let result = Result<T, Error> {
            let result = try body(files)
            if writing { try files.commit() }
            return result
        }
        // A view changes folders too (a write through a host path, a rename, a removal), whether its body threw or not.
        if let report = configuration.mountChanges, !mounts.isEmpty, let changes = try? files.changes(), !changes.isEmpty {
            report(mounts, changes)
        }
        try close()
        return try result.get()
    }

    private func createProcess(
        arguments: [String], environment: [String: String], mounts: [RustRuntimeSession.Mount],
        confinement: RustRuntimeSession.Confinement? = nil,
        terminal: (columns: UInt16, rows: UInt16)? = nil, renewableBudget: Bool,
        input: Data? = nil,
        handler: @escaping RustRuntimeProcess.NativeHandler,
        output: @escaping (Data, Data) -> Void,
        onMountChanges: @escaping ([RustRuntimeSession.MountChange]) -> Void = { _ in },
        onExit: @escaping (Int) -> Void = { _ in }
    ) throws -> RustRuntimeProcess {
        // A Code project's shell gets only the allowlisted variables, whatever was merged before (defaults, the person's,
        // Senko's managed ones): no credential of any kind (`CodeShellEnvironment.allowed`).
        let environment = confinement == nil ? environment : CodeShellEnvironment.allowed(environment)
        // A confined session (a Code project's shell) has no native host command at all, and no staging folder for one:
        // `NativeToolGate` refuses them by session as well, but this doesn't hang on finding the session.
        let confined = confinement != nil
        let session = try RustRuntimeSession(
            rootfs: configuration.source, arguments: arguments,
            environment: environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" },
            terminal: terminal, storage: storage, legacyMetadata: metadata, mounts: mounts,
            nativeCommands: confined ? [] : configuration.nativeCommands, nativeDirectory: confined ? nil : nativeDirectory,
            // A confined session (a Code project's shell) also can't reach the device's own servers.
            createMountTargets: true, network: confinement == nil ? .host : .external, confinement: confinement
        )
        let key = ObjectIdentifier(session)
        let owner = Owner(session)
        lock.lock(); owners[key] = owner; lock.unlock()
        let process = RustRuntimeProcess(
            runtime: session, renewableBudget: renewableBudget, governor: configuration.governor,
            input: input,
            handler: { request, job in
                // Never reached with no native commands; a confined session refuses here too.
                if confined {
                    try job.writeOutput(Data("unavailable: host tools are off in a Code project's shell.\n".utf8), descriptor: 2)
                    return UInt8(NativeTool.Exit.notAvailable)
                }
                return try handler(request, job)
            },
            output: output,
            onMountChanges: { [configuration] changes in
                configuration.mountChanges?(mounts, changes)
                onMountChanges(changes)
            },
            onExit: onExit,
            closeFailure: { [self] _, error in
                lock.lock(); owner.closeFailed = true; lock.unlock()
                NSLog("Rust runtime save failed; session retained for retry: %@", error.localizedDescription)
            },
            onClosed: { [self] _ in
                lock.lock(); owner.process = nil; owners.removeValue(forKey: key); lock.unlock()
            }
        )
        lock.lock(); if owners[key] != nil { owner.process = process }; lock.unlock()
        return process
    }

    func checkpoint() throws {
        lock.lock(); let active = Array(owners.values); lock.unlock()
        for owner in active {
            do { try owner.session.checkpoint() }
            catch {
                lock.lock(); let retained = owners[ObjectIdentifier(owner.session)] != nil; lock.unlock()
                if retained { throw error }
            }
        }
        try retryFailedCloses()
    }
    func refreshMounts() throws {
        lock.lock(); let active = owners.values.filter { !$0.closeFailed }; lock.unlock()
        for owner in active {
            do { try owner.session.refreshMounts() }
            catch {
                lock.lock(); let retained = owners[ObjectIdentifier(owner.session)] != nil; lock.unlock()
                if retained { throw error }
            }
        }
    }
    func cancelAll() {
        lock.lock(); let active = owners.values.map { ($0.session, $0.process) }; lock.unlock()
        for (session, process) in active { session.cancel(); process?.cancel() }
    }
    func retryFailedCloses() throws {
        lock.lock()
        let failed = owners.values.filter { $0.closeFailed }
        let fileViews = Array(failedFiles.values)
        lock.unlock()
        for files in fileViews {
            try files.close()
            lock.lock(); failedFiles.removeValue(forKey: ObjectIdentifier(files)); lock.unlock()
        }
        for owner in failed {
            try owner.session.close()
            lock.lock(); owner.process = nil; owners.removeValue(forKey: ObjectIdentifier(owner.session)); lock.unlock()
        }
    }

    /// Wait for file callbacks and stop all guest writers before changing generations.
    /// The caller resumes the original kernel if maintenance fails.
    func quiesce() throws {
        lifecycle.lock(); defer { lifecycle.unlock() }
        accepting = false
        lock.lock(); let active = Array(owners.values); lock.unlock()
        for owner in active { owner.session.cancel(); owner.process?.cancel() }
        let deadline = Date(timeIntervalSinceNow: 30)
        for owner in active {
            if let process = owner.process, process.wait(timeout: max(0, deadline.timeIntervalSinceNow)) == nil {
                throw RustRuntimeSession.Failure(message: "Runtime did not stop; original store retained")
            }
        }
        try retryFailedCloses()
        lock.lock(); let stopped = owners.isEmpty; lock.unlock()
        guard stopped else { throw RustRuntimeSession.Failure(message: "Runtime still has active owners") }
    }

    func resumeAfterMaintenance() {
        lifecycle.lock(); accepting = true; lifecycle.unlock()
    }

    /// Guest tar preserves links and permissions without exporting host symlinks.
    /// Call only after quiesce; restoration mounts the backup read-only.
    func homeArchive(at backup: URL, restore: Bool) throws {
        lifecycle.lock(); defer { lifecycle.unlock() }
        guard !accepting else { throw RustRuntimeSession.Failure(message: "Stop guest writers before archiving home") }
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        let command = restore ? "tar -xpf /run/senko-backup/root.tar -C /" : "tar -cpf /run/senko-backup/root.tar -C / root"
        let capture = BootstrapOutput()
        let process = try createProcess(arguments: ["/bin/sh", "-c", command], environment: Self.defaultEnvironment,
            mounts: [.init(source: backup, target: "/run/senko-backup", readOnly: restore)],
            renewableBudget: true, handler: { _, _ in 127 }, output: capture.append)
        process.endInput()
        guard let status = process.wait(timeout: 120) else {
            process.cancel()
            _ = process.wait(timeout: 2)
            throw RustRuntimeSession.Failure(message: "Home archive timed out; original store retained")
        }
        guard status == 0 else {
            throw RustRuntimeSession.Failure(message: "Home archive failed (\(status)): \(capture.text)")
        }
    }

    private final class BootstrapOutput {
        private let lock = NSLock()
        private var bytes = Data()
        func append(_ stdout: Data, _ stderr: Data) {
            lock.lock(); defer { lock.unlock() }
            for data in [stdout, stderr] { bytes.append(data.prefix(max(0, 1_000_000 - bytes.count))) }
        }
        var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: bytes, as: UTF8.self) }
    }
    static let defaultEnvironment = [
        "PATH": "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/bin",
        "HOME": "/root", "ENV": "/etc/profile", "LANG": "C.UTF-8", "CHARSET": "UTF-8",
        "BROWSER": "/usr/local/bin/senko-open", "NO_COLOR": "1", "PYTHONDONTWRITEBYTECODE": "1",
        "GOMAXPROCS": "2", "NODE_COMPILE_CACHE": "/root/.cache/node-compile", "TERM": "dumb", "PS1": "",
    ]
    static let bootstrap =
        "set -e; mkdir -p /root /tmp /opt/bin /var/senko; " +
        // /var/senko replaced /var/minis: carry over an older environment once, then keep
        // /var/minis as an alias so existing skills, shortcuts and chats still resolve.
        "if [ -d /var/minis ] && [ ! -L /var/minis ]; then /bin/busybox cp -a /var/minis/. /var/senko/; rm -rf /var/minis; fi; " +
        "ln -sfn /var/senko /var/minis; " +
        "mkdir -p /var/senko/attachments /var/senko/offloads /var/senko/workspace /var/senko/browser /var/senko/memory " +
        "/var/senko/skills /var/senko/shared /var/senko/mcp-servers /var/senko/mounts; " +
        "/bin/busybox cp -R /run/senko-assets/. /; " +
        "rm -f /usr/lib/python3*/EXTERNALLY-MANAGED; " +
        // The senko-* commands became senko-*; drop the old scripts and native stubs.
        "for name in browser-use config debug hangtest model-use sessions-cli wait mcp-cli open; do rm -f /usr/local/bin/minis-$name; done; " +
        "rm -f /etc/profile.d/minis.sh; " +
        "if test -d /usr/local/lib/minis-mcp-cli && test ! -L /usr/local/lib/minis-mcp-cli; then chmod -R u+w /usr/local/lib/minis-mcp-cli; rm -rf /usr/local/lib/minis-mcp-cli; fi; " +
        "if test -d /usr/local/lib/senko-mcp-cli; then chmod -R a-w /usr/local/lib/senko-mcp-cli; fi; sync"
}
