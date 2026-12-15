import Foundation

/// `<device>-<yyyyMMdd>-<sortable id>[-encrypted].senkobak`.
///
/// The sortable id is 8 characters encoding the cut-off's milliseconds (lower
/// 40 bits) in a 32-symbol alphabet whose ASCII order matches its value order,
/// so names sort chronologically, then 3 characters from an FNV-1a hash of the
/// backup id so two runs in one millisecond still differ and a resumed run
/// reproduces its name. Restore never parses this; it is for people.
enum BackupPackageName {
    static let fileExtension = "senkobak"
    static let legacyExtension = "minisbak"
    static let fallbackDeviceToken = "device"
    /// Digits then lowercase letters without i, l, o, u: ASCII-monotonic.
    static let alphabet = Array("0123456789abcdefghjkmnpqrstvwxyz")

    static func make(deviceName: String, snapshotAt: Date, backupId: String, encrypted: Bool,
                     calendar: Calendar = .current) -> String {
        var name = "\(deviceToken(deviceName))-\(dateStamp(snapshotAt, calendar: calendar))-\(sortableId(snapshotAt: snapshotAt, backupId: backupId))"
        if encrypted { name += "-encrypted" }
        return name + "." + fileExtension
    }

    /// ASCII letters and digits survive; apostrophes vanish; any other run of
    /// characters becomes one dash; capped at 24 with no dash at either end.
    static func deviceToken(_ displayName: String, fallback: String = fallbackDeviceToken) -> String {
        var token = ""
        var pendingDash = false
        for scalar in displayName.unicodeScalars {
            if scalar == "'" || scalar == "\u{2019}" || scalar == "\u{2018}" { continue }
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                if pendingDash, !token.isEmpty { token.append("-") }
                pendingDash = false
                token.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        if token.count > 24 { token = String(token.prefix(24)) }
        while token.hasSuffix("-") { token.removeLast() }
        while token.hasPrefix("-") { token.removeFirst() }
        return token.isEmpty ? fallback : token
    }

    static func dateStamp(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d%02d%02d", locale: Locale(identifier: "en_US_POSIX"),
                      parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    static func sortableId(snapshotAt: Date, backupId: String) -> String {
        let millis = UInt64(max(0, (snapshotAt.timeIntervalSince1970 * 1000).rounded(.down)))
        var value = millis & 0xFF_FFFF_FFFF
        var time = [Character](repeating: "0", count: 8)
        for i in stride(from: 7, through: 0, by: -1) {
            time[i] = alphabet[Int(value & 31)]
            value >>= 5
        }
        // The hash's low 15 bits, most significant symbol first.
        let hash = fnv1a64(backupId) & 0x7FFF
        let suffix = [10, 5, 0].map { alphabet[Int((hash >> UInt64($0)) & 31)] }
        return String(time) + String(suffix)
    }

    static func fnv1a64(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    static func isPackage(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == fileExtension || ext == legacyExtension
    }
}
