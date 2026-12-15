import Foundation

private let iCloudLogger = AppLogger(category: "iCloud")

/// `sync_devices`: the peers this device has seen through SyncDeviceV2
/// records. `upload_types` is the peer's enabled upload categories, stored
/// comma-joined.
struct SyncDeviceRegistry {
    let sql: SyncSQL
    let ledger: SyncDirtyLedger

    func save(_ device: SyncDevice) {
        iCloudLogger.info("[iCloud] upsertSyncDevice: id=\(device.id) name=\(device.deviceName) zone=\(device.zoneName) upload=\(device.uploadTypes)")
        sql.write("""
            INSERT OR REPLACE INTO sync_devices (device_id, device_name, zone_name, last_seen, os_version, upload_types) \
            VALUES (?, ?, ?, ?, ?, ?)
            """, [.text(device.id), .text(device.deviceName), .text(device.zoneName), .time(device.lastSeen),
                  .text(device.osVersion), .text(device.uploadTypes.joined(separator: ","))])
    }

    func all() -> [SyncDevice] {
        let devices = sql.rows("SELECT device_id, device_name, zone_name, last_seen, os_version, upload_types FROM sync_devices") { row in
            SyncDevice(id: row.text(0), deviceName: row.text(1), zoneName: row.text(2),
                       lastSeen: Date(timeIntervalSince1970: row.real(3)), osVersion: row.text(4),
                       uploadTypes: Self.uploadTypes(from: row.text(5)))
        }
        iCloudLogger.info("[iCloud] listSyncDevices: returning \(devices.count) devices")
        for device in devices {
            iCloudLogger.info("[iCloud]   device: id=\(device.id) name=\(device.deviceName) zone=\(device.zoneName)")
        }
        if devices.isEmpty { logWhyNoPeers() }
        return devices
    }

    private static func uploadTypes(from column: String) -> [String] {
        column.isEmpty ? [] : column.components(separatedBy: ",")
    }

    /// No peers usually means one of three things, each visible here: sync
    /// never started (no zone), the user switched upload categories off, or
    /// nothing is being queued at all.
    private func logWhyNoPeers() {
        let zone = ledger.isTracking ? ledger.zoneName : "EMPTY(syncNotInitialized)"
        let policy = UploadPolicy.Category.allCases
            .map { "\($0.rawValue)=\(UploadPolicy.isEnabled($0))" }
            .joined(separator: " ")
        let queue = ledger.countsByType()
        let summary = queue.byType.isEmpty
            ? "empty"
            : queue.byType.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: ",")
        iCloudLogger.info("[iCloud] listSyncDevices=0 diag: zone=\(zone) uploadPolicy=[\(policy)] dirtyQueue=\(queue.total){\(summary)}")
    }
}
