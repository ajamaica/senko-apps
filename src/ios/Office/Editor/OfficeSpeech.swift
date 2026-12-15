import Foundation

/// What VoiceOver says for the page's objects and a table's cells (SPEC.md
/// "Accessibility" 1–2), in one place for localization (Task 6). Android
/// mirror: OfficeSpeech.kt.
enum OfficeSpeech {
    /// "Table, 3 rows, 2 columns": a table's place in the page. Rows and columns
    /// pluralize on their own ("Table, 1 row, 2 columns").
    static func table(rows: Int, columns: Int) -> String {
        let rows = AppLocalized("\(rows) rows")
        let columns = AppLocalized("\(columns) columns")
        return AppLocalized("Table, \(rows), \(columns)")
    }

}
