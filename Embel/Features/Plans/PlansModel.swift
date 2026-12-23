import Foundation
import Observation

/// This Apple account's own Embel plan. Apple keeps one per account, whichever workspace it was bought
/// for, and still knows it after it ended.
struct ApplePlan: Equatable, Sendable {
    /// Apple's id for the subscription, its first transaction's. The server knows the plan by it too.
    let originalId: String
    /// The workspace it was last bought for; nil when no purchase ever named one.
    let workspaceId: String?
    /// Apple charges for it, or is trying to.
    let running: Bool
    /// "pro" or "studio"; nil for one this version of the app doesn't know.
    let current: String?
    /// The plan it renews as; nil when it won't renew.
    var next: String?

    func isFor(_ workspace: WorkspaceSummary) -> Bool { workspaceId?.lowercased() == workspace.id.lowercased() }
}

/// What is known of this Apple account.
enum AppleAccount: Equatable {
    case notAskedYet
    case noPlan
    case plan(ApplePlan)
}

/// What Plans needs from the App Store (`Purchases`; tests answer in its place).
@MainActor
protocol PlanStore {
    /// This Apple account's plan, asked again each time; nil when it never had one.
    func applePlan() async throws -> ApplePlan?
    func buy(_ plan: String, workspaceId: String) async throws -> Purchases.Outcome
    func restore(workspaceId: String) async throws -> Purchases.Restored?
}

/// Why a plan can't be bought from the App Store for a workspace: what the server would refuse
/// (`billing_apply_apple_transaction` in the web app's database), or what would be paid twice.
enum PlanObstacle: Equatable {
    case notOwner
    case paysOnWebsite
    case paysThroughGoogle
    /// A way to pay that this version of the app doesn't know.
    case paysElsewhere
    case paidByAnotherAppleAccount
    /// This Apple account pays for the workspace, and the server has no plan there: it refused the
    /// purchase, or hasn't heard of it.
    case notAddedYet
    /// This Apple account's plan is another workspace's: its name, when the person is in it.
    case tiedToAnotherWorkspace(String?, running: Bool)

    init?(
        workspace: WorkspaceSummary, billing: BillingSummary, account: AppleAccount, workspaces: [WorkspaceSummary]
    ) {
        guard workspace.isOwner else { self = .notOwner; return }
        switch billing.store {
        case nil:
            guard case .plan(let plan) = account else { return nil }
            if plan.isFor(workspace) {
                guard plan.running else { return nil }
                self = .notAddedYet
            } else if plan.workspaceId != nil || plan.running {
                // The server keeps an Apple account's plan with the workspace it paid for, also after it
                // ended: buying again would pay for that one. Only when that workspace was deleted would
                // the server take it, and the app can't tell that from one the person isn't in.
                self = .tiedToAnotherWorkspace(workspaces.first(where: plan.isFor)?.name, running: plan.running)
            } else {
                return nil
            }
        case "apple":
            // Switching plans changes the subscription of the account that pays. From another account
            // it would be a second one, paid beside the first.
            guard let paying = billing.subscription?.appleOriginalTransactionId else { return nil }
            switch account {
            case .notAskedYet: return nil
            case .plan(let plan) where plan.originalId == paying: return nil
            case .noPlan, .plan: self = .paidByAnotherAppleAccount
            }
        case "stripe": self = .paysOnWebsite
        case "google": self = .paysThroughGoogle
        default: self = .paysElsewhere
        }
    }

    @MainActor var message: String {
        switch self {
        case .notOwner: "Only the workspace owner can change the plan."
        case .paysOnWebsite: "This workspace pays for its plan on the Embel website. Change or cancel it there."
        case .paysThroughGoogle:
            "This workspace pays for its plan through Google Play. Change or cancel it in the Google Play Store app on the Android device that bought it."
        case .paysElsewhere: "This workspace already pays for its plan somewhere else. Change or cancel it there."
        case .paidByAnotherAppleAccount:
            "Another Apple account pays for this workspace’s plan. Change or cancel it on a device that uses that account. If it’s this one, \(Platform.tap) Restore purchases."
        case .notAddedYet:
            "Your Apple account already pays for this workspace, but Embel hasn’t added the plan yet. \(Platform.tapCapitalized) Restore purchases to add it."
        case .tiedToAnotherWorkspace(let name?, _):
            "An Apple account can pay for one Embel workspace, and yours is tied to \(name)."
        case .tiedToAnotherWorkspace(nil, running: false):
            "An Apple account can pay for one Embel workspace, and yours is tied to one you’re not in."
        case .tiedToAnotherWorkspace(nil, running: true):
            "An Apple account can pay for one Embel workspace, and yours is tied to one you’re not in. If you deleted that workspace, cancel its plan with Apple too, in \(Platform.subscriptionSettings)."
        }
    }
}

/// Plans: what a workspace pays for, and buying another plan through Apple.
///
/// Apple charges before Embel hears of a purchase, so a purchase the server refuses has been paid by
/// then. `buy` therefore asks the server and the App Store first, whatever the page showed.
@MainActor
@Observable
final class PlansModel {
    enum Message: Equatable {
        case problem(String)
        case notice(String)

        var text: String {
            switch self {
            case .problem(let text), .notice(let text): text
            }
        }
    }

    private(set) var workspace: WorkspaceSummary?
    private(set) var billing: BillingSummary?
    private(set) var loadFailed = false
    /// The plan being bought.
    private(set) var buying: String?
    private(set) var restoring = false
    /// What came of the last button.
    private(set) var message: Message?
    /// All of the person's workspaces, to name the one an Apple account is tied to.
    private var workspaces: [WorkspaceSummary] = []
    private var account = AppleAccount.notAskedYet
    /// Counts the readings of the page, so a slow one can't put back what a newer one, or a purchase,
    /// replaced.
    @ObservationIgnored private var readings = 0
    /// The page went away after the last button.
    @ObservationIgnored private var closed = false
    /// The server recorded this Apple account's plan at the last button.
    @ObservationIgnored private var recorded = false

    var isOwner: Bool { workspace?.isOwner == true }
    var busy: Bool { buying != nil || restoring }

    var obstacle: PlanObstacle? {
        guard let workspace, let billing else { return nil }
        return PlanObstacle(workspace: workspace, billing: billing, account: account, workspaces: workspaces)
    }

    /// Whether this Apple account pays for a plan of this workspace that Embel doesn't use: the workspace
    /// pays another way, or became someone else's, while the purchase was under way.
    var paysForNothing: Bool {
        guard let workspace, let billing, case .plan(let plan) = account, plan.isFor(workspace), plan.running,
              plan.next != nil, obstacle != .notAddedYet else { return false }
        guard billing.store == "apple", let paying = billing.subscription?.appleOriginalTransactionId else {
            return billing.store != "apple"
        }
        return paying != plan.originalId
    }

    static var paysForNothingNote: String {
        "Your Apple account pays for a plan for this workspace that Embel can’t use. Cancel it in \(Platform.subscriptionSettingsShort) and ask for a refund at \(AppleTransactionFailure.refunds)."
    }

    /// This Apple account's plan, when it is the one the workspace has.
    private var own: ApplePlan? {
        guard case .plan(let plan) = account, plan.originalId == billing?.subscription?.appleOriginalTransactionId
        else { return nil }
        return plan
    }

    /// The same, to say what comes next. The App Store knows at once what the person changed there, and the
    /// server hears of it later; but after a purchase the App Store can be late, and still tell the old plan.
    private var upToDate: ApplePlan? {
        guard let own, own.running, own.current == billing?.subscription?.planId else { return nil }
        return own
    }

    /// The other plan that starts when the current month ends, if one was chosen.
    var nextPlan: String? {
        guard let subscription = billing?.subscription else { return nil }
        guard let upToDate else { return subscription.pendingPlanId }
        return upToDate.next == subscription.planId ? nil : upToDate.next
    }

    /// Whether the plan stops when the current month ends.
    var ending: Bool {
        guard let subscription = billing?.subscription else { return false }
        return upToDate.map { $0.next == nil } ?? subscription.cancelAtPeriodEnd
    }

    /// Whether the plan is for sale here: a paid one, other than the current plan and the next one.
    func sells(_ plan: String) -> Bool {
        guard let billing, plan != "free", obstacle == nil else { return false }
        return plan != billing.currentPlanId && plan != nextPlan
    }

    /// Reads the plan of the workspace the person is in. After a button the page stays with the workspace
    /// the answer is about (`staying`), and while something is being bought or restored it isn't read.
    func load(using api: EmbelWebAPI?, from store: some PlanStore, staying: Bool = false) async {
        guard let api, !busy else { return }
        readings += 1
        let mine = readings
        do {
            let reading = try await read(staying ? workspace?.id : nil, using: api)
            guard mine == readings else { return }
            // The person may have come from another workspace, or from the website with another plan.
            let outdated = reading.workspace.id != workspace?.id || reading.billing.currentPlanId != billing?.currentPlanId
                || Self.passingProblems.contains { message == .problem($0) }
            if outdated, !staying { message = nil }
            show(reading)
        } catch {
            guard mine == readings, !(error is CancellationError) else { return }
            loadFailed = true
            if billing != nil, message == nil { message = .problem(Self.staleProblem) }
        }
        // The App Store can take its time, so the page doesn't wait for it. Without an answer the page
        // goes by what it knows; buying asks again. What was just recorded is known better already.
        if staying, recorded { return }
        do {
            let plan = try await store.applePlan()
            if mine == readings { heard(plan) }
        } catch {}
    }

    /// Buys a plan for the workspace on the page, unless what the server and the App Store say now
    /// stands in the way. True when both took the purchase.
    func buy(_ plan: String, using api: EmbelWebAPI?, from store: some PlanStore) async -> Bool {
        guard let api, let workspace, !busy else { return false }
        readings += 1
        buying = plan
        message = nil
        closed = false
        recorded = false
        defer { buying = nil }
        // What the person agreed to is what the page showed: from another plan it is another step.
        let shown = billing?.currentPlanId
        var forSale: Bool { sells(plan) && billing?.currentPlanId == shown }
        do {
            show(try await read(workspace.id, using: api))
        } catch is CancellationError {
            return false
        } catch WebAPIError.refused("workspace_unavailable") {
            message = .problem("This workspace isn’t available to you anymore. Nothing was charged.")
            return false
        } catch {
            message = .problem(Self.uncheckedProblem)
            return false
        }
        // What the server says holds whether the App Store answers or not.
        if forSale {
            var answered = false
            do { answered = heard(try await store.applePlan()) } catch {}
            guard answered else {
                message = .problem(Self.silentProblem)
                return false
            }
        }
        guard forSale else {
            message = .problem((obstacle?.message ?? "This workspace’s plan has changed.") + " Nothing was charged.")
            return false
        }
        // Apple's sheet would come up over another screen, and nothing would say what came of it.
        guard !closed else { return false }
        do {
            switch try await store.buy(plan, workspaceId: workspace.id) {
            case .recorded(let updated):
                billing = updated
                guard updated.store == "apple" else {
                    // The workspace came to pay another way while Apple's sheet was open, and the server
                    // took Apple's plan beside it because it knew that one already.
                    message = .problem(AppleTransactionFailure.refused(by: updated.store).message)
                    return false
                }
                know(updated, renewsAs: plan)
                // For a smaller plan Apple waits until the month that is paid for ends.
                message = .notice(updated.currentPlanId == plan
                    ? "Thank you. This workspace’s \(updated.planName) plan is active."
                    : "Done. This workspace moves to \(BillingSummary.name(of: plan)) when the current month ends.")
                return true
            case .pending:
                message = .notice(Self.waitingNotice)
            case .cancelled:
                break
            }
        } catch let failure as AppleTransactionFailure {
            message = .problem(failure.message)
        } catch Purchases.PurchaseError.unverified {
            // Apple reported a purchase the app could not verify: whether it was charged is not known here.
            message = .problem("Apple’s confirmation of this purchase couldn’t be verified, so your plan wasn’t changed. If you were charged, \(Platform.tap) Restore purchases.")
        } catch {
            message = .problem("The purchase didn’t go through. Nothing was charged. Try again.")
        }
        return false
    }

    /// Sends this Apple account's plan to the server again, for whichever workspace it was bought.
    func restore(from store: some PlanStore) async {
        guard let workspace, !busy else { return }
        readings += 1
        restoring = true
        message = nil
        recorded = false
        defer { restoring = false }
        do {
            guard let restored = try await store.restore(workspaceId: workspace.id) else {
                message = .notice("This Apple account has no Embel plan to restore.")
                return
            }
            guard restored.workspaceId.lowercased() == workspace.id.lowercased() else {
                let name = workspaces.first { $0.id.lowercased() == restored.workspaceId.lowercased() }?.name
                message = .notice("This Apple account’s plan is for \(name ?? "another workspace"), so there’s nothing to restore here.")
                return
            }
            if restored.billing.store == "apple", let subscription = restored.billing.subscription {
                know(restored.billing, renewsAs: subscription.cancelAtPeriodEnd ? nil : subscription.pendingPlanId ?? subscription.planId)
                message = .notice("Your purchases are restored.")
            }
        } catch let failure as AppleTransactionFailure {
            message = failure.restoreNotice.map(Message.notice) ?? .problem(failure.message)
        } catch Purchases.PurchaseError.paymentOverdue {
            message = .problem("The last payment through Apple didn’t go through. Updating the payment method in your Apple account keeps the plan.")
        } catch {
            message = .problem("Purchases couldn’t be restored. Check your connection and try again.")
        }
    }

    /// The person closed the page, maybe while a purchase was being checked.
    func close() {
        closed = true
    }

    /// The person is about to change the plan in Apple's own sheet.
    func clearMessage() {
        message = nil
    }

    // MARK: Reading

    private struct Reading {
        let workspace: WorkspaceSummary
        let workspaces: [WorkspaceSummary]
        let billing: BillingSummary
    }

    /// One workspace's plan: the named one's, or the one's the person is in.
    private func read(_ id: String?, using api: EmbelWebAPI) async throws -> Reading {
        let list = try await api.workspaces()
        let found = id.map { id in list.workspaces.first { $0.id.lowercased() == id.lowercased() } } ?? list.current
        guard let found else { throw WebAPIError.refused("workspace_unavailable") }
        return Reading(workspace: found, workspaces: list.workspaces, billing: try await api.billing(of: found.id))
    }

    private func show(_ reading: Reading) {
        // A plan bought through Apple since may be this account's: it isn't someone else's until the App
        // Store has answered again.
        let paying = reading.billing.subscription?.appleOriginalTransactionId
        if account == .noPlan, paying != billing?.subscription?.appleOriginalTransactionId { account = .notAskedYet }
        workspace = reading.workspace
        workspaces = reading.workspaces
        billing = reading.billing
        loadFailed = false
    }

    /// The App Store's answer. False when it can't be right: no plan, while the workspace has the one this
    /// account just paid for, is the App Store being late.
    @discardableResult
    private func heard(_ plan: ApplePlan?) -> Bool {
        if plan == nil, own != nil { return false }
        let before = account
        account = plan.map(AppleAccount.plan) ?? .noPlan
        // Approved: the page shows what came of it.
        if message == .notice(Self.waitingNotice), account != before { message = nil }
        return true
    }

    /// The server has just recorded this Apple account's plan. The App Store can be late with it.
    private func know(_ billing: BillingSummary, renewsAs next: String?) {
        guard let workspace, let subscription = billing.subscription, let paying = subscription.appleOriginalTransactionId
        else { return }
        recorded = true
        account = .plan(ApplePlan(
            originalId: paying, workspaceId: workspace.id, running: true, current: subscription.planId, next: next
        ))
    }

    private static let staleProblem = "Your plan couldn’t be refreshed. Check your connection, then open Plans again."
    private static let uncheckedProblem = "Your plan couldn’t be checked, so nothing was charged. Check your connection and try again."
    private static let silentProblem = "The App Store couldn’t say which plan your Apple account has, so nothing was charged. Check your connection and that you’re signed in to the App Store, then try again."
    /// Problems that are over once the plan could be read again.
    private static let passingProblems = [staleProblem, uncheckedProblem, silentProblem]
    private static let waitingNotice = "Waiting for approval. Your plan starts once it’s approved."

    #if DEBUG
    /// Debug builds only: no account, so a made-up Free workspace, as on the other screens.
    func loadSample() {
        workspace = WorkspaceSummary(id: ShellModel.sampleWorkspaceId, name: "Sample workspace", role: "owner", first: true, memberCount: 1)
        billing = BillingSummary(
            planId: "free", balance: 30, periodEnd: "2026-12-31T00:00:00Z", subscription: nil,
            workspace: nil, plans: nil, store: nil)
    }
    #endif
}
