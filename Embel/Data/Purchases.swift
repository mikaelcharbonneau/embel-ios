import Foundation
import Observation
import StoreKit

/// The plans sold through Apple In-App Purchase, in one subscription group ("Embel plans").
enum PlanProducts {
    static let pro = "com.embel.ios.pro.monthly"
    static let studio = "com.embel.ios.studio.monthly"
    static let all = [pro, studio]

    static func planId(for productId: String) -> String? {
        switch productId {
        case pro: "pro"
        case studio: "studio"
        default: nil
        }
    }

    static func productId(for planId: String) -> String? {
        switch planId {
        case "pro": pro
        case "studio": studio
        default: nil
        }
    }
}

/// Buying a plan through Apple. Every verified transaction goes to the server
/// (`POST /api/billing/apple/transactions`) and is finished only once the server answered for good,
/// so a purchase made offline or during an outage is sent again later instead of being lost.
@MainActor
@Observable
final class Purchases: PlanStore {
    enum Outcome {
        case recorded(BillingSummary)
        /// Ask to Buy and other approvals: the plan starts once approved.
        case pending
        case cancelled
    }

    enum PurchaseError: Error {
        case unverified
        case noWorkspace
        case notOnSale
    }

    /// The App Store's products by plan id ("pro", "studio"); empty until loaded.
    private(set) var products: [String: Product] = [:]
    private(set) var productsFailed = false
    /// Counts what the server recorded outside a screen's own purchase (a renewal, an approval), for any
    /// workspace, so Plans knows when to read its own again.
    private(set) var recordings = 0
    /// Purchases Apple confirmed that the server hasn't recorded yet, by transaction id. While any
    /// wait, Plans offers Restore purchases instead of buying again.
    private(set) var unrecorded: Set<UInt64> = []
    @ObservationIgnored private var api: EmbelWebAPI?
    @ObservationIgnored private var listener: Task<Void, Never>?

    /// Starts listening for transactions, for as long as someone is signed in, and sends the ones
    /// left unfinished last time.
    func start(api: EmbelWebAPI) {
        self.api = api
        listener?.cancel()
        listener = Task { [weak self] in
            for await result in Transaction.unfinished { await self?.handle(result) }
            for await result in Transaction.updates { await self?.handle(result) }
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        api = nil
    }

    func loadProducts() async {
        guard products.isEmpty else { return }
        do {
            let loaded = try await Product.products(for: PlanProducts.all)
            var byPlan: [String: Product] = [:]
            for product in loaded {
                if let plan = PlanProducts.planId(for: product.id) { byPlan[plan] = product }
            }
            products = byPlan
            productsFailed = byPlan.isEmpty
            if byPlan.isEmpty { Log.purchases.error("The App Store returned none of the plans") }
        } catch {
            Log.purchases.error("The plans could not be read from the App Store: \(Log.summary(of: error), privacy: .public)")
            productsFailed = true
        }
    }

    /// The two plans are one subscription group, in which an Apple account has one subscription: the last
    /// one it bought, whether it still runs or not.
    func applePlan() async throws -> ApplePlan? {
        await loadProducts()
        guard let subscription = products.values.first?.subscription else { throw PurchaseError.notOnSale }
        let plans = try await subscription.status.compactMap { status -> (bought: Date, plan: ApplePlan)? in
            guard case .verified(let transaction) = status.transaction, transaction.ownershipType == .purchased
            else { return nil }
            return (transaction.purchaseDate, ApplePlan(
                originalId: String(transaction.originalID),
                workspaceId: transaction.appAccountToken?.uuidString.lowercased(),
                running: [.subscribed, .inGracePeriod, .inBillingRetryPeriod].contains(status.state)
            ))
        }
        return plans.max { $0.bought < $1.bought }?.plan
    }

    /// Buys a plan for a workspace. The workspace id travels with the purchase as its app account
    /// token, so a transaction that arrives later still names the workspace it pays for.
    func buy(_ plan: String, workspaceId: String) async throws -> Outcome {
        guard let product = products[plan] else { throw PurchaseError.notOnSale }
        guard let token = UUID(uuidString: workspaceId) else { throw PurchaseError.noWorkspace }
        switch try await product.purchase(options: [.appAccountToken(token)]) {
        case .success(let result):
            guard case .verified(let transaction) = result else { throw PurchaseError.unverified }
            return .recorded(try await record(transaction, jws: result.jwsRepresentation, workspaceId: workspaceId))
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// Restore purchases: syncs with the App Store, then sends every current plan to the server.
    func restore(workspaceId: String) async throws -> BillingSummary? {
        try await AppStore.sync()
        var latest: BillingSummary?
        var firstFailure: Error?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, PlanProducts.planId(for: transaction.productID) != nil
            else { continue }
            let target = transaction.appAccountToken?.uuidString.lowercased() ?? workspaceId
            do {
                latest = try await record(transaction, jws: result.jwsRepresentation, workspaceId: target)
            } catch {
                Log.purchases.error("A restored purchase was not recorded: \(Log.summary(of: error), privacy: .public)")
                firstFailure = firstFailure ?? error
            }
        }
        if latest == nil, let firstFailure { throw firstFailure }
        return latest
    }

    private func record(_ transaction: Transaction, jws: String, workspaceId: String) async throws -> BillingSummary {
        guard let api else {
            unrecorded.insert(transaction.id)
            throw AppleTransactionFailure(status: nil, code: nil)
        }
        do {
            let billing = try await api.recordAppleTransaction(jws, workspaceId: workspaceId)
            await transaction.finish()
            unrecorded.remove(transaction.id)
            return billing
        } catch let failure as AppleTransactionFailure {
            if failure.definite {
                await transaction.finish()
                unrecorded.remove(transaction.id)
            } else {
                unrecorded.insert(transaction.id)
            }
            throw failure
        } catch {
            unrecorded.insert(transaction.id)
            throw error
        }
    }

    /// A transaction that arrived by itself (a renewal, an approved Ask to Buy, one left unfinished).
    /// Without a workspace token it can't be placed, so it stays for Restore purchases.
    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else {
            Log.purchases.error("A transaction failed Apple's verification and was left alone")
            return
        }
        guard let token = transaction.appAccountToken else {
            Log.purchases.notice("A transaction names no workspace; it waits for Restore purchases")
            return
        }
        do {
            _ = try await record(transaction, jws: result.jwsRepresentation, workspaceId: token.uuidString.lowercased())
            recordings += 1
        } catch {
            // `record` keeps what the server hasn't taken in `unrecorded`, so Plans offers Restore
            // purchases, and StoreKit hands the transaction over again the next time the app opens.
            Log.purchases.error("A purchase was not recorded yet: \(Log.summary(of: error), privacy: .public)")
        }
    }
}
