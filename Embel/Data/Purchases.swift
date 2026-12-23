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
        case recorded(Recorded)
        /// Ask to Buy and other approvals: the plan starts once approved.
        case pending
        case cancelled
    }

    /// A plan the server recorded: the workspace it is for, with what that one has now.
    struct Recorded {
        let workspaceId: String
        let originalId: String
        let billing: BillingSummary
    }

    enum PurchaseError: Error {
        case unverified
        case noWorkspace
        case notOnSale
        /// Apple keeps the plan going for now, but couldn't take the last payment.
        case paymentOverdue
    }

    /// The App Store's products by plan id ("pro", "studio"); empty until loaded.
    private(set) var products: [String: Product] = [:]
    private(set) var productsFailed = false
    /// Counts what the server recorded, or refused for good, outside a screen's own purchase (a renewal, an
    /// approval), for any workspace, so Plans knows when to read its own again.
    private(set) var recordings = 0
    /// Purchases Apple confirmed that the server hasn't recorded yet, by transaction id. While any
    /// wait, Plans offers Restore purchases instead of buying again.
    private(set) var unrecorded: Set<UInt64> = []
    @ObservationIgnored private var api: EmbelWebAPI?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var productRequest: Task<Void, Never>?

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

    /// Reads the products once. Plans and `applePlan` both ask when the page opens: one request answers
    /// both, and goes on when the page is closed meanwhile.
    func loadProducts() async {
        guard products.isEmpty else { return }
        if productRequest == nil {
            productRequest = Task {
                await readProducts()
                productRequest = nil
            }
        }
        await productRequest?.value
    }

    private func readProducts() async {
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
        var last: Transaction?
        var running = false
        for status in try await subscription.status {
            guard let transaction = try Self.own(status.transaction),
                  transaction.purchaseDate > last?.purchaseDate ?? .distantPast else { continue }
            last = transaction
            running = [.subscribed, .inGracePeriod, .inBillingRetryPeriod].contains(status.state)
        }
        if last == nil {
            // Developers report no status at all for people who have a plan, while their last purchase is
            // there (developer.apple.com/forums/thread/720476).
            for product in PlanProducts.all {
                guard let result = await Transaction.latest(for: product), let transaction = try Self.own(result),
                      transaction.purchaseDate > last?.purchaseDate ?? .distantPast else { continue }
                last = transaction
                running = transaction.revocationDate == nil && !Self.isOver(transaction)
            }
        }
        guard let last else { return nil }
        var token = last.appAccountToken
        if token == nil { token = await Self.lastToken(of: last.originalID) }
        return ApplePlan(originalId: String(last.originalID), workspaceId: token?.uuidString, running: running)
    }

    /// A purchase of this Apple account, not one a family member shares with it.
    private static func own(_ result: VerificationResult<Transaction>) throws -> Transaction? {
        guard case .verified(let transaction) = result else { throw PurchaseError.unverified }
        return transaction.ownershipType == .purchased ? transaction : nil
    }

    /// A plan bought again in Apple's settings can name no workspace. It is still the one it was bought
    /// for in the app, as the server knows it by its first transaction.
    private static func lastToken(of originalId: UInt64) async -> UUID? {
        var last: (token: UUID, bought: Date)?
        for await result in Transaction.all {
            guard case .verified(let transaction) = result, transaction.originalID == originalId,
                  let token = transaction.appAccountToken, transaction.purchaseDate > last?.bought ?? .distantPast
            else { continue }
            last = (token, transaction.purchaseDate)
        }
        return last?.token
    }

    /// Buys a plan for a workspace. The workspace id travels with the purchase as its app account
    /// token, so a transaction that arrives later still names the workspace it pays for.
    func buy(_ plan: String, workspaceId: String) async throws -> Outcome {
        guard let product = products[plan] else { throw PurchaseError.notOnSale }
        guard let token = UUID(uuidString: workspaceId) else { throw PurchaseError.noWorkspace }
        switch try await product.purchase(options: [.appAccountToken(token)]) {
        case .success(let result):
            guard case .verified(let transaction) = result else { throw PurchaseError.unverified }
            let now = try await take(transaction, jws: result.jwsRepresentation, workspaceId: workspaceId)
            // Developers report an old or refunded month instead of a new one, without a charge
            // (developer.apple.com/forums/thread/723126). The server tells which it is: its clock is right.
            if Self.isOver(transaction) || transaction.revocationDate != nil, !Self.has(now.billing, transaction) {
                throw PurchaseError.notOnSale
            }
            return .recorded(now)
        case .pending:
            return .pending
        case .userCancelled:
            return .cancelled
        @unknown default:
            return .cancelled
        }
    }

    /// Restore purchases: syncs with the App Store, then sends every current plan to the server.
    func restore(workspaceId: String) async throws -> Recorded? {
        var latest: Recorded?
        var firstFailure: Error?
        // Without the sync (it failed, or the person closed Apple's sign-in) what this device knows counts.
        do { try await AppStore.sync() } catch StoreKitError.userCancelled { firstFailure = CancellationError() } catch { firstFailure = error }
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, PlanProducts.planId(for: transaction.productID) != nil,
                  await !Self.isFollowed(transaction) else { continue }
            // While Apple waits for a late payment, the plan goes on after its last month.
            guard !Self.isOver(transaction) else {
                firstFailure = firstFailure ?? PurchaseError.paymentOverdue
                continue
            }
            var token = transaction.appAccountToken
            if token == nil { token = await Self.lastToken(of: transaction.originalID) }
            let target = token?.uuidString.lowercased() ?? workspaceId
            do {
                latest = try await take(transaction, jws: result.jwsRepresentation, workspaceId: target)
            } catch {
                Log.purchases.error("A restored purchase was not recorded: \(Log.summary(of: error), privacy: .public)")
                firstFailure = firstFailure ?? error
            }
        }
        if latest == nil, let firstFailure { throw firstFailure }
        if latest == nil, await retriesPayment() { throw PurchaseError.paymentOverdue }
        return latest
    }

    /// Whether Apple is trying again to take a payment. It lists no plan then, though the plan isn't over.
    private func retriesPayment() async -> Bool {
        await loadProducts()
        let statuses = try? await products.values.first?.subscription?.status
        return statuses?.contains { $0.state == .inBillingRetryPeriod } == true
    }

    /// Sends again what the server hasn't recorded. StoreKit hands it over by itself only when the app
    /// starts, which on an iPad or a Mac can be days away.
    func sendUnrecorded() async {
        let waiting = unrecorded
        guard !waiting.isEmpty else { return }
        var listed: Set<UInt64> = []
        for await result in Transaction.unfinished {
            listed.insert(result.unsafePayloadValue.id)
            await handle(result)
        }
        // The rest was finished long ago: a month that Apple handed back for a switch, or that was sent to
        // be restored. The server has it, so nothing is left to send.
        if !Task.isCancelled { unrecorded.subtract(waiting.subtracting(listed)) }
    }

    /// Sends a transaction to the server, unless the workspace has its plan already and the server couldn't
    /// use this one:
    /// - For a smaller plan Apple hands back the month it has charged for. While a payment is late that month
    ///   is over, and the server would take it for the end of the plan.
    /// - A plan bought again in Apple's settings can name no workspace, and the server refuses that.
    private func take(_ transaction: Transaction, jws: String, workspaceId: String) async throws -> Recorded {
        func recorded(_ billing: BillingSummary) -> Recorded {
            Recorded(workspaceId: workspaceId, originalId: String(transaction.originalID), billing: billing)
        }
        if Self.isOver(transaction) || transaction.appAccountToken == nil {
            guard let api else { throw AppleTransactionFailure(status: nil, code: nil) }
            let billing: BillingSummary
            do {
                billing = try await api.billing(of: workspaceId)
            } catch WebAPIError.refused("workspace_unavailable") {
                throw AppleTransactionFailure(status: 409, code: "workspace_unavailable")
            } catch {
                throw AppleTransactionFailure(status: nil, code: nil)
            }
            if Self.has(billing, transaction) {
                await transaction.finish()
                return recorded(billing)
            }
        }
        return recorded(try await record(transaction, jws: jws, workspaceId: workspaceId))
    }

    /// Whether this transaction's plan is the one a workspace has.
    private static func has(_ billing: BillingSummary, _ transaction: Transaction) -> Bool {
        billing.subscription?.appleOriginalTransactionId == String(transaction.originalID)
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

    private static func isOver(_ transaction: Transaction) -> Bool {
        transaction.expirationDate.map { $0 <= .now } ?? false
    }

    /// Whether Apple has charged for a later month since, of either plan.
    private static func isFollowed(_ transaction: Transaction) async -> Bool {
        for product in PlanProducts.all {
            guard case .verified(let last)? = await Transaction.latest(for: product) else { continue }
            if last.originalID == transaction.originalID, last.purchaseDate > transaction.purchaseDate { return true }
        }
        return false
    }

    /// What to do with a transaction that arrived by itself.
    enum Arrival: Equatable {
        case send(workspaceId: String)
        /// It names no workspace, so it can't be placed.
        case wait
        /// It says nothing about what is paid now.
        case past
    }

    /// On a new device, or after some months away from the app, every renewal since arrives at once. The
    /// server sees one at a time, and would take an older one for the end of the plan, so only the last is
    /// sent. Apple can renew a day early: then the last two are both running.
    /// - Parameters:
    ///   - followed: Apple has charged for a later month since.
    ///   - upgraded: a larger plan took its place.
    nonisolated static func arrival(
        expires: Date?, followed: Bool, upgraded: Bool, workspace: UUID?, now: Date = .now
    ) -> Arrival {
        if followed || upgraded { return .past }
        if let expires, expires <= now { return .past }
        return workspace.map { .send(workspaceId: $0.uuidString.lowercased()) } ?? .wait
    }

    /// A transaction that arrived by itself (a renewal, an approved Ask to Buy, one left unfinished).
    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else {
            Log.purchases.error("A transaction failed Apple's verification and was left alone")
            return
        }
        switch await Self.arrival(
            expires: transaction.expirationDate, followed: Self.isFollowed(transaction),
            upgraded: transaction.isUpgraded, workspace: transaction.appAccountToken
        ) {
        case .past:
            await transaction.finish()
            unrecorded.remove(transaction.id)
        case .wait:
            Log.purchases.notice("A transaction names no workspace and was left alone")
        case .send(let workspaceId):
            await send(transaction, jws: result.jwsRepresentation, workspaceId: workspaceId)
        }
    }

    private func send(_ transaction: Transaction, jws: String, workspaceId: String) async {
        do {
            _ = try await record(transaction, jws: jws, workspaceId: workspaceId)
            recordings += 1
        } catch {
            // Refused for good, although Apple charged for it: Plans reads again, and says so when Apple
            // goes on charging (`paysForNothing`). Otherwise `record` keeps it in `unrecorded`, and it is
            // sent again on the next visit to Plans or start of the app.
            if (error as? AppleTransactionFailure)?.definite == true { recordings += 1 }
            Log.purchases.error("A purchase was not recorded: \(Log.summary(of: error), privacy: .public)")
        }
    }
}
