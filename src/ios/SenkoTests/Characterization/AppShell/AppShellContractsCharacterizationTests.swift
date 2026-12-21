#if !targetEnvironment(macCatalyst)
import FileProvider
#endif
import UIKit
import UserNotifications
import XCTest
@testable import Senko

/// Black-box pins for the app shell (AS spec §1, §2, §6, §10): notification
/// names, the in-app language override, what launch leaves behind in the test
/// host, the mounted-folders file format and the shared-container constants.
@MainActor
final class AppShellContractsCharacterizationTests: XCTestCase {

    // MARK: Notification names (§1.3)

    func testNotificationNameRawValues() {
        let names: [(Notification.Name, String)] = [
            (.newChatRequested, "newChatRequested"),
            (.sessionDidCreate, "sessionDidCreate"),
            (.sessionDidUpdate, "sessionDidUpdate"),
            (.sessionAgentLoopDidEnd, "sessionAgentLoopDidEnd"),
            (.moveInputToSession, "moveInputToSession"),
            (.sessionModelBindingChanged, "sessionModelBindingChanged"),
            (.dismissAllImmersivePresentations, "dismissAllImmersivePresentations"),
            (.openSessionFromIntent, "openSessionFromIntent"),
            (.memoryFilesDidChange, "com.usesenko.app.memoryFilesDidChange"),
        ]
        for (name, raw) in names { XCTAssertEqual(name.rawValue, raw) }
    }

    // MARK: Language override (§1.2)

    func testLanguageOverrideRedirectsMainBundleAndMirrors() {
        let saved = UserDefaults.standard.object(forKey: "AppleLanguages")
        let savedCode = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        defer {
            Bundle.setLanguage(savedCode.isEmpty ? nil : savedCode)
            if let saved { UserDefaults.standard.set(saved, forKey: "AppleLanguages") }
        }

        Bundle.setLanguage("es")
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "AppleLanguages"), ["es"])
        XCTAssertEqual(SharedLanguage.storedCode(), "es")
        XCTAssertEqual(Bundle.main.languageBundle?.bundleURL.lastPathComponent, "es.lproj")
        XCTAssertEqual(Bundle.main.localizedString(forKey: "Open Senko", value: nil, table: nil), "Abrir Senko")
        XCTAssertEqual(Bundle(for: Self.self).localizedString(forKey: "Open Senko", value: "x", table: nil), "x",
                       "other bundles are not redirected")

        for cleared in [nil, "", "xx-NOPE"] as [String?] {
            Bundle.setLanguage("es")
            Bundle.setLanguage(cleared)
            XCTAssertNil(Bundle.main.languageBundle, "\(cleared ?? "nil")")
            XCTAssertNil(UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["AppleLanguages"],
                         "AppleLanguages removed from the app's domain")
            XCTAssertNil(SharedLanguage.storedCode())
        }
    }

    // MARK: Launch effects visible from the test host (§1.1, §1.5, §1.7, §2)

    func testLaunchRegisteredDefaultsAndDelegates() {
        XCTAssertLessThanOrEqual(SenkoApp.processLaunchedAt, Date())
        // Registered default: absent from the app's own domain still reads true.
        let explicit = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier!)?["autoGroupingEnabled"]
        if explicit == nil {
            XCTAssertTrue(UserDefaults.standard.bool(forKey: "autoGroupingEnabled"))
        }
        XCTAssertTrue(UNUserNotificationCenter.current().delegate === ShortcutNotificationDelegate.shared,
                      "notification delegate installed during launch")
        XCTAssertEqual(AppAppearance.defaultsKey, "appearanceMode")
    }

    func testFileProviderDomainAndAppGroupFoldersAfterLaunch() async throws {
        let root = AIChatViewModel.senkoAppGroupRoot
        #if !targetEnvironment(macCatalyst)
        // Root appear runs the FileProvider registration asynchronously; give it a moment.
        var domains: [NSFileProviderDomain] = []
        for _ in 0..<50 {
            domains = (try? await NSFileProviderManager.domains()) ?? []
            if domains.contains(where: { $0.identifier.rawValue == "com.usesenko.app.files" }) { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        let domain = try XCTUnwrap(domains.first { $0.identifier.rawValue == "com.usesenko.app.files" })
        XCTAssertEqual(domain.displayName, "Senko")
        #else
        for _ in 0..<50 {
            if UserDefaults.standard.integer(forKey: "fileProviderResetGeneration") == 3 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #endif
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "fileProviderResetGeneration"), 3)
        for name in ["memory", "skills", "shared"] {
            var isDir: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path, isDirectory: &isDir) && isDir.boolValue, name)
        }
    }

    // MARK: Mounted folders file (§6.1)

    func testMountedFoldersFileFormat() throws {
        XCTAssertEqual(MountedFoldersManager.maxMountCount, 10)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("char-mounts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let picked = dir.appendingPathComponent("Picked", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        let store = dir.appendingPathComponent("mounted-folders.json")
        let manager = MountedFoldersManager(
            storeURL: store, scopeStart: { _ in true }, scopeStop: { _ in },
            bookmark: { _ in Data([1, 2, 3]) }, probe: { _ in false }, snapshot: { _ in }, mention: {})
        let entry = try manager.add(pickedURL: picked, customName: "Notes", userAllowWrite: false)
        manager.pushExternalMountSnapshot()

        let array = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: store)) as? [[String: Any]])
        XCTAssertEqual(array.count, 1)
        let obj = array[0]
        XCTAssertEqual(obj.keys.sorted(), ["bookmark", "createdAt", "id", "isWritable", "name",
                                           "sourceDisplayName", "userAllowWrite"])
        XCTAssertEqual(obj["id"] as? String, entry.id.uuidString)
        XCTAssertEqual(obj["name"] as? String, "Notes")
        XCTAssertEqual(obj["sourceDisplayName"] as? String, "Picked")
        XCTAssertEqual(obj["bookmark"] as? String, "AQID", "bookmark as base64")
        XCTAssertNotNil(obj["createdAt"] as? Double, "seconds since 2001")
        XCTAssertEqual(obj["isWritable"] as? Bool, false)
        XCTAssertEqual(obj["userAllowWrite"] as? Bool, false)

        // The default location under the App Group config root.
        XCTAssertEqual(AIChatViewModel.senkoConfigRoot.lastPathComponent, "SenkoConfig")
    }

    func testSourceDisplayNames() {
        let cases: [(String, String)] = [
            ("/private/var/mobile/Library/Mobile Documents/iCloud~md~obsidian/Documents", "obsidian › Documents"),
            ("/private/var/mobile/Library/Mobile Documents/iCloud~md~obsidian/Documents/Vault/Daily", "obsidian › Documents › Vault › Daily"),
            ("/private/var/mobile/Library/Mobile Documents/iCloud~com~nssurge~inc", "inc"),
            ("/var/mobile/Containers/Shared/AppGroup/X/File Provider Storage/Work", "Work"),
        ]
        for (path, name) in cases {
            XCTAssertEqual(MountedFoldersManager.humanReadableSourceName(for: URL(fileURLWithPath: path)), name, path)
        }
        XCTAssertTrue(MountedFolderEntry.isValidMountName(" a "))
        XCTAssertFalse(MountedFolderEntry.isValidMountName(" .. "))
    }

    // MARK: Shared container (§10.2)

    func testSharedContainerConstants() {
        XCTAssertEqual(SharedContainerStore.appGroupID, "group.com.usesenko.app")
        XCTAssertEqual(SharedContainerStore.openAppFallbackNotificationID, "share-open-fallback")
        XCTAssertEqual(SharedContainerStore.notificationRouteKey, "senkoRoute")
        XCTAssertEqual(SharedContainerStore.shareRoute, "share")
        XCTAssertEqual(SharedContainerStore.inlineTextLimit, 1000)
        let dir = SharedContainerStore.sharedFileDirectory
        XCTAssertEqual(dir?.lastPathComponent, "ShareExtension")
        XCTAssertEqual(dir?.deletingLastPathComponent().standardizedFileURL.path,
                       SenkoPaths.containerRoot.standardizedFileURL.path)
    }

    func testStagedAttachmentsKeepTheirNamesInTheTransferFolder() throws {
        let name = "char-\(UUID().uuidString.prefix(8))_report.pdf"
        let item = try XCTUnwrap(SharedContainerStore.stageAttachment(Data("pdf".utf8), fileName: name))
        let url = try XCTUnwrap(SharedContainerStore.sharedFileDirectory?.appendingPathComponent(name))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(item, PendingShare.Item(kind: .attachment, value: name))
        XCTAssertEqual(try Data(contentsOf: url), Data("pdf".utf8))

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("char-src-\(UUID().uuidString).txt")
        try Data("copy".utf8).write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let copied = "char-\(UUID().uuidString.prefix(8))_note.txt"
        XCTAssertEqual(SharedContainerStore.stageAttachment(copying: source, fileName: copied),
                       PendingShare.Item(kind: .attachment, value: copied))
        let copiedURL = try XCTUnwrap(SharedContainerStore.sharedFileDirectory?.appendingPathComponent(copied))
        defer { try? FileManager.default.removeItem(at: copiedURL) }
        XCTAssertEqual(try Data(contentsOf: copiedURL), Data("copy".utf8))
        XCTAssertNil(SharedContainerStore.stageAttachment(copying: source.appendingPathExtension("missing"), fileName: "x"))
    }
}
