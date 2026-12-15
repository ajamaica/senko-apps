import Foundation
import XCTest
@testable import Senko

final class ProviderCredentialCacheTests: XCTestCase {
    func testCachesPositiveAndNegativeUntilTTL() {
        var date = Date(timeIntervalSince1970: 100)
        let cache = ProviderCredentialCache(now: { date })
        var probes = 0
        for answer in [false, true] {
            let id = String(answer)
            XCTAssertEqual(cache.value(for: id) { probes += 1; return answer }, answer)
            XCTAssertEqual(cache.value(for: id) { probes += 1; return !answer }, answer)
        }
        XCTAssertEqual(probes, 2)
        date.addTimeInterval(15)
        XCTAssertTrue(cache.value(for: "false") { probes += 1; return true })
        XCTAssertEqual(probes, 3)
    }

    func testTargetedInvalidationKeepsOtherEntries() {
        let cache = ProviderCredentialCache()
        XCTAssertFalse(cache.value(for: "a") { false })
        XCTAssertFalse(cache.value(for: "b") { false })
        cache.invalidate("a")
        XCTAssertTrue(cache.value(for: "a") { true })
        XCTAssertFalse(cache.value(for: "b") { XCTFail("Other entry should remain cached"); return true })
        cache.invalidateAll()
        XCTAssertTrue(cache.value(for: "b") { true })
    }

    func testInvalidationDuringProbeCannotRestoreStaleCredential() {
        for clearAll in [false, true] {
            let cache = ProviderCredentialCache()
            // Re-entering invalidation proves the probe does not hold the mutex.
            XCTAssertTrue(cache.value(for: "id") {
                if clearAll { cache.invalidateAll() } else { cache.invalidate("id") }
                return true
            })
            var called = false
            XCTAssertFalse(cache.value(for: "id") { called = true; return false })
            XCTAssertTrue(called, "An old in-flight probe must not repopulate a cleared cache")
        }
    }
}
