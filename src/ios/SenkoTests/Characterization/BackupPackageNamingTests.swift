import Foundation
import XCTest
@testable import Senko

/// Package file names (backup-restore spec §3.6) and the device identity they
/// are built from (shared-utilities spec §A4). Replaces the standalone test
/// that compiled source extracted from the old exporter and grepped
/// `DeviceIdentity.swift`: every expectation here is a literal or an
/// observable property of the output. Ported to `BackupPackageName`.
@MainActor
final class BackupPackageNamingTests: XCTestCase {

    // Adapters from the characterization API to BackupPackageName.
    private func packageFileName(backupId: String, at date: Date, deviceName: String, encrypted: Bool = false) -> String {
        BackupPackageName.make(deviceName: deviceName, snapshotAt: date, backupId: backupId, encrypted: encrypted)
    }

    private func sortableID(backupId: String, at date: Date) -> String {
        BackupPackageName.sortableId(snapshotAt: date, backupId: backupId)
    }

    /// 2026-08-23 12:59:00 UTC: the same calendar day in every zone from UTC-12 to UTC+11.
    private let t = Date(timeIntervalSince1970: 1_787_489_940)
    private let id = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

    // MARK: - Exact names

    func testExactNames() {
        XCTAssertEqual(packageFileName(backupId: id, at: t, deviceName: "Ethan's iPhone"),
                       "Ethans-iPhone-20260823-m0qb7wh0q1h.senkobak")
        XCTAssertEqual(packageFileName(backupId: id, at: t, deviceName: "Ethan's iPhone", encrypted: true),
                       "Ethans-iPhone-20260823-m0qb7wh0q1h-encrypted.senkobak")
        XCTAssertEqual(sortableID(backupId: id, at: t), "m0qb7wh0q1h")
        XCTAssertEqual(sortableID(backupId: "abc", at: Date(timeIntervalSince1970: 0)), "00000000ntb")
    }

    // MARK: - Ordering and shape of the sortable id

    func testSortableIDOrdersChronologically() {
        var previous = ""
        for i in 0..<2000 {
            let s = sortableID(backupId: id, at: t.addingTimeInterval(Double(i) * 0.137))
            if i > 0 { XCTAssertLessThan(previous, s, "step \(i)") }
            previous = s
        }
        let ms = sortableID(backupId: id, at: t)
        let msPlus1 = sortableID(backupId: id, at: t.addingTimeInterval(0.001))
        XCTAssertLessThan(ms, msPlus1, "1 ms apart sorts later")
        // Power-of-two boundaries of the millisecond clock.
        let baseMs = 1_787_489_940_000.0
        for bit in 0..<40 {
            let edge = Double(UInt64(1) << UInt64(bit))
            let a = sortableID(backupId: id, at: Date(timeIntervalSince1970: (baseMs + edge - 1) / 1000))
            let b = sortableID(backupId: id, at: Date(timeIntervalSince1970: (baseMs + edge) / 1000))
            XCTAssertLessThanOrEqual(a, b, "boundary \(bit)")
        }
    }

    func testSortableIDShape() {
        let alphabet = Set("0123456789abcdefghjkmnpqrstvwxyz")
        var seen = Set<String>()
        for _ in 0..<1000 {
            let s = sortableID(backupId: UUID().uuidString, at: t)
            XCTAssertEqual(s.count, 11)
            XCTAssertTrue(s.allSatisfy { alphabet.contains($0) }, s)
            XCTAssertFalse(s.contains { "ilou".contains($0) })
            seen.insert(s)
        }
        XCTAssertGreaterThanOrEqual(seen.count, 970, "different ids in the same ms almost always differ")
        XCTAssertEqual(sortableID(backupId: id, at: t), sortableID(backupId: id, at: t),
                       "a resumed run reproduces the same name")
        XCTAssertEqual(sortableID(backupId: id, at: t).prefix(8),
                       sortableID(backupId: "other", at: t).prefix(8), "first 8 chars are the time")
    }

    func testFullNamesSortChronologicallyIncludingEncrypted() {
        var names: [String] = []
        for i in 0..<50 {
            names.append(packageFileName(backupId: UUID().uuidString, at: t.addingTimeInterval(Double(i) * 60),
                                                         deviceName: "iPhone", encrypted: i % 3 == 0))
        }
        XCTAssertEqual(names.sorted(), names)
        let enc = packageFileName(backupId: id, at: t, deviceName: "iPhone", encrypted: true)
        let fields = enc.dropLast(".senkobak".count).split(separator: "-")
        XCTAssertEqual(fields.count, 4)
        XCTAssertEqual(fields.last, "encrypted")
        XCTAssertEqual(packageFileName(backupId: id, at: t, deviceName: "iPhone"),
                       enc.replacingOccurrences(of: "-encrypted", with: ""))
    }

    // MARK: - Device token

    func testDeviceToken() {
        let cases: [(String, String)] = [
            ("Ethan's iPhone", "Ethans-iPhone"),
            ("Ethan\u{2019}s iPhone", "Ethans-iPhone"),
            ("iPhone", "iPhone"),
            ("iPad Pro 11", "iPad-Pro-11"),
            ("a/b", "a-b"),
            ("a:b", "a-b"),
            ("a   ---   b", "a-b"),
            ("   iPhone", "iPhone"),
            ("iPhone   ", "iPhone"),
            ("小王的 iPad Pro", "iPad-Pro"),
            ("小王的手机", "device"),
            ("🚀🚀", "device"),
            ("", "device"),
            ("---", "device"),
            ("Ethan Work iPhone 17 Pro Max Ultra", "Ethan-Work-iPhone-17-Pro"),
            ("abcdefghijklmnopqrstuvw xyz", "abcdefghijklmnopqrstuvw"),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(BackupPackageName.deviceToken(raw), expected, raw)
        }
        XCTAssertEqual(BackupPackageName.deviceToken("", fallback: "x"), "x")
    }

    // MARK: - DeviceIdentity behaviour

    func testCustomNameStorage() {
        let saved = UserDefaults.standard.object(forKey: "device.customName")
        defer { UserDefaults.standard.set(saved, forKey: "device.customName") }

        DeviceIdentity.customName = "  Ethan Work iPhone \n"
        XCTAssertEqual(UserDefaults.standard.string(forKey: "device.customName"), "Ethan Work iPhone")
        XCTAssertEqual(DeviceIdentity.customName, "Ethan Work iPhone")
        XCTAssertEqual(DeviceIdentity.displayName, "Ethan Work iPhone")

        DeviceIdentity.customName = String(repeating: "n", count: 60)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "device.customName")?.count, 48)

        for blank in [nil, "", "   \n"] as [String?] {
            DeviceIdentity.customName = "x"
            DeviceIdentity.customName = blank
            XCTAssertNil(UserDefaults.standard.object(forKey: "device.customName"), "blank clears the key")
            XCTAssertNil(DeviceIdentity.customName)
            XCTAssertEqual(DeviceIdentity.displayName, DeviceIdentity.automaticName)
        }

        UserDefaults.standard.set("   ", forKey: "device.customName")
        XCTAssertNil(DeviceIdentity.customName, "a stored blank reads as no override")
    }

    func testDeviceIdNameAndZone() {
        let saved = UserDefaults.standard.object(forKey: "device.customName")
        defer { UserDefaults.standard.set(saved, forKey: "device.customName") }
        let deviceId = DeviceIdentity.deviceId
        XCTAssertNotNil(UUID(uuidString: deviceId))
        XCTAssertEqual(deviceId, deviceId.uppercased())
        XCTAssertEqual(DeviceIdentity.zoneName, "device-\(deviceId)")
        DeviceIdentity.customName = "Desk"
        XCTAssertEqual(DeviceIdentity.deviceName, "Desk \u{00B7} \(deviceId.suffix(4).uppercased())")
        let stored = CharKeychain.data(service: "com.usesenko.app.device", account: "deviceId")
        XCTAssertEqual(stored.flatMap { String(data: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines), deviceId)
    }

    /// The exporter names the package and fills `device_name` from the display
    /// name (custom first), never from the sync device id.
    func testExportUsesDisplayName() async throws {
        let saved = UserDefaults.standard.object(forKey: "device.customName")
        defer { UserDefaults.standard.set(saved, forKey: "device.customName") }
        DeviceIdentity.customName = "Ethan's Work/iPhone"
        let memory = AIChatViewModel.senkoMemoryPersistentDir.appendingPathComponent("char-naming-probe.md")
        try Data("probe\n".utf8).write(to: memory)
        defer { try? FileManager.default.removeItem(at: memory) }
        let snapshot = Date()
        var options = BackupExportOptions()
        options.categories = [.memory]
        options.snapshotAt = snapshot
        let summary = try await BackupExporter(options: options).run()
        defer { try? FileManager.default.removeItem(at: summary.packageURL) }
        XCTAssertEqual(summary.packageURL.lastPathComponent,
                       packageFileName(backupId: summary.backupId, at: snapshot,
                                       deviceName: "Ethan's Work/iPhone"))
        XCTAssertTrue(summary.packageURL.lastPathComponent.hasPrefix("Ethans-Work-iPhone-"))
        let manifest = try BackupImporter.inspect(summary.packageURL)
        XCTAssertEqual(manifest.deviceName, "Ethan's Work/iPhone")
        XCTAssertFalse(manifest.deviceName.contains(DeviceIdentity.deviceId))
        XCTAssertEqual(summary.backupId, summary.backupId.uppercased())
    }
}
