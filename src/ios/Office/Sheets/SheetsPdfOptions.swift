import Foundation

/// R5 wave 2: Export as PDF's and Print's choices, as `SS_SAVE_AS`'s PDF options JSON
/// (senko_sheets.h, SS_SAVE_AS): `{"format":"pdf","sheet"?,"sheets"?,"range"?,"fit"?,"orientation"?,
/// "paper"?}`. The options apply to this export only, never to the sheets' page setup.
/// Android: SheetPdfOptions.kt.
struct SheetPdfOptions: Equatable {
    enum Scope: String, CaseIterable { case workbook, sheet, selection }
    enum Fit: String, CaseIterable { case page, width }
    enum Orientation: String, CaseIterable { case portrait, landscape }
    enum Paper: String, CaseIterable {
        case letter = "Letter", a4 = "A4"
    }

    var scope = Scope.workbook
    var fit = Fit.page
    var orientation = Orientation.portrait
    var paper = Paper.letter

    /// The options JSON for the sheet at `sheet` (0-based) and, for `.selection`, `selection`.
    func json(sheet: Int, selection: SheetRange?) -> String {
        var object: [String: Any] = ["format": "pdf", "fit": fit.rawValue, "orientation": orientation.rawValue, "paper": paper.rawValue]
        switch scope {
        case .workbook: object["sheets"] = "all"
        case .sheet: object["sheet"] = sheet
        case .selection:
            object["sheet"] = sheet
            if let selection { object["range"] = SheetSelection.a1(selection) }
        }
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Letter where it is the custom (the US, Canada, Mexico, the Philippines and a few others), else A4.
    static func defaultPaper(_ locale: Locale) -> Paper {
        letterRegions.contains(locale.region?.identifier.uppercased() ?? "") ? .letter : .a4
    }

    static let letterRegions: Set<String> = ["US", "CA", "MX", "PH", "CL", "CO", "VE", "GT", "PR", "CR", "DO", "SV", "NI", "PA", "BZ"]

    /// Selection is offered when there is one: more than one cell.
    static func offersSelection(_ selection: SheetSelection) -> Bool { !selection.isSingleCell }
}
