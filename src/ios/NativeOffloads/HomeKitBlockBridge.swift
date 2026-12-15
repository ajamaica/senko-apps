//
//  HomeKitBlockBridge.swift
//  SenkoApp
//
//  Swift side of apple-homekit: `set` value coercion and ```home blocks for `list --block`.
//  Called synchronously from HomeKitTool; pure, so it is unit-tested without HomeKit.
//

import Foundation

public enum HomeKitBlockBridge {
    /// Characteristics whose value is always a number.
    private static let numericCharacteristics: Set<String> = ["brightness", "target_temperature", "hue", "saturation"]
    /// Strict POSIX decimal: never depends on the device locale and rejects `1e3`, `0x10`, `inf`, `22,5`.
    private static let decimal = try! NSRegularExpression(pattern: #"^[+-]?[0-9]+(\.[0-9]+)?\z"#)

    /// Value to write for `set --characteristic <characteristic> --value <raw>`, or nil when invalid.
    /// `"1"`/`"0"` become booleans only for boolean characteristics (`power`, or bool format), so
    /// brightness 1 is written as the number 1. Contract: src/shared/blocks/home/README.md.
    public static func coerceValue(_ raw: String, characteristic: String, booleanFormat: Bool) -> Any? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = s.lowercased()
        if characteristic == "power" || booleanFormat {
            switch lower {
            case "true", "1", "on": return NSNumber(value: true)
            case "false", "0", "off": return NSNumber(value: false)
            default: return nil
            }
        }
        if characteristic == "lock_target" {
            switch lower {
            case "locked", "secured", "1": return NSNumber(value: 1)
            case "unlocked", "unsecured", "0": return NSNumber(value: 0)
            default: return nil
            }
        }
        if characteristic == "door_target" {
            switch lower {
            case "open", "0": return NSNumber(value: 0)
            case "closed", "1": return NSNumber(value: 1)
            default: return nil
            }
        }
        if numericCharacteristics.contains(characteristic) { return number(s) }
        if lower == "true" { return NSNumber(value: true) }
        if lower == "false" { return NSNumber(value: false) }
        return number(s) ?? (s as NSString)
    }

    /// An integer or finite decimal in POSIX syntax, else nil.
    private static func number(_ s: String) -> NSNumber? {
        guard decimal.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil else { return nil }
        if let i = Int(s) { return NSNumber(value: i) }
        guard let d = Double(s), d.isFinite else { return nil }
        return NSNumber(value: d)
    }

    /// Why `value` can't be written to a characteristic with this HomeKit metadata, or nil when it can.
    /// Only numbers are checked: below `minimum`, above `maximum`, or a fraction when `integerFormat`.
    public static func rangeError(for value: Any, characteristic: String, minimum: NSNumber?,
                                  maximum: NSNumber?, integerFormat: Bool) -> String? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        let v = n.doubleValue
        func text(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d) }
        if integerFormat && v != v.rounded() {
            return "Value \(text(v)) must be a whole number for '\(characteristic)'."
        }
        let low = minimum?.doubleValue, high = maximum?.doubleValue
        if (low != nil && v < low!) || (high != nil && v > high!) {
            let bounds: String
            switch (low, high) {
            case let (l?, h?): bounds = "\(text(l)) to \(text(h))"
            case let (l?, nil): bounds = "at least \(text(l))"
            case let (nil, h?): bounds = "at most \(text(h))"
            default: bounds = ""
            }
            return "Value \(text(v)) is out of range for '\(characteristic)' (\(bounds))."
        }
        return nil
    }

    /// Index of the entry `set`/`trigger --name` picks: the first case-insensitive exact match, else
    /// (unless `exact`) the first substring match; -1 when none. Cards always pass `--exact`.
    public static func matchIndex(in names: [String], query: String, exact: Bool) -> Int {
        let q = query.lowercased()
        if let i = names.firstIndex(where: { $0.lowercased() == q }) { return i }
        if exact { return -1 }
        return names.firstIndex(where: { $0.lowercased().contains(q) }) ?? -1
    }

    /// Fenced ```home block from `accessory_to_full_dict` dictionaries, "" when nothing to show.
    public static func homeBlock(home: String?, room: String?, accessories: [NSDictionary], scenes: [String]) -> String {
        let dicts = accessories.compactMap { $0 as? [String: Any] }
        return HomeBlock.from(home: home, room: room, accessories: dicts, scenes: scenes)?.fencedMarkdown() ?? ""
    }
}
