import XCTest
@testable import Senko

/// Characterisation tests for the `sync_devices` registry.
final class SyncDeviceRegistryTests: XCTestCase {
    private var fx: ChatStoreFixture!

    override func setUp() async throws {
        fx = ChatStoreFixture()
        // `upload_types` arrives on the second schema pass of a new database.
        await fx.store.reloadDatabase()
    }

    override func tearDown() async throws {
        await fx.tearDown()
        fx = nil
    }

    private func device(_ id: String, name: String = "iPhone", zone: String = "zone-a",
                        seen: Double = 100, os: String = "27.0", types: [String] = ["chatSessions", "skills"]) -> SyncDevice {
        SyncDevice(id: id, deviceName: name, zoneName: zone,
                   lastSeen: Date(timeIntervalSince1970: seen), osVersion: os, uploadTypes: types)
    }

    func testEmptyRegistry() async throws {
        let devices = await fx.store.listSyncDevices()
        XCTAssertTrue(devices.isEmpty)
    }

    func testUpsertRoundTripsEveryField() async throws {
        let store = fx.store
        await store.upsertSyncDevice(device("d1"))
        let devices = await store.listSyncDevices()
        XCTAssertEqual(devices.count, 1)
        let d = try XCTUnwrap(devices.first)
        XCTAssertEqual(d.id, "d1")
        XCTAssertEqual(d.deviceName, "iPhone")
        XCTAssertEqual(d.zoneName, "zone-a")
        XCTAssertEqual(d.lastSeen.timeIntervalSince1970, 100)
        XCTAssertEqual(d.osVersion, "27.0")
        XCTAssertEqual(d.uploadTypes, ["chatSessions", "skills"])
        XCTAssertEqual(fx.scalar("SELECT upload_types FROM sync_devices"), "chatSessions,skills")
    }

    func testUpsertReplacesByDeviceId() async throws {
        let store = fx.store
        await store.upsertSyncDevice(device("d1"))
        await store.upsertSyncDevice(device("d2", name: "iPad"))
        await store.upsertSyncDevice(device("d1", name: "Renamed", zone: "zone-b", seen: 200, os: "27.1", types: []))
        let devices = await store.listSyncDevices()
        XCTAssertEqual(devices.count, 2)
        let d1 = try XCTUnwrap(devices.first { $0.id == "d1" })
        XCTAssertEqual(d1.deviceName, "Renamed")
        XCTAssertEqual(d1.zoneName, "zone-b")
        XCTAssertEqual(d1.lastSeen.timeIntervalSince1970, 200)
        XCTAssertEqual(d1.osVersion, "27.1")
        XCTAssertEqual(d1.uploadTypes, [], "an empty column reads back as no types")
        XCTAssertEqual(fx.scalar("SELECT upload_types FROM sync_devices WHERE device_id = 'd1'"), "")
    }

    func testListToleratesLegacyRowsAndKeepsEmptySegments() async throws {
        fx.exec("INSERT INTO sync_devices (device_id, device_name, zone_name, last_seen, os_version, upload_types) VALUES ('old', 'Mac', 'z', 5, '14', 'a,,b')")
        let devices = await fx.store.listSyncDevices()
        XCTAssertEqual(devices.first?.uploadTypes, ["a", "", "b"])
        XCTAssertEqual(devices.first?.lastSeen.timeIntervalSince1970, 5)
    }
}
