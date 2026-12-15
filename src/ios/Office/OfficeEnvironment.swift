import Foundation

/// Where Senko Docs keeps documents and templates on this device.
enum OfficeEnvironment {
    /// `/var/senko/shared/Documents` in the agent's Linux view. It lives in the
    /// App Group, so the Files app shows it under On My iPhone → Senko → shared.
    static var documentsURL: URL {
        // UI tests pass `-officeDocumentsTestFolder <name>` to start from an empty folder.
        if let folder = UserDefaults.standard.string(forKey: "officeDocumentsTestFolder"), !folder.isEmpty {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(folder, isDirectory: true)
            seedTestFolder(url)
            return url
        }
        return AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("Documents", isDirectory: true)
    }

    static var store: DocumentStore { DocumentStore(root: documentsURL) }

    /// Where Documents keeps its choices (the Docs | Sheets tab). A UI test's folder gets its own
    /// suite, so one test's tab never carries into the next.
    static var preferences: UserDefaults {
        if let folder = UserDefaults.standard.string(forKey: "officeDocumentsTestFolder"), !folder.isEmpty,
           let suite = UserDefaults(suiteName: "office-test-\(folder)") {
            #if DEBUG
            removeOldTestSuites(keeping: "office-test-\(folder)")
            #endif
            return suite
        }
        return .standard
    }

    #if DEBUG
    /// UI tests: earlier runs' suites go, so their plists don't pile up in the simulator.
    private static var removedOldTestSuites = false
    private static func removeOldTestSuites(keeping current: String) {
        guard !removedOldTestSuites else { return }
        removedOldTestSuites = true
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Preferences")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix("office-test-") && name.hasSuffix(".plist") {
            let suite = String(name.dropLast(".plist".count))
            guard suite != current else { continue }
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
    #endif

    /// UI tests can also pass `-officeDocumentsTestSeed <path>`: that .docx (or spreadsheet; several
    /// paths are separated by `|`) is copied into the empty test folder once, so a test can open a fixture.
    private static func seedTestFolder(_ folder: URL) {
        #if DEBUG
        guard let seed = UserDefaults.standard.string(forKey: "officeDocumentsTestSeed"), !seed.isEmpty else { return }
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for path in seed.split(separator: "|") {
            let source = URL(fileURLWithPath: String(path))
            try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(source.lastPathComponent))
        }
        #endif
    }

    /// Starter templates bundled from src/shared/docs/templates, in picker order.
    static let templateNames = ["blank", "letter", "resume", "report"]

    static func template(_ name: String) throws -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: "docx", subdirectory: "templates") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }
}
