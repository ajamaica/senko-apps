import XCTest
@testable import Senko

/// Snapshot of the Info.plist values that are contracts (AS spec §11, §12.1):
/// URL schemes, UTIs and document roles, alternate icon names, background
/// modes and task ids, plus the usage-description keys in every locale.
/// Read from the built app bundle, i.e. after build-setting expansion.
final class InfoPlistContractTests: XCTestCase {
    private var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    func testBundleIdentityAndScenes() {
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.usesenko.app")
        let scenes = info["UIApplicationSceneManifest"] as? [String: Any]
        XCTAssertEqual(scenes?["UIApplicationSupportsMultipleScenes"] as? Bool, true)
        XCTAssertEqual(info["NSSupportsLiveActivities"] as? Bool, true)
        XCTAssertEqual(info["NSSupportsLiveActivitiesFrequentUpdates"] as? Bool, true)
    }

    func testURLSchemes() {
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        XCTAssertEqual(schemes, ["com.usesenko.app", "senko", "senko-mcp", "minis-mcp"])
    }

    func testBackgroundModesAndTaskIdentifiers() {
        XCTAssertEqual(info["UIBackgroundModes"] as? [String],
                       ["audio", "fetch", "location", "remote-notification", "processing"])
        XCTAssertEqual(info["BGTaskSchedulerPermittedIdentifiers"] as? [String],
                       ["com.usesenko.app.liveactivity-refresh", "com.usesenko.app.wait-check"])
    }

    func testDocumentTypesAndExportedUTIs() {
        let docs = info["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        let summary = docs.map { d -> String in
            let types = (d["LSItemContentTypes"] as? [String] ?? []).joined(separator: ",")
            return "\(d["CFBundleTypeRole"] as? String ?? "?")/\(d["LSHandlerRank"] as? String ?? "?"): \(types)"
        }
        XCTAssertEqual(summary, [
            "Viewer/Alternate: public.json",
            "Viewer/Owner: com.usesenko.app.senkobak,com.usesenko.app.minisbak",
            "Editor/Alternate: org.openxmlformats.spreadsheetml.sheet,org.openxmlformats.spreadsheetml.sheet.macroenabled,"
                + "public.comma-separated-values-text,public.tab-separated-values-text,com.microsoft.excel.xls,com.microsoft.excel.xlt",
        ])

        let exported = info["UTExportedTypeDeclarations"] as? [[String: Any]] ?? []
        let byId = Dictionary(uniqueKeysWithValues: exported.compactMap { d -> (String, [String: Any])? in
            (d["UTTypeIdentifier"] as? String).map { ($0, d) }
        })
        XCTAssertEqual(Set(byId.keys), ["com.usesenko.app.senkobak", "com.usesenko.app.minisbak",
                                        "com.usesenko.app.slides-rail-slide"])
        for (id, ext, mime) in [("com.usesenko.app.senkobak", "senkobak", "application/x-senkobak"),
                                ("com.usesenko.app.minisbak", "minisbak", "application/x-minisbak")] {
            let d = byId[id] ?? [:]
            XCTAssertEqual(d["UTTypeConformsTo"] as? [String], ["public.data", "public.archive"], id)
            let tags = d["UTTypeTagSpecification"] as? [String: Any]
            XCTAssertEqual(tags?["public.filename-extension"] as? [String], [ext], id)
            XCTAssertEqual(tags?["public.mime-type"] as? [String], [mime], id)
        }
    }

    func testAlternateIconNames() throws {
        // infoDictionary is resolved for the running device (the ~ipad key is
        // folded away on iPhone), so read the bundled plist as shipped.
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Info", withExtension: "plist"))
        let raw = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let icons = raw[key] as? [String: Any]
            let alternates = icons?["CFBundleAlternateIcons"] as? [String: Any]
            XCTAssertEqual(Set(alternates?.keys ?? [:].keys),
                           ["AppIcon-Dark", "AppIcon-LegacyDark", "AppIcon-LegacyLight", "AppIcon-Light", "AppIcon-Senko"], key)
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
            XCTAssertNotNil(primary, key)
        }
    }

    func testLocalizationsAndNFCIdentifiersArePresent() {
        XCTAssertEqual(info["CFBundleLocalizations"] as? [String], [
            "en", "es", "zh-Hans", "zh-Hant", "ja", "ko", "fr", "de", "ru",
            "id", "ms", "fil", "th", "tr", "pl", "ro", "pt-BR", "hi", "uk", "it", "vi", "nl", "ar",
        ])
        XCTAssertEqual(info["com.apple.developer.nfc.readersession.felica.systemcodes"] as? [String],
                       ["0003", "FE00", "8008", "88B4", "12FC", "8005", "90B7", "927A", "86A7"])
        let aids = info["com.apple.developer.nfc.readersession.iso7816.select-identifiers"] as? [String] ?? []
        XCTAssertGreaterThan(aids.count, 80)
        XCTAssertEqual(info["NSAppTransportSecurity"].flatMap { ($0 as? [String: Any])?["NSAllowsArbitraryLoads"] as? Bool }, true)
    }

    // MARK: Usage descriptions

    private static let usageKeys = [
        "NSLocationWhenInUseUsageDescription", "NSLocationAlwaysAndWhenInUseUsageDescription",
        "NSCalendarsUsageDescription", "NSCalendarsFullAccessUsageDescription",
        "NSRemindersUsageDescription", "NSRemindersFullAccessUsageDescription",
        "NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription",
        "NSHealthShareUsageDescription", "NSHealthUpdateUsageDescription", "NSContactsUsageDescription",
        "NSAppleMusicUsageDescription", "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription",
        "NSHomeKitUsageDescription", "NSAlarmKitUsageDescription", "NSLocalNetworkUsageDescription",
        "NSMotionUsageDescription",
    ]

    func testEveryUsageDescriptionIsSetAndLocalizedInAllLocales() throws {
        for key in Self.usageKeys {
            XCTAssertFalse((info[key] as? String ?? "").isEmpty, "Info.plist \(key)")
        }
        let locales = info["CFBundleLocalizations"] as? [String] ?? []
        XCTAssertEqual(locales.count, 23)
        for locale in locales {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil,
                                                      forLocalization: locale), locale)
            let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], locale)
            XCTAssertEqual(Set(table.keys), Set(Self.usageKeys), locale)
            XCTAssertTrue(table.values.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }, locale)
        }
    }

    func testLocationUsageTextDescribesTheKeepAliveUse() throws {
        // Location is only a background keep-alive leg (BI §3.5): nothing is recorded.
        let path = try XCTUnwrap(Bundle.main.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil,
                                                  forLocalization: "en"))
        let table = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        let texts = [
            info["NSLocationWhenInUseUsageDescription"] as? String ?? "",
            info["NSLocationAlwaysAndWhenInUseUsageDescription"] as? String ?? "",
            table["NSLocationWhenInUseUsageDescription"] ?? "",
            table["NSLocationAlwaysAndWhenInUseUsageDescription"] ?? "",
        ]
        for text in texts {
            let lower = text.lowercased()
            XCTAssertFalse(lower.contains("record") || lower.contains("history"), text)
            XCTAssertTrue(lower.contains("background"), text)
        }
    }
}
