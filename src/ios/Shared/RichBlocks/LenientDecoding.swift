import Foundation

/// Decodes an element leniently: a malformed element becomes nil instead of failing the block.
/// Shared by every rich block parser (contract: src/shared/blocks/README.md).
struct Failable<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension String {
    /// Trims whitespace and newlines, returns nil when nothing is left, and cuts to `max` characters.
    func trimmedTruncated(_ max: Int) -> String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(max))
    }
}

/// Strict ISO-8601 reader shared by the chart and weather contracts (src/shared/blocks/chart/README.md, `time`).
enum LenientTime {
    private static let pattern = try! NSRegularExpression(pattern:
        #"^([0-9]{4})-([0-9]{2})-([0-9]{2})(?:T([0-9]{2}):([0-9]{2})(?::([0-9]{2})(?:\.([0-9]{1,9}))?)?(Z|[+-][0-9]{2}:[0-9]{2})?)?\z"#)

    /// `yyyy-MM-dd` (only when `allowDateOnly`) or `yyyy-MM-ddTHH:mm[:ss[.f…]][Z|±HH:MM]`;
    /// no offset means `timeZone`. Nil when invalid. The weather contract passes `allowDateOnly: false`.
    static func parse(_ s: String, timeZone: TimeZone = .current, allowDateOnly: Bool = true) -> Date? {
        let ns = s as NSString
        guard let m = pattern.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        if !allowDateOnly && group(4) == nil { return nil }
        let year = Int(group(1)!)!, month = Int(group(2)!)!, day = Int(group(3)!)!
        let hour = group(4).flatMap { Int($0) } ?? 0, minute = group(5).flatMap { Int($0) } ?? 0
        let second = group(6).flatMap { Int($0) } ?? 0
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1000...9999).contains(year), (1...12).contains(month), day >= 1, day <= monthDays[month - 1],
              hour <= 23, minute <= 59, second <= 59 else { return nil }
        // Proleptic Gregorian arithmetic (Foundation's Gregorian calendar switches to Julian before 1582,
        // which would shift years 1000-1582 by days and disagree with Android).
        var y = year, mo = month
        if mo <= 2 { y -= 1; mo += 12 }
        let era = y / 400, yoe = y - era * 400
        let doy = (153 * (mo - 3) + 2) / 5 + day - 1
        let days = era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468
        let wall = Double(days * 86_400 + hour * 3600 + minute * 60 + second)
        var offset = 0
        if let z = group(8) {
            if z == "Z" {
                offset = 0
            } else {
                let sign = z.hasPrefix("-") ? -1 : 1
                let h = Int(z.dropFirst().prefix(2))!, mm = Int(z.suffix(2))!
                guard mm <= 59, h * 60 + mm <= 18 * 60 else { return nil }
                offset = sign * (h * 3600 + mm * 60)
            }
        } else {
            // Local time. Candidate offsets are the ones in force a day before and after the wall time.
            // A candidate is valid when the zone really uses it at the resulting instant. Ambiguous
            // (fall-back) times take the first occurrence; a time inside a DST gap does not exist and
            // resolves forward by using the pre-gap offset (e.g. 02:30 -> 03:30 after the jump).
            let before = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall - 86_400))
            let after = timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall + 86_400))
            let valid = Set([before, after]).filter {
                timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall - Double($0))) == $0
            }
            offset = valid.max() ?? before
        }
        let date = Date(timeIntervalSince1970: wall - Double(offset))
        let fraction = group(7).flatMap { Double(String(($0 + "00").prefix(3))) }.map { $0 / 1000 } ?? 0
        return date.addingTimeInterval(fraction)
    }
}
