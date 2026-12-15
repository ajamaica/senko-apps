//
//  RootfsManager.swift
//  SenkoApp
//
//  Manages Alpine Linux rootfs installation and paths
//

import Foundation

class RootfsManager {
    static let shared = RootfsManager()
    private let logger = AppLogger(category: "RootfsManager")

    private init() {}

    var rootfsPath: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("alpine-rootfs")
    }

    /// Read-only source for the one-time legacy migration.
    var legacyDataPath: URL {
        return rootfsPath.appendingPathComponent("data")
    }

    var storagePath: URL {
        ((try? SandboxKernel.shared.activeDirectory()) ?? SandboxKernel.shared.baseDirectory).appendingPathComponent("store")
    }

    /// The guest architecture this build's seed is made for. The legacy folder's `.arch` file must say the same.
    private let expectedArch = "aarch64"

    private var archTagPath: URL { rootfsPath.appendingPathComponent(".arch") }

    /// The tag file's text with surrounding whitespace removed. Throws when the file cannot be read as UTF-8.
    private func readArchTag() throws -> String {
        try String(contentsOf: archTagPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether the legacy folder holds a system for this build: a `data` entry and a matching tag.
    /// Looked up on disk every time.
    var isInstalled: Bool {
        guard FileManager.default.fileExists(atPath: legacyDataPath.path) else { return false }
        return (try? readArchTag()) == expectedArch
    }

    /// Why the legacy folder does not count as installed, for the error text. Reads only.
    private func validationDiagnostic() -> String {
        let files = FileManager.default
        guard files.fileExists(atPath: legacyDataPath.path) else { return "data-dir-missing" }
        guard files.fileExists(atPath: archTagPath.path) else { return "arch-file-missing" }
        let tag: String
        do {
            tag = try readArchTag()
        } catch {
            // The code only: the system's text names the tag file's full path.
            return "arch-file-unreadable(\((error as NSError).domain) \((error as NSError).code))"
        }
        if tag.isEmpty { return "arch-file-empty" }
        if tag != expectedArch { return "arch-mismatch(found=\(tag) want=\(expectedArch))" }
        return "ok(\(tag))"
    }

    /// Unpacks the bundled seed into the legacy folder when nothing is there yet. A folder that is
    /// there but cannot be validated is left alone: replacing it is the user's decision (reset).
    func installIfNeeded() throws {
        if FileManager.default.fileExists(atPath: rootfsPath.path), !isInstalled {
            let text = "The existing environment data could not be validated (\(validationDiagnostic())). "
                + "It was kept as it is; only an explicit reset installs a fresh system."
            throw NSError(domain: "RootfsManager", code: 3, userInfo: [NSLocalizedDescriptionKey: text])
        }
        if isInstalled {
            logger.info("Environment already installed (\(expectedArch))")
            return
        }
        guard let archive = Bundle.main.url(forResource: "alpine-rootfs", withExtension: "zip") else {
            throw NSError(domain: "RootfsManager", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "The app bundle has no alpine-rootfs.zip to install from."])
        }
        logger.info("Installing the environment from the bundled seed")
        try RuntimeSeed.extract(archive, to: rootfsPath)
        UserDefaults.standard.set(true, forKey: "rootfs.freshInstall")
        logger.info("Environment installed (\(expectedArch))")
    }

    /// Extract a trusted bundled seed into a new directory; never overwrite an installation.
    func extractFreshRuntime(to destination: URL) throws {
        guard !FileManager.default.fileExists(atPath: destination.path),
              let archive = Bundle.main.url(forResource: "alpine-rootfs", withExtension: "zip") else {
            throw NSError(domain: "RootfsManager", code: 4, userInfo: [NSLocalizedDescriptionKey: "Fresh runtime seed unavailable or destination already exists"])
        }
        try RuntimeSeed.extract(archive, to: destination)
        // A seed built before the Rust runtime carries iSH meta.db instead; importing it
        // fails with a confusing schema error, so name the actual problem.
        guard FileManager.default.fileExists(atPath: destination.appendingPathComponent("metadata.json").path) else {
            try? FileManager.default.removeItem(at: destination)
            throw NSError(domain: "RootfsManager", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "The bundled Linux seed is outdated. Rebuild it with deps/prepare_alpine_rootfs.sh."])
        }
    }

    /// Activate a fresh Rust generation, retaining the old source and store.
    @discardableResult
    func reset(keepUserData: Bool = false) throws -> URL? {
        try SandboxKernel.shared.reset(keepUserData: keepUserData)
    }

    func restoreUserData(from backupURL: URL) throws {
        try SandboxKernel.shared.restoreHome(from: backupURL)
    }

    /// Everything the Linux environment holds on disk: the runtime (every generation,
    /// reset backups and the import seed) plus the retained iSH folder.
    func getRootfsSize() throws -> Int64 {
        Self.diskSize(at: SandboxKernel.shared.baseDirectory) + Self.diskSize(at: rootfsPath)
    }

    static func diskSize(at root: URL) -> Int64 {
        guard FileManager.default.fileExists(atPath: root.path) else { return 0 }
        var totalSize: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey])
        while let fileURL = enumerator?.nextObject() as? URL {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
               values.isSymbolicLink != true, let size = values.fileSize {
                totalSize += Int64(size)
            }
        }
        return totalSize
    }

}
