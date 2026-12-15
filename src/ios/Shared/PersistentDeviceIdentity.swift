import Foundation
import UIKit
import Security
import Darwin

enum DeviceIdentity {
    static let customNameKey = "device.customName"
    static let customNameMaxLength = 48

    static let deviceId: String = {
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.usesenko.app.device",
            kSecAttrAccount as String: "deviceId",
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var lookup = item
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var payload: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &payload)
        if status == errSecSuccess, let bytes = payload as? Data,
           let text = String(data: bytes, encoding: .utf8) {
            let existing = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !existing.isEmpty { return existing }
        }
        let generated = UUID().uuidString
        // A read error does not establish that the item is absent. Never erase
        // a stable identity merely because protected storage is unavailable.
        guard status == errSecSuccess || status == errSecItemNotFound else {
            AppLogger(category: "DeviceIdentity").error("Device identity read unavailable: \(status)")
            return generated
        }
        var replacement = item
        replacement[kSecValueData as String] = Data(generated.utf8)
        SecItemDelete(replacement as CFDictionary)
        SecItemAdd(replacement as CFDictionary, nil)
        return generated
    }()

    static var zoneName: String { "device-" + deviceId }
    static var osVersion: String { UIDevice.current.systemVersion }
    static var customName: String? {
        get {
            guard let stored = UserDefaults.standard.string(forKey: customNameKey) else { return nil }
            let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty { UserDefaults.standard.removeObject(forKey: customNameKey) }
            else { UserDefaults.standard.set(String(trimmed.prefix(customNameMaxLength)), forKey: customNameKey) }
        }
    }
    static var automaticName: String {
        let name = UIDevice.current.name
        return ["iPhone", "iPad", "iPod touch", "Mac", "Apple Watch"].contains(name) ? modelName : name
    }
    static var displayName: String { customName ?? automaticName }
    static var deviceName: String { displayName + " · " + deviceId.suffix(4).uppercased() }
    static var modelName: String {
        var system = utsname()
        uname(&system)
        let identifier = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        if let label = hardwareNames[identifier] { return label }
        if identifier.hasPrefix("iPhone") { return "iPhone" }
        if identifier.hasPrefix("iPad") { return "iPad" }
        if identifier == "arm64" || identifier == "x86_64" { return "Mac" }
        #if targetEnvironment(macCatalyst)
        return "Mac"
        #else
        return UIDevice.current.model
        #endif
    }

    /// Labels for hardware identifiers, used when the system only reports a generic device name.
    /// They end up in synced device records, so each label must stay as it is.
    private static let hardwareNames: [String: String] = {
        let families: [(label: String, identifiers: [String])] = [
            ("iPhone SE (2nd generation)", ["iPhone12,8"]),
            ("iPhone 13 Pro", ["iPhone14,2"]),
            ("iPhone 13 Pro Max", ["iPhone14,3"]),
            ("iPhone 13 mini", ["iPhone14,4"]),
            ("iPhone 13", ["iPhone14,5"]),
            ("iPhone SE (3rd generation)", ["iPhone14,6"]),
            ("iPhone 14", ["iPhone14,7"]),
            ("iPhone 14 Plus", ["iPhone14,8"]),
            ("iPhone 14 Pro", ["iPhone15,2"]),
            ("iPhone 14 Pro Max", ["iPhone15,3"]),
            ("iPhone 15", ["iPhone15,4"]),
            ("iPhone 15 Plus", ["iPhone15,5"]),
            ("iPhone 15 Pro", ["iPhone16,1"]),
            ("iPhone 15 Pro Max", ["iPhone16,2"]),
            ("iPhone 16 Pro", ["iPhone17,1"]),
            ("iPhone 16 Pro Max", ["iPhone17,2"]),
            ("iPhone 16", ["iPhone17,3"]),
            ("iPhone 16 Plus", ["iPhone17,4"]),
            ("iPhone 16e", ["iPhone17,5"]),
            ("iPhone 17 Pro", ["iPhone18,1"]),
            ("iPhone 17 Pro Max", ["iPhone18,2"]),
            ("iPhone 17", ["iPhone18,3"]),
            ("iPhone Air", ["iPhone18,4"]),
            ("iPhone 17e", ["iPhone18,5"]),
            ("iPad Pro 12.9\" (M1)", ["iPad13,10", "iPad13,11", "iPad13,8", "iPad13,9"]),
            ("iPad Air (M1)", ["iPad13,16", "iPad13,17"]),
            ("iPad (10th generation)", ["iPad13,18", "iPad13,19"]),
            ("iPad Pro 11\" (M1)", ["iPad13,4", "iPad13,5", "iPad13,6", "iPad13,7"]),
            ("iPad mini (6th generation)", ["iPad14,1", "iPad14,2"]),
            ("iPad Air 13\" (M2)", ["iPad14,10", "iPad14,11"]),
            ("iPad Pro 11\" (M2)", ["iPad14,3", "iPad14,4"]),
            ("iPad Pro 12.9\" (M2)", ["iPad14,5", "iPad14,6"]),
            ("iPad Air 11\" (M2)", ["iPad14,8", "iPad14,9"]),
            ("iPad Air 11\" (M3)", ["iPad15,3", "iPad15,4"]),
            ("iPad Air 13\" (M3)", ["iPad15,5", "iPad15,6"]),
            ("iPad (11th generation)", ["iPad15,7", "iPad15,8"]),
            ("iPad mini (A17 Pro)", ["iPad16,1", "iPad16,2"]),
            ("iPad Pro 11\" (M4)", ["iPad16,3", "iPad16,4"]),
            ("iPad Pro 13\" (M4)", ["iPad16,5", "iPad16,6"]),
            ("MacBook Pro 16\" (M2 Max)", ["Mac14,10"]),
            ("Mac mini (M2)", ["Mac14,12"]),
            ("Mac mini (M2 Pro)", ["Mac14,13"]),
            ("Mac Pro (M2 Ultra)", ["Mac14,14"]),
            ("MacBook Air 15\" (M2)", ["Mac14,15"]),
            ("MacBook Air 13\" (M2)", ["Mac14,2"]),
            ("MacBook Pro 14\" (M2 Pro)", ["Mac14,5"]),
            ("MacBook Pro 16\" (M2 Pro)", ["Mac14,6"]),
            ("Mac Studio (M2 Max)", ["Mac14,8"]),
            ("MacBook Pro 14\" (M2 Max)", ["Mac14,9"]),
            ("MacBook Pro 16\" (M3 Pro)", ["Mac15,10", "Mac15,9"]),
            ("MacBook Pro 16\" (M3 Max)", ["Mac15,11"]),
            ("MacBook Air 13\" (M3)", ["Mac15,12"]),
            ("MacBook Air 15\" (M3)", ["Mac15,13"]),
            ("MacBook Pro 14\" (M3)", ["Mac15,3"]),
            ("iMac 24\" (M3)", ["Mac15,4", "Mac15,5"]),
            ("MacBook Pro 14\" (M3 Pro)", ["Mac15,6", "Mac15,7"]),
            ("MacBook Pro 14\" (M3 Max)", ["Mac15,8"]),
            ("MacBook Pro 14\" (M4)", ["Mac16,1"]),
            ("MacBook Pro 16\" (M4 Max)", ["Mac16,10"]),
            ("MacBook Air 13\" (M4)", ["Mac16,12"]),
            ("MacBook Air 15\" (M4)", ["Mac16,13"]),
            ("iMac 24\" (M4)", ["Mac16,2"]),
            ("Mac mini (M4)", ["Mac16,3"]),
            ("MacBook Pro 14\" (M4 Pro)", ["Mac16,5", "Mac16,6"]),
            ("MacBook Pro 16\" (M4 Pro)", ["Mac16,7"]),
            ("MacBook Pro 14\" (M4 Max)", ["Mac16,8"]),
        ]
        var table: [String: String] = [:]
        for family in families {
            for identifier in family.identifiers { table[identifier] = family.label }
        }
        return table
    }()
}
