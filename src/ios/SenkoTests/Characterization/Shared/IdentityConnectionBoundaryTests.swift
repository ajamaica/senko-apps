import XCTest
import UIKit
@testable import Senko

private final class IdentityFixtureURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "identity-fixture.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/plain"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("session still usable".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class IdentityConnectionBoundaryTests: XCTestCase {
    @MainActor func testCustomDeviceNamesPreserveCharactersAndClearOverride() {
        let defaults = UserDefaults.standard
        let key = DeviceIdentity.customNameKey
        let saved = defaults.object(forKey: key)
        defer {
            if let saved { defaults.set(saved, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        XCTAssertEqual(key, "device.customName")
        XCTAssertEqual(DeviceIdentity.customNameMaxLength, 48)
        DeviceIdentity.customName = " \n Desk phone \t"
        XCTAssertEqual(DeviceIdentity.customName, "Desk phone")
        XCTAssertEqual(DeviceIdentity.displayName, "Desk phone")
        let family = "👨‍👩‍👧‍👦"
        DeviceIdentity.customName = String(repeating: family, count: 49)
        XCTAssertEqual(DeviceIdentity.customName, String(repeating: family, count: 48))
        for value in [nil, "", " \n\t"] as [String?] {
            DeviceIdentity.customName = value
            XCTAssertNil(defaults.object(forKey: key))
            XCTAssertNil(DeviceIdentity.customName)
            XCTAssertEqual(DeviceIdentity.displayName, DeviceIdentity.automaticName)
        }
        defaults.set("  existing name \n", forKey: key)
        XCTAssertEqual(DeviceIdentity.customName, "existing name")
        defaults.set(String(repeating: "z", count: 80), forKey: key)
        XCTAssertEqual(DeviceIdentity.customName?.count, 80)
    }

    @MainActor func testUserAgentMatchesPublicPlatformInputsAndIsStable() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        XCTAssertEqual(SenkoUserAgent.default, "Senko/\(version) (iOS \(UIDevice.current.systemVersion); \(UIDevice.current.model))")
        XCTAssertEqual(SenkoUserAgent.default, SenkoUserAgent.default)
    }

    func testRegisteredSessionCanPerformRequestsAfterRepeatedEviction() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [IdentityFixtureURLProtocol.self]
        config.timeoutIntervalForRequest = 5
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: URL(string: "https://identity-fixture.invalid/probe")!)
        let first = try await session.data(for: request)
        XCTAssertEqual(String(decoding: first.0, as: UTF8.self), "session still usable")
        LLMSessionRegistry.shared.register(session)
        LLMSessionRegistry.shared.register(session)
        for _ in 0..<3 {
            LLMSessionRegistry.shared.evictAllConnections(reason: "isolated-session-test")
            // A queued reset completion fences all previous resets on this session.
            await withCheckedContinuation { continuation in session.reset { continuation.resume() } }
            let response = try await session.data(for: request)
            XCTAssertEqual((response.1 as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertEqual(response.0, first.0)
        }
    }
}
