import XCTest
@testable import Senko

/// The plan on screen belongs to the session that is signed in now.
@MainActor
final class WebhookAccountTests: XCTestCase {
    private var answer: Result<SenkoBillingAccount, Error>!

    private func account(_ id: String) throws -> SenkoBillingAccount {
        let json = #"{"account_id":"\#(id)","subscription_active":true,"subscription_required":true}"#
        return try SenkoAPIClient.decode(SenkoBillingAccount.self, data: Data(json.utf8))
    }

    private func purchases(_ fetch: (@MainActor (SenkoPurchases) throws -> SenkoBillingAccount)? = nil) -> SenkoPurchases {
        var made: SenkoPurchases!
        made = SenkoPurchases(
            fetchProducts: {
                let json = #"{"available":false,"subscriptions":{},"refills":{},"refillCredits":{}}"#
                return try JSONDecoder().decode(SenkoAppleProducts.self, from: Data(json.utf8))
            },
            fetchAccount: { [unowned self] in try fetch?(made) ?? answer.get() })
        return made
    }

    func testSigningOutThenFailingToLoadIsNotSubscribed() async throws {
        answer = .success(try account("acct-a"))
        let purchases = purchases()
        await purchases.load()
        XCTAssertTrue(WebhookEditorModel.isSubscriber(purchases.account))

        purchases.accountChanged()
        answer = .failure(URLError(.notConnectedToInternet))
        await purchases.load()

        XCTAssertNil(purchases.account)
        XCTAssertFalse(WebhookEditorModel.isSubscriber(purchases.account))
    }

    func testAnAnswerForTheSessionThatLeftIsDropped() async throws {
        let old = try account("acct-a")
        let purchases = purchases { purchases in
            purchases.accountChanged()
            return old
        }

        await purchases.load()

        XCTAssertNil(purchases.account)
    }
}
