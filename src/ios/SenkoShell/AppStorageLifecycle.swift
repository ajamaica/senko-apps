import Foundation

@MainActor enum AppStorageLifecycle {
    private static let log = AppLogger(category: "App storage")

    static func migrateLegacyDirectories() {
        let manager = FileManager.default
        guard let library = manager.urls(for: .libraryDirectory, in: .userDomainMask).first else { return }
        let oldRoot = library.appendingPathComponent("SenkoChat", isDirectory: true)
        var transfers = ProviderRecoveryFiles.folders.map {
            (oldRoot.appendingPathComponent($0), AIChatViewModel.senkoAppGroupRoot.appendingPathComponent($0))
        }
        #if !targetEnvironment(macCatalyst)
        if let group = manager.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app") {
            transfers.append((group.appendingPathComponent("SenkoShared"), AIChatViewModel.senkoSharedPersistentDir))
        }
        #endif
        for (source, destination) in transfers {
            guard source.resolvingSymlinksInPath() != destination.resolvingSymlinksInPath(),
                  manager.fileExists(atPath: source.path) else { continue }
            do {
                try manager.createDirectory(at: destination, withIntermediateDirectories: true)
                for item in try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
                    let target = destination.appendingPathComponent(item.lastPathComponent)
                    guard !manager.fileExists(atPath: target.path) else { continue }
                    do { try manager.moveItem(at: item, to: target) }
                    catch { log.warning("Legacy file migration deferred: \(error.localizedDescription)") }
                }
                if try manager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).isEmpty {
                    try manager.removeItem(at: source)
                }
            } catch { log.warning("Legacy folder migration deferred: \(error.localizedDescription)") }
        }
    }

    static func recordBuildForFileProvider() {
        let manager = FileManager.default
        let format = ISO8601DateFormatter()
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let modified = Bundle.main.executableURL.flatMap { try? manager.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
        let stamp = "\(version)(\(build)) exec=\(modified.map(format.string(from:)) ?? "unknown")"
        let key = "fpTraceLastSeenBundleStamp"
        guard UserDefaults.standard.string(forKey: key) != stamp else { return }
        let directory = AIChatViewModel.senkoConfigRoot
        let trace = directory.appendingPathComponent("fp-sync-trace.log")
        let line = Data("[\(format.string(from: Date()))] app updated: \(stamp)\n".utf8)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            if manager.fileExists(atPath: trace.path) {
                let file = try FileHandle(forWritingTo: trace)
                defer { try? file.close() }
                try file.seekToEnd()
                try file.write(contentsOf: line)
            } else {
                try line.write(to: trace, options: .atomic)
            }
            UserDefaults.standard.set(stamp, forKey: key)
        } catch { log.warning("FileProvider update trace will retry: \(error.localizedDescription)") }
    }

    static func logContainerPaths() {
        log.info("Provider files: \(AIChatViewModel.senkoAppGroupRoot.path)")
        log.info("Provider configuration: \(AIChatViewModel.senkoConfigRoot.path)")
    }
}
