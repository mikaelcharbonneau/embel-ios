import Foundation
import Observation

/// This Apple account's own Embel plan, running or ended. Apple keeps one per account, whichever
/// workspace it was bought for.
struct ApplePlan: Equatable, Sendable {
    /// Apple's id for the subscription, its first transaction's. The server knows the plan by it too.
    let originalId: String
    /// The workspace of its last purchase.
    let workspaceId: String?
    let running: Bool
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
    func restore(workspaceId: String) async throws -> BillingSummary?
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
    /// This Apple account's plan is another workspace's: its name, when the person is in it.
    case tiedToAnotherWorkspace(String?)

    init?(
        workspace: WorkspaceSummary, billing: BillingSummary, account: AppleAccount, workspaces: [WorkspaceSummary]
    ) {
        guard workspace.isOwner else { self = .notOwner; return }
        switch billing.store {
        case nil: break
        case "apple":
            // Switching plans changes the subscription of the account that pays. From another account
            // it would be a second one, paid beside the first.
            guard let paying = billing.subscription?.appleOriginalTransactionId else { return nil }
            switch account {
            case .notAskedYet: return nil
            case .plan(let plan) where plan.originalId == paying: return nil
            case .noPlan, .plan: self = .paidByAnotherAppleAccount; return
            }
        case "stripe": self = .paysOnWebsite; return
        case "google": self = .paysThroughGoogle; return
        default: self = .paysElsewhere; return
        }
        // The server keeps an Apple account's plan with the first workspace it paid for, also after it
        // ended. One that ended for a workspace the person isn't in may be free again (deleted).
        guard case .plan(let plan) = account, let id = plan.workspaceId, id.lowercased() != workspace.id.lowercased()
        else { return nil }
        let name = workspaces.first { $0.id.lowercased() == id.lowercased() }?.name
        guard plan.running || name != nil else { return nil }
        self = .tiedToAnotherWorkspace(name)
    }

    var message: String {
        switch self {
        case .notOwner: "Only the workspace owner can change the plan."
        case .paysOnWebsite: "This workspace pays for its plan on the Embel website. Change or cancel it there."
        case .paysThroughGoogle:
            "This workspace pays for its plan through Google Play. Change or cancel it in the Google Play Store app on the Android device that bought it."
        case .paysElsewhere: "This workspace already pays for its plan somewhere else. Change or cancel it there."
        case .paidByAnotherAppleAccount:
            "Another Apple account pays for this workspace’s plan. Change or cancel it on a device that uses that account. If it’s this one, \(Platform.tap) Restore purchases."
        case .tiedToAnotherWorkspace(let name):
            "An Apple account can pay for one Embel workspace, and yours is tied to \(name ?? "another one")."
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
    private(set) var message: Message?
    /// All of the person's workspaces, to name the one an Apple account is tied to.
    private var workspaces: [WorkspaceSummary] = []
    private var account = AppleAccount.notAskedYet
    /// Counts the readings of the page, so a slow one can't put back what a newer one, or a purchase,
    /// replaced.
    @ObservationIgnored private var readings = 0

    var isOwner: Bool { workspace?.isOwner == true }
    var busy: Bool { buying != nil || restoring }

    var obstacle: PlanObstacle? {
        guard let workspace, let billing else { return nil }
        return PlanObstacle(workspace: workspace, billing: billing, account: account, workspaces: workspaces)
    }

    /// Whether the plan is for sale here: a paid one, other than the current plan and the next one.
    func sells(_ plan: String) -> Bool {
        guard let billing, plan != "free", obstacle == nil else { return false }
        return plan != billing.currentPlanId && plan != billing.subscription?.pendingPlanId
    }

    /// Reads the plan of the workspace the person is in. While something is being bought or restored
    /// the page stays with the workspace that is for.
    func load(using api: EmbelWebAPI?, from store: some PlanStore) async {
        guard let api, !busy else { return }
        readings += 1
        let mine = readings
        do {
            let reading = try await read(nil, using: api)
            guard mine == readings else { return }
            show(reading)
        } catch {
            guard mine == readings, !(error is CancellationError) else { return }
            loadFailed = true
            if billing != nil, message == nil { message = .problem(Self.staleProblem) }
        }
        // The App Store can take its time, so the page doesn't wait for it. Without an answer the page
        // goes by what it knows; buying asks again.
        do {
            let plan = try await store.applePlan()
            guard mine == readings else { return }
            if let plan {
                account = .plan(plan)
            } else if account == .notAskedYet {
                account = .noPlan
            }
            // An account's plan doesn't go away: no answer after one is the App Store being late with it.
        } catch {}
    }

    /// Buys a plan for the workspace on the page, unless what the server and the App Store say now
    /// stands in the way. True when the workspace has it.
    func buy(_ plan: String, using api: EmbelWebAPI?, from store: some PlanStore) async -> Bool {
        guard let api, let workspace, !busy else { return false }
        readings += 1
        buying = plan
        message = nil
        defer { buying = nil }
        do {
            show(try await read(workspace.id, using: api))
            account = try await store.applePlan().map(AppleAccount.plan) ?? .noPlan
        } catch is CancellationError {
            return false
        } catch WebAPIError.refused("workspace_unavailable") {
            message = .problem("This workspace isn’t available to you anymore. Nothing was charged.")
            return false
        } catch {
            message = .problem("Your plan couldn’t be checked, so nothing was charged. Check your connection and try again.")
            return false
        }
        guard sells(plan) else {
            message = .problem((obstacle?.message ?? "This workspace’s plan has changed.") + " Nothing was charged.")
            return false
        }
        do {
            switch try await store.buy(plan, workspaceId: workspace.id) {
            case .recorded(let updated):
                billing = updated
                if let paying = updated.subscription?.appleOriginalTransactionId {
                    account = .plan(ApplePlan(originalId: paying, workspaceId: workspace.id, running: true))
                }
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

    func restore(from store: some PlanStore) async {
        guard let workspace, !busy else { return }
        readings += 1
        restoring = true
        message = nil
        defer { restoring = false }
        do {
            if let updated = try await store.restore(workspaceId: workspace.id) {
                if updated.store == "apple" { message = .notice("Your purchases are restored.") }
            } else {
                message = .notice("This Apple ID has no Embel plan to restore.")
            }
        } catch let failure as AppleTransactionFailure {
            message = .problem(failure.message)
        } catch {
            message = .problem("Purchases couldn’t be restored. Check your connection and try again.")
        }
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
        // What was said is about the workspace that was here, or about a plan that has started since.
        let turned = reading.workspace.id != workspace?.id
        let started = message == .notice(Self.waitingNotice) && reading.billing.currentPlanId != billing?.currentPlanId
        if turned || started || message == .problem(Self.staleProblem) { message = nil }
        workspace = reading.workspace
        workspaces = reading.workspaces
        billing = reading.billing
        loadFailed = false
    }

    private static let staleProblem = "Your plan couldn’t be refreshed. Check your connection, then open Plans again."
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
