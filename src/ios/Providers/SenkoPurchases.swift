import Foundation
import Observation
import StoreKit

struct SenkoAppleProducts: Decodable {
    let available: Bool
    let subscriptions: [String: String]
    let refills: [String: String]
    let refillCredits: [String: Int]
    let restoreProductIds: [String]?

    var ids: Set<String> { Set(subscriptions.values).union(refills.values).union(restoreProductIds ?? []) }
}

/// The server acknowledgement is the delivery boundary. Never finish a transaction
/// after only local verification: StoreKit must redeliver it if delivery fails.
@MainActor enum SenkoPurchaseDelivery {
    static func deliver<Value>(verify: @MainActor () async throws -> Value, finish: @MainActor () async -> Void) async throws -> Value {
        let value = try await verify()
        await finish()
        return value
    }
}

@MainActor @Observable
final class SenkoPurchases {
    static let shared = SenkoPurchases()
    private(set) var configuration: SenkoAppleProducts?
    private(set) var products: [String: Product] = [:]
    private(set) var account: SenkoBillingAccount?
    private(set) var loading = false
    private(set) var busy = false
    var message: String?
    private var listener: Task<Void, Never>?
    private var recovering = false
    private(set) var awaitingDelivery: Set<String> = []
    /// Counts the sessions, so an answer asked for by one that has left is not kept.
    @ObservationIgnored private var sessionNumber = 0
    @ObservationIgnored private let fetchProducts: () async throws -> SenkoAppleProducts
    @ObservationIgnored private let fetchAccount: () async throws -> SenkoBillingAccount

    init(fetchProducts: @escaping () async throws -> SenkoAppleProducts = {
             try await SenkoAPIClient.get("v1/billing/products/apple", authenticated: false)
         },
         fetchAccount: @escaping () async throws -> SenkoBillingAccount = {
             try await SenkoAPIClient.get("v1/billing/account")
         }) {
        self.fetchProducts = fetchProducts
        self.fetchAccount = fetchAccount
    }

    /// The session was replaced or cleared: the plan held belongs to the one that left.
    func accountChanged() {
        sessionNumber += 1
        account = nil
    }

    var processing: Bool { busy || recovering }
    var available: Bool { configuration?.available == true }

    func product(for offer: String, refill: Bool) -> Product? {
        guard let id = refill ? configuration?.refills[offer] : configuration?.subscriptions[offer],
              let product = products[id],
              product.type == (refill ? .consumable : .autoRenewable) else { return nil }
        if !refill, let period = product.subscription?.subscriptionPeriod,
           period.unit != .month || period.value != 1 { return nil }
        return product
    }

    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard let self else { return }
                do {
                    try await self.deliver(result)
                    try? await SenkoSessionStore.shared.activate()
                }
                catch { self.message = String(localized: "Your purchase is waiting to sync. It will retry when Senko reconnects. You don’t need to buy it again.") }
            }
        }
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let config = try await fetchProducts()
            configuration = config
            if config.available {
                products = Dictionary(uniqueKeysWithValues: try await Product.products(for: config.ids).map { ($0.id, $0) })
            } else { products = [:] }
            let asked = sessionNumber
            let answer = try await fetchAccount()
            if asked == sessionNumber { account = answer }
        } catch {
            configuration = nil
            products = [:]
            message = String(localized: "Couldn’t load purchases. Check your connection and try again.")
        }
    }

    func recover() async {
        start()
        guard !recovering, !busy else { return }
        recovering = true
        defer { recovering = false }
        await load()
        guard configuration != nil else { return }
        for await result in StoreKit.Transaction.unfinished {
            do { try await deliver(result) }
            catch { message = String(localized: "A purchase is waiting to sync. Tap Restore purchases to retry.") }
        }
        for await result in StoreKit.Transaction.currentEntitlements {
            do { try await deliver(result) }
            catch { message = String(localized: "Your plan could not sync. Tap Restore purchases to retry.") }
        }
    }

    func purchase(offer: String, refill: Bool) async {
        guard !busy, !recovering, available, let product = product(for: offer, refill: refill), !awaitingDelivery.contains(product.id) else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            let latest: SenkoBillingAccount = try await SenkoAPIClient.get("v1/billing/account")
            guard let id = latest.accountId, let token = UUID(uuidString: id) else { throw SenkoAccountError.invalidResponse }
            switch try await product.purchase(options: [.appAccountToken(token)]) {
            case .success(let result):
                awaitingDelivery.insert(product.id)
                do {
                    try await deliver(result)
                    try? await SenkoSessionStore.shared.activate()
                    message = String(localized: "Your purchase is ready to use.")
                } catch {
                    message = String(localized: "Your purchase is waiting for verification; don’t buy it again. Tap Restore purchases to retry.")
                }
            case .pending:
                message = String(localized: "Your purchase is awaiting approval. Senko will add it automatically when Apple confirms it.")
            case .userCancelled: break
            @unknown default:
                message = String(localized: "Your purchase hasn’t completed. Please try again.")
            }
        } catch StoreKitError.userCancelled {
        } catch {
            message = String(localized: "The purchase couldn’t complete. Check your connection and try again.")
        }
    }

    func restore() async {
        guard !busy, !recovering else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            if configuration == nil { await load() }
            guard configuration != nil else { throw SenkoAccountError.unavailable }
            try await AppStore.sync()
            // Restore subscriptions first to anchor the account; finished consumables
            // recover only the unspent server balance, never a second grant.
            for await result in StoreKit.Transaction.currentEntitlements { try await deliver(result) }
            for await result in StoreKit.Transaction.all {
                guard case .verified(let transaction) = result, transaction.productType == .consumable else { continue }
                try await deliver(result)
            }
            let asked = sessionNumber
            let answer = try await fetchAccount()
            if asked == sessionNumber { account = answer }
            try? await SenkoSessionStore.shared.activate()
            message = String(localized: "Purchases synced. Your plan and remaining refill balance are up to date.")
        } catch StoreKitError.userCancelled {
        } catch {
            message = String(localized: "Couldn’t restore purchases. Check your connection and try again.")
        }
    }

    private func deliver(_ result: VerificationResult<StoreKit.Transaction>) async throws {
        guard case .verified(let transaction) = result else { throw SenkoAccountError.invalidResponse }
        if configuration == nil { await load() }
        guard let configuration else { throw SenkoAccountError.unavailable }
        guard configuration.ids.contains(transaction.productID) else { return }
        awaitingDelivery.insert(transaction.productID)
        let asked = sessionNumber
        let delivered = try await SenkoPurchaseDelivery.deliver {
            try await SenkoAPIClient.restorePurchase(result.jwsRepresentation)
        } finish: {
            await transaction.finish()
        }
        if asked == sessionNumber { account = delivered }
        awaitingDelivery.remove(transaction.productID)
    }
}
