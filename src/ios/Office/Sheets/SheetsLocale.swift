import Foundation

/// The device's number and date conventions as `SS_SET_LOCALE` JSON (Android: SheetsLocale.kt).
/// It reads Foundation the same way src/shared/sheets/tools/make_senko_locales.swift does.
enum SheetsLocale {
    /// Senko's app languages: English plus the 22 translations.
    static let appLanguages = ["en", "ar", "de", "es", "fil", "fr", "hi", "id", "it", "ja", "ko", "ms", "nl", "pl", "pt-BR", "ro", "ru", "th", "tr", "uk", "vi", "zh-Hans", "zh-Hant"]

    static func json(for locale: Locale = .current) -> Data {
        let number = NumberFormatter()
        number.locale = locale
        number.numberStyle = .decimal
        let dates = DateFormatter()
        dates.locale = locale
        dates.calendar = Calendar(identifier: .gregorian)
        let body: [String: Any] = [
            "decimalSeparator": number.decimalSeparator ?? ".",
            "groupingSeparator": number.groupingSeparator ?? ",",
            "monthNames": dates.monthSymbols ?? [],
            "monthAbbreviations": dates.shortMonthSymbols ?? [],
            "dayNames": dates.weekdaySymbols ?? [],
            "dayAbbreviations": dates.shortWeekdaySymbols ?? [],
            "datePattern": DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale) ?? "M/d/y",
        ]
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}
