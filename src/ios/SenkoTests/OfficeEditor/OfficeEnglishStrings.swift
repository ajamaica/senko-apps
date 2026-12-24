import XCTest
@testable import Senko

/// Thrown when a test that compares shown or spoken text with English runs in another language.
struct OfficeNotEnglish: Error, CustomStringConvertible {
    let found: String
    var description: String {
        "this test compares English text; the app resolves \"Done\" as \"\(found)\". Run it with the "
            + "simulator and the in-app language set to English (Task 6 fix round 1, as Android's requireEnglishStrings)."
    }
}

/// Pins a test that compares text with English: the Office strings go through `AppLocalized`, so
/// such a test only means something in English. Call it first in `setUp`; it fails at once, with the reason.
@MainActor
func requireEnglishStrings() throws {
    let done = AppLocalized("Done")
    guard done == "Done", AppLocalized("Table, \(AppLocalized("\(1) rows")), \(AppLocalized("\(2) columns"))") == "Table, 1 row, 2 columns" else {
        throw OfficeNotEnglish(found: done)
    }
}

/// Hosted unit tests don't start XCUITest's accessibility automation; without it SwiftUI exposes no accessibility
/// nodes for a hosted view, so a test that finds its controls through them only passes when an earlier test class in
/// the same process happened to turn it on. Turns it on (a private API, tests only, as SheetsRibbonTests does) and
/// returns what puts the earlier setting back; call that in `tearDown`.
@MainActor
func exposeHostedAccessibility() throws -> () -> Void {
    let simulatorRoot = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
    let handle = try XCTUnwrap(dlopen(simulatorRoot + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL))
    guard let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else {
        dlclose(handle)
        throw XCTSkip("Accessibility automation functions are unavailable")
    }
    let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
    let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
    let previous = enabled()
    enable(1)
    return { enable(previous); dlclose(handle) }
}
