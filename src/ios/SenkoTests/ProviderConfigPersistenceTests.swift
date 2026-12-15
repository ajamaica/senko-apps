import XCTest
@testable import Senko

@MainActor
final class ProviderConfigPersistenceTests: XCTestCase {
    /// Only the encoder is held; it runs before the writer's commit lock.
    private final class EncodingGate: @unchecked Sendable {
        let started: XCTestExpectation
        private let condition = NSCondition()
        private var released = false
        init(_ started: XCTestExpectation) { self.started = started }
        func encode(_ config: ProviderConfig) throws -> Data {
            if config.modelGroups.first?.name == "Old" {
                XCTAssertFalse(Thread.isMainThread)
                condition.lock()
                started.fulfill()
                while !released { condition.wait() }
                condition.unlock()
            }
            return try JSONEncoder().encode(config)
        }
        func release() {
            condition.lock(); released = true; condition.broadcast(); condition.unlock()
        }
    }
    private actor Operations {
        var events: [String] = []
        var continuation: CheckedContinuation<Void, Never>?
        func append(_ event: String) { events.append(event) }
        func hold(_ started: XCTestExpectation) async {
            await withCheckedContinuation { continuation = $0; started.fulfill() }
        }
        func release() { continuation?.resume(); continuation = nil }
    }
    private func config(_ name: String) -> ProviderConfig {
        var c = ProviderConfig.empty
        c.modelGroups = [ModelGroup(id: "g", name: name, memberEntryIds: [])]
        return c
    }
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("senko-persistence-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func read(_ url: URL) throws -> ProviderConfig {
        try JSONDecoder().decode(ProviderConfig.self, from: Data(contentsOf: url))
    }

    func testDelayedInboundCannotOverwriteNewerInbound() async throws {
        let directory = try directory(), started = expectation(description: "old encoder entered")
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = EncodingGate(started), url = directory.appendingPathComponent("config.json")
        let persistence = ProviderConfigPersistence(url: url, encode: { try gate.encode($0) })
        let old = persistence.writeInbound(config("Old")) { XCTFail("Unexpected write failure: \($0)") }
        await fulfillment(of: [started], timeout: 2)
        let new = persistence.writeInbound(config("New")) { XCTFail("Unexpected write failure: \($0)") }
        await new.value
        XCTAssertEqual(try read(url), config("New"))
        gate.release(); await old.value
        XCTAssertEqual(try read(url), config("New"))
    }

    func testLocalSaveCompletesWhileOlderInboundEncodingIsHeld() async throws {
        let directory = try directory(), started = expectation(description: "old encoder entered")
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = EncodingGate(started), url = directory.appendingPathComponent("config.json")
        let persistence = ProviderConfigPersistence(url: url, encode: { try gate.encode($0) })
        let old = persistence.writeInbound(config("Old")) { XCTFail("Unexpected write failure: \($0)") }
        await fulfillment(of: [started], timeout: 2)
        try persistence.writeLocal(config("Local"))
        XCTAssertEqual(try read(url), config("Local"), "Local completion still means bytes are written")
        gate.release(); await old.value
        XCTAssertEqual(try read(url), config("Local"))
    }

    func testNewInboundAfterLocalSaveStillCommits() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json"), persistence = ProviderConfigPersistence(url: directory.appendingPathComponent("config.json"))
        try persistence.writeLocal(config("Local"))
        persistence.writeInbound(config("New")) { XCTFail("Unexpected write failure: \($0)") }
        await persistence.waitForWrites()
        XCTAssertEqual(try read(url), config("New"))
    }

    func testFailedNewerSaveDoesNotReviveASupersededInboundSnapshot() async throws {
        enum Failure: Error { case injected }
        let directory = try directory(), started = expectation(description: "old encoder entered")
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = EncodingGate(started), url = directory.appendingPathComponent("config.json")
        let persistence = ProviderConfigPersistence(url: url, encode: { value in
            if value.modelGroups.first?.name == "Fail" { throw Failure.injected }
            return try gate.encode(value)
        })
        try persistence.writeLocal(config("Last successful"))
        let old = persistence.writeInbound(config("Old")) { XCTFail("Unexpected write failure: \($0)") }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertThrowsError(try persistence.writeLocal(config("Fail")))
        gate.release(); await old.value
        XCTAssertEqual(try read(url), config("Last successful"))
    }

    func testDatabaseOperationsFinishInSubmissionOrderAcrossSuspension() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = ProviderConfigPersistence(url: directory.appendingPathComponent("unused")), operations = Operations()
        let started = expectation(description: "first database operation held")
        persistence.enqueueDatabase {
            await operations.append("replace A")
            await operations.hold(started)
            await operations.append("prune A")
        }
        await fulfillment(of: [started], timeout: 2)
        persistence.enqueueDatabase {
            await operations.append("replace B")
            await operations.append("notify B")
        }
        await operations.release(); await persistence.waitForWrites()
        let events = await operations.events
        XCTAssertEqual(events, ["replace A", "prune A", "replace B", "notify B"])
    }

    func testReadBarrierIncludesOperationsAddedWhileWaiting() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = ProviderConfigPersistence(url: directory.appendingPathComponent("unused")), operations = Operations()
        let first = expectation(description: "first held"), reading = expectation(description: "read waiting"), second = expectation(description: "second held")
        persistence.enqueueDatabase { await operations.hold(first); await operations.append("first") }
        await fulfillment(of: [first], timeout: 2)
        let read = Task { reading.fulfill(); await persistence.waitForWrites(); await operations.append("read") }
        await fulfillment(of: [reading], timeout: 2)
        persistence.enqueueDatabase { await operations.hold(second); await operations.append("second") }
        await operations.release()
        await fulfillment(of: [second], timeout: 2)
        await operations.release(); await read.value
        let events = await operations.events
        XCTAssertEqual(events, ["first", "second", "read"])
    }

    func testEncodingFailureIsReportedAndDoesNotPreventLaterWrites() async throws {
        enum Failure: Error { case injected }
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("config.json")
        let persistence = ProviderConfigPersistence(url: url, encode: { value in
            if value.modelGroups.first?.name == "Fail" { throw Failure.injected }
            return try JSONEncoder().encode(value)
        })
        XCTAssertThrowsError(try persistence.writeLocal(config("Fail")))
        let failed = expectation(description: "async failure reported")
        persistence.writeInbound(config("Fail")) { _ in failed.fulfill() }
        await fulfillment(of: [failed], timeout: 2)
        try persistence.writeLocal(config("Recovered"))
        await persistence.waitForWrites()
        XCTAssertEqual(try read(url), config("Recovered"))
    }

    func testFilesystemFailureStillAllowsDatabaseWorkAndBarrierCompletion() async throws {
        let directory = try directory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let persistence = ProviderConfigPersistence(url: directory.appendingPathComponent("absent/config.json")), operations = Operations()
        XCTAssertThrowsError(try persistence.writeLocal(config("Local")))
        let failed = expectation(description: "filesystem failure reported")
        persistence.writeInbound(config("Remote")) { _ in failed.fulfill() }
        persistence.enqueueDatabase { await operations.append("database survives") }
        await persistence.waitForWrites(); await fulfillment(of: [failed], timeout: 2)
        let events = await operations.events
        XCTAssertEqual(events, ["database survives"])
    }
}
