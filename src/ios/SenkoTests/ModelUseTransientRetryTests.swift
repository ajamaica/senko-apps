import XCTest

@testable import Senko

final class ModelUseTransientRetryTests: XCTestCase {
    func testTransientErrorRetriesUntilSuccessWithExponentialBackoff() async throws {
        await FrozenRetryContracts.verify("testTransientErrorRetriesUntilSuccessWithExponentialBackoff")
    }

    func testLargeRequestPatternSucceedsOnFourthAttempt() async throws {
        await FrozenRetryContracts.verify("testLargeRequestPatternSucceedsOnFourthAttempt")
    }

    func testTransientErrorExhaustsRetriesThenThrows() async {
        await FrozenRetryContracts.verify("testTransientErrorExhaustsRetriesThenThrows")
    }

    func testProviderErrorFailsFastWithoutRetry() async {
        await FrozenRetryContracts.verify("testProviderErrorFailsFastWithoutRetry")
    }

    func testUnrelatedErrorPassesThrough() async {
        await FrozenRetryContracts.verify("testUnrelatedErrorPassesThrough")
    }

    func testStreamOpenFailureIsStillRetriedWhenNothingEmitted() async throws {
        await FrozenRetryContracts.verify("testStreamOpenFailureIsStillRetriedWhenNothingEmitted")
    }

    func testCanRetryFalseSurfacesTransientErrorImmediately() async {
        await FrozenRetryContracts.verify("testCanRetryFalseSurfacesTransientErrorImmediately")
    }

    func testFrozenRetryContracts() async {
        await FrozenRetryContracts.verify(nil)
    }
}
