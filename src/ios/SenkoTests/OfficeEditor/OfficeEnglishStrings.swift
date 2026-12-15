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
