import Foundation
import Testing
@testable import Embel

/// The App Store as a test needs it: it says which plan the Apple account has, and counts what is bought.
@MainActor
private final class FakeStore: PlanStore {
    var plan: Result<ApplePlan?, any Error> = .success(nil)
    var outcome: Result<Purchases.Outcome, any Error> = .success(.cancelled)
    var restored: Result<Purchases.Restored?, any Error> = .success(nil)
    /// What happens while the App Store is asked for the account's plan, and while its sheet is open.
    var asked: () async -> Void = {}
    var meanwhile: () async -> Void = {}
    private(set) var bought: [String] = []

    func applePlan() async throws -> ApplePlan? {
        await asked()
        return try plan.get()
    }

    func buy(_ plan: String, workspaceId: String) async throws -> Purchases.Outcome {
        bought.append("\(plan) for \(workspaceId)")
        await meanwhile()
        return try outcome.get()
    }

    func restore(workspaceId: String) async throws -> Purchases.Restored? { try restored.get() }
}

private extension ApplePlan {
    /// Plan "100", bought for Harbor unless said otherwise.
    static func pro(for workspaceId: String? = "W1", running: Bool = true, next: String? = "pro") -> ApplePlan {
        ApplePlan(originalId: "100", workspaceId: workspaceId, running: running, current: "pro", next: next)
    }

    static func studio(running: Bool = true, next: String? = "studio") -> ApplePlan {
        ApplePlan(originalId: "100", workspaceId: "W1", running: running, current: "studio", next: next)
    }
}

private enum Answer {
    /// The person's workspaces: "w1" Harbor, "w2" Night Owl. They are in `current`.
    static func workspaces(current: String = "w1", role: String = "owner", ids: [String] = ["w1", "w2"]) -> StubServer.Reply {
        let rows = ids.map {
            #"{"id": "\#($0)", "name": "\#($0 == "w1" ? "Harbor" : "Night Owl")", "role": "\#(role)", "first": \#($0 == "w1"), "memberCount": 1}"#
        }
        return .json(#"{"workspaceId": "\#(current)", "workspaces": [\#(rows.joined(separator: ","))]}"#)
    }

    static func billingText(
        _ plan: String = "free", store: String? = nil, original: String? = nil, next: String? = nil, ending: Bool = false
    ) -> String {
        let subscription = store.map { _ in
            """
            {"planId": "\(plan)", "status": "active", "cancelAtPeriodEnd": \(ending), "currentPeriodEnd": "2027-01-23T00:00:00Z",
             "pendingPlanId": \(next.map { "\"\($0)\"" } ?? "null"), "appleOriginalTransactionId": \(original.map { "\"\($0)\"" } ?? "null")}
            """
        }
        return """
        {"billing": {"planId": "\(plan)", "balance": 30, "periodEnd": "2027-01-23T00:00:00Z",
         "subscription": \(subscription ?? "null"), "store": \(store.map { "\"\($0)\"" } ?? "null")}}
        """
    }

    static func billing(
        _ plan: String = "free", store: String? = nil, original: String? = nil, next: String? = nil, ending: Bool = false
    ) -> StubServer.Reply {
        .json(billingText(plan, store: store, original: original, next: next, ending: ending))
    }

    static func summary(_ plan: String, store: String? = "apple", original: String? = "100") throws -> BillingSummary {
        struct Wrapped: Decodable { let billing: BillingSummary }
        return try JSONDecoder().decode(Wrapped.self, from: Data(billingText(plan, store: store, original: original).utf8)).billing
    }
}

/// Apple charges before Embel hears of a purchase. So whatever the page showed, nothing may be bought
/// that the server would refuse, or that would be paid twice.
@Suite("Buying a plan")
@MainActor
struct PlansTests {
    private let store = FakeStore()
    private let model = PlansModel()

    /// The page as it opened, for a Free workspace.
    private func opened(then replies: StubServer.Reply...) async -> (server: StubServer, api: EmbelWebAPI) {
        let server = StubServer(replies: [Answer.workspaces(), Answer.billing()] + replies)
        let api = server.api()
        await model.load(using: api, from: store)
        return (server, api)
    }

    @Test("The page shows the plan of the workspace it names")
    func opening() async {
        let (server, _) = await opened()
        #expect(model.workspace?.name == "Harbor")
        #expect(model.billing?.currentPlanId == "free")
        #expect(model.obstacle == nil)
        #expect(["free", "pro", "studio"].filter(model.sells) == ["pro", "studio"])
        // Without the name the server would answer for the workspace the person is in by then.
        let sent = await server.sent
        #expect(sent.map(\.line) == ["GET /api/workspaces", "GET /api/billing"])
        #expect(sent.last?.headers["X-Embel-Workspace"] == "w1")
    }

    struct Change: Sendable, CustomTestStringConvertible {
        let name: String
        let replies: [StubServer.Reply]
        let says: String
        var testDescription: String { name }
    }

    @Test("What changed since the page opened stops a purchase before Apple charges", arguments: [
        Change(name: "bought on the website", replies: [Answer.workspaces(), Answer.billing("pro", store: "stripe")],
               says: "This workspace pays for its plan on the Embel website. Change or cancel it there. Nothing was charged."),
        Change(name: "bought in the Android app", replies: [Answer.workspaces(), Answer.billing("pro", store: "google")],
               says: "This workspace pays for its plan through Google Play. Change or cancel it in the Google Play Store app on the Android device that bought it. Nothing was charged."),
        Change(name: "a way to pay this app doesn't know", replies: [Answer.workspaces(), Answer.billing("pro", store: "paddle")],
               says: "This workspace already pays for its plan somewhere else. Change or cancel it there. Nothing was charged."),
        Change(name: "handed to another owner", replies: [Answer.workspaces(role: "member"), Answer.billing()],
               says: "Only the workspace owner can change the plan. Nothing was charged."),
        Change(name: "deleted", replies: [Answer.workspaces(current: "w2", ids: ["w2"])],
               says: "This workspace isn’t available to you anymore. Nothing was charged."),
        Change(name: "left a moment ago", replies: [Answer.workspaces(), .refused(409, code: "workspace_unavailable")],
               says: "This workspace isn’t available to you anymore. Nothing was charged."),
        Change(name: "no connection", replies: [.noConnection],
               says: "Your plan couldn’t be checked, so nothing was charged. Check your connection and try again."),
        Change(name: "the plan can't be read", replies: [Answer.workspaces(), .refused(503)],
               says: "Your plan couldn’t be checked, so nothing was charged. Check your connection and try again."),
    ])
    func stops(_ change: Change) async {
        let server = StubServer(replies: [Answer.workspaces(), Answer.billing()] + change.replies + change.replies)
        let api = server.api()
        await model.load(using: api, from: store)
        #expect(model.sells("pro"))

        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem(change.says))
        #expect(model.buying == nil)

        // The page reads again after a button, and what was said must still be there then.
        await model.load(using: api, from: store, staying: true)
        #expect(model.message == .problem(change.says))
        #expect(model.workspace?.name == "Harbor")
    }

    @Test("A plan that was bought on another device meanwhile isn't bought again", arguments: [
        ("pro", nil), ("studio", "pro"),
        // Pro would now be a switch down, which is not what was pressed.
        ("studio", nil),
    ] as [(String, String?)])
    func alreadyThere(current: String, next: String?) async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing(current, store: "apple", original: "100", next: next))
        store.plan = .success(current == "pro" ? .pro() : .studio(next: next ?? "studio"))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem("This workspace’s plan has changed. Nothing was charged."))
        #expect(model.billing?.currentPlanId == current)
    }

    @Test("Without an answer from the App Store nothing is bought")
    func appStoreSilent() async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing())
        store.plan = .failure(URLError(.timedOut))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem(Self.silent))
    }

    private static let silent = "The App Store couldn’t say which plan your Apple account has, so nothing was charged. Check your connection and that you’re signed in to the App Store, then try again."

    @Test("What the server says stands in the way is said, also when the App Store doesn't answer")
    func serverFirst() async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing("pro", store: "stripe"))
        store.plan = .failure(URLError(.timedOut))
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.message == .problem("This workspace pays for its plan on the Embel website. Change or cancel it there. Nothing was charged."))
    }

    @Test("With another App Store account the page forgets what stood in the last one's way")
    func accountSwitched() async {
        store.plan = .success(.pro(for: "w2"))
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing())
        #expect(model.obstacle == .tiedToAnotherWorkspace("Night Owl", running: true))
        store.plan = .success(nil)
        await model.load(using: api, from: store)
        #expect(model.obstacle == nil)
        #expect(model.sells("pro"))
    }

    struct Account: Sendable, CustomTestStringConvertible {
        let name: String
        var billing = Answer.billing()
        let plan: ApplePlan?
        let obstacle: PlanObstacle?
        var testDescription: String { name }
    }

    @Test("An Apple account pays for one workspace, and one Apple account for a workspace", arguments: [
        Account(name: "an account without a plan", plan: nil, obstacle: nil),
        Account(name: "its plan ended here", plan: .pro(running: false), obstacle: nil),
        Account(name: "it pays here, and Embel doesn't know", plan: .pro(), obstacle: .notAddedYet),
        Account(name: "it pays for Night Owl", plan: .pro(for: "w2"), obstacle: .tiedToAnotherWorkspace("Night Owl", running: true)),
        // The server keeps the plan with the first workspace, also after it ended.
        Account(name: "it paid for Night Owl", plan: .pro(for: "w2", running: false),
                obstacle: .tiedToAnotherWorkspace("Night Owl", running: false)),
        Account(name: "it pays for a workspace of someone else", plan: .pro(for: "w9"),
                obstacle: .tiedToAnotherWorkspace(nil, running: true)),
        Account(name: "it paid for a workspace of someone else", plan: .pro(for: "w9", running: false),
                obstacle: .tiedToAnotherWorkspace(nil, running: false)),
        Account(name: "it pays, and no purchase named a workspace", plan: .pro(for: nil),
                obstacle: .tiedToAnotherWorkspace(nil, running: true)),
        Account(name: "it paid, and no purchase named a workspace", plan: .pro(for: nil, running: false), obstacle: nil),
        Account(name: "it pays for this one", billing: Answer.billing("pro", store: "apple", original: "100"), plan: .pro(), obstacle: nil),
        Account(name: "another one pays for this one", billing: Answer.billing("pro", store: "apple", original: "200"),
                plan: .pro(running: false), obstacle: .paidByAnotherAppleAccount),
        Account(name: "another one pays, and this one never did", billing: Answer.billing("pro", store: "apple", original: "200"),
                plan: nil, obstacle: .paidByAnotherAppleAccount),
    ])
    func accounts(_ account: Account) async throws {
        store.outcome = .success(.recorded(try Answer.summary("studio")))
        // The button can be pressed before the App Store has answered; buying asks it again.
        let server = StubServer(replies: [Answer.workspaces(), account.billing, Answer.workspaces(), account.billing])
        let api = server.api()
        store.plan = .failure(URLError(.timedOut))
        await model.load(using: api, from: store)
        #expect(model.sells("studio"))
        store.plan = .success(account.plan)
        let bought = await model.buy("studio", using: api, from: store)
        #expect(bought == (account.obstacle == nil))
        #expect(store.bought == (account.obstacle == nil ? ["studio for w1"] : []))
        if let obstacle = account.obstacle {
            #expect(model.message == .problem("\(obstacle.message) Nothing was charged."))
        }

        // Once it has answered, the page says so by itself.
        let page = PlansModel()
        await page.load(using: StubServer(Answer.workspaces(), account.billing).api(), from: store)
        #expect(page.obstacle == account.obstacle)
        #expect(page.sells("studio") == (account.obstacle == nil))
    }

    @Test("Until the App Store has answered, a plan paid through Apple isn't said to be someone else's")
    func accountUnknown() async {
        let server = StubServer(Answer.workspaces(), Answer.billing("pro", store: "apple", original: "100"))
        store.plan = .failure(URLError(.timedOut))
        await model.load(using: server.api(), from: store)
        #expect(model.obstacle == nil)
        #expect(model.billing?.currentPlanId == "pro")
    }

    @Test("A purchase asks first, then shows the plan the server recorded")
    func bought() async throws {
        let (server, api) = await opened(then: Answer.workspaces(), Answer.billing())
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        var askedBefore: [String] = []
        store.meanwhile = { askedBefore = await server.lines }

        let bought = await model.buy("pro", using: api, from: store)
        #expect(bought)
        #expect(store.bought == ["pro for w1"])
        // Once when the page opened, and again before Apple's sheet.
        #expect(askedBefore == ["GET /api/workspaces", "GET /api/billing", "GET /api/workspaces", "GET /api/billing"])
        #expect(model.billing?.currentPlanId == "pro")
        #expect(model.message == .notice("Thank you. This workspace’s Pro plan is active."))
        #expect(model.obstacle == nil)
    }

    @Test("Switching to the smaller plan says when it starts, not that the larger one was bought")
    func smallerPlan() async throws {
        let studio = Answer.billing("studio", store: "apple", original: "100")
        let server = StubServer(Answer.workspaces(), studio, Answer.workspaces(), studio, Answer.workspaces(), studio)
        let api = server.api()
        store.plan = .success(.studio())
        await model.load(using: api, from: store)
        store.outcome = .success(.recorded(try Answer.summary("studio")))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(bought)
        #expect(model.message == .notice("Done. This workspace moves to Pro when the current month ends."))
        #expect(model.nextPlan == "pro")
        #expect(!model.sells("pro"))

        // The page reads again at once, and the App Store may not know yet.
        await model.load(using: api, from: store, staying: true)
        #expect(model.nextPlan == "pro")
    }

    @Test("Just after a switch to the larger plan the page doesn't go back to the smaller one, though the App Store still tells it")
    func largerPlan() async throws {
        let pro = Answer.billing("pro", store: "apple", original: "100"), studio = Answer.billing("studio", store: "apple", original: "100")
        let server = StubServer(Answer.workspaces(), pro, Answer.workspaces(), pro, Answer.workspaces(), studio, Answer.workspaces(), studio)
        let api = server.api()
        store.plan = .success(.pro())
        await model.load(using: api, from: store)
        store.outcome = .success(.recorded(try Answer.summary("studio")))
        let bought = await model.buy("studio", using: api, from: store)
        #expect(bought)
        for staying in [true, false] {
            await model.load(using: api, from: store, staying: staying)
            #expect(model.nextPlan == nil)
            #expect(!model.ending)
            #expect(model.sells("pro"))
        }
    }

    struct Coming: Sendable, CustomTestStringConvertible {
        let name: String
        var billing = Answer.billing("studio", store: "apple", original: "100")
        /// What the App Store says the plan renews as; nil when it won't.
        let renewsAs: String?
        var running = true
        let next: String?
        let ending: Bool
        var testDescription: String { name }
    }

    @Test("What comes after this month is as the App Store has it, which knows before the server", arguments: [
        Coming(name: "it renews", renewsAs: "studio", next: nil, ending: false),
        Coming(name: "switched to the smaller plan", renewsAs: "pro", next: "pro", ending: false),
        Coming(name: "cancelled a moment ago", renewsAs: nil, next: nil, ending: true),
        Coming(name: "a cancelled plan bought again", billing: Answer.billing("studio", store: "apple", original: "100", ending: true),
               renewsAs: "studio", next: nil, ending: false),
        Coming(name: "a switch taken back", billing: Answer.billing("studio", store: "apple", original: "100", next: "pro"),
               renewsAs: "studio", next: nil, ending: false),
        Coming(name: "bought again, and the App Store still tells of the ended one", renewsAs: nil, running: false, next: nil, ending: false),
        // Another account's plan says nothing about this workspace.
        Coming(name: "another Apple account pays", billing: Answer.billing("studio", store: "apple", original: "200", next: "pro"),
               renewsAs: nil, next: "pro", ending: false),
        Coming(name: "the website pays", billing: Answer.billing("studio", store: "stripe", ending: true),
               renewsAs: "pro", next: nil, ending: true),
    ])
    func coming(_ coming: Coming) async {
        store.plan = .success(.studio(running: coming.running, next: coming.renewsAs))
        await model.load(using: StubServer(Answer.workspaces(), coming.billing).api(), from: store)
        #expect(model.nextPlan == coming.next)
        #expect(model.ending == coming.ending)
    }

    @Test("When the App Store is late to know a plan just bought, it isn't said to be someone else's, nor bought again")
    func appStoreLate() async throws {
        let pro = Answer.billing("pro", store: "apple", original: "100")
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), pro, Answer.workspaces(), pro
        )
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        _ = await model.buy("pro", using: api, from: store)
        await model.load(using: api, from: store)
        #expect(model.obstacle == nil)
        #expect(model.sells("studio"))

        let again = await model.buy("studio", using: api, from: store)
        #expect(!again)
        #expect(store.bought == ["pro for w1"])
        #expect(model.message == .problem(Self.silent))
        #expect(model.obstacle == nil)
    }

    @Test("A plan this account bought on another device isn't said to be someone else's before the App Store answers")
    func boughtElsewhere() async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing("pro", store: "apple", original: "100"))
        #expect(model.obstacle == nil)
        var said: PlanObstacle?
        store.asked = { [model] in said = model.obstacle }
        store.plan = .success(.pro())
        await model.load(using: api, from: store)
        #expect(said == nil)
        #expect(model.billing?.currentPlanId == "pro")
        #expect(model.obstacle == nil)
    }

    @Test("Closing the page while a purchase is being checked stops it before Apple's sheet opens")
    func closedMeanwhile() async throws {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing())
        store.asked = { [model] in model.close() }
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought.isEmpty)
        #expect(model.message == nil)
        #expect(!model.busy)

        // Back on the page, the button works again.
        store.asked = {}
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        let again = await model.buy("pro", using: api, from: store)
        #expect(again)
    }

    @Test("A reading that was on its way doesn't put the old plan back after a purchase")
    func slowReading() async throws {
        let server = HeldServer()
        let api = server.api()
        guard case .answer(_, let list) = Answer.workspaces() else { return }
        let workspaces = String(decoding: list, as: UTF8.self)
        async let first: Void = model.load(using: api, from: store)
        await server.answer(0, workspaces)
        await server.answer(1, Answer.billingText())
        await first

        async let slow: Void = model.load(using: api, from: store)
        await server.answer(2, workspaces)
        await server.arrived(4)
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        async let buying = model.buy("pro", using: api, from: store)
        await server.answer(4, workspaces)
        await server.answer(5, Answer.billingText())
        let bought = await buying
        #expect(bought)
        await server.answer(3, Answer.billingText())
        await slow
        #expect(model.billing?.currentPlanId == "pro")
    }

    @Test("The page stays with the workspace that is being paid for until the next visit")
    func movedMeanwhile() async throws {
        let (server, api) = await opened(
            then: Answer.workspaces(current: "w2"), Answer.billing(),
            Answer.workspaces(current: "w2"), Answer.billing("pro", store: "apple", original: "100"),
            Answer.workspaces(current: "w2"), Answer.billing()
        )
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        store.meanwhile = { [model, store] in await model.load(using: api, from: store) }
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.workspace?.id == "w1")
        #expect(await server.sent.count == 4)

        // The page reads again after the purchase, and the thank-you is still there.
        await model.load(using: api, from: store, staying: true)
        #expect(model.workspace?.id == "w1")
        #expect(model.message == .notice("Thank you. This workspace’s Pro plan is active."))

        // On the next visit it follows the person, and what was said about the last workspace goes.
        await model.load(using: api, from: store)
        #expect(model.workspace?.id == "w2")
        #expect(model.message == nil)
    }

    @Test("Closing Apple's sheet says nothing; a purchase that needs approval says so until the plan starts")
    func notBought() async {
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing(),
            Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing("pro", store: "apple", original: "100")
        )
        let cancelled = await model.buy("pro", using: api, from: store)
        #expect(!cancelled)
        #expect(model.message == nil)

        store.outcome = .success(.pending)
        let pending = await model.buy("pro", using: api, from: store)
        #expect(!pending)
        #expect(model.message == .notice("Waiting for approval. Your plan starts once it’s approved."))
        await model.load(using: api, from: store)
        #expect(model.message != nil)

        store.plan = .success(.pro())
        await model.load(using: api, from: store)
        #expect(model.message == nil)
        #expect(model.billing?.currentPlanId == "pro")
        #expect(model.obstacle == nil)
    }

    @Test("What the server refuses all the same says what to do about the payment")
    func refusedAfterwards() async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing())
        let failure = AppleTransactionFailure(status: 409, code: "billing_active_stripe")
        store.outcome = .failure(failure)
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(model.message == .problem(failure.message))
        #expect(failure.message.contains("ask for a refund at reportaproblem.apple.com"))
    }

    @Test("A purchase recorded beside another way of paying isn't said to have gone well", arguments: ["stripe", "google"])
    func paidTwice(other: String) async throws {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing())
        // The server takes a plan it knew already without looking at the other ones.
        store.plan = .success(.pro(running: false))
        store.outcome = .success(.recorded(try Answer.summary("pro", store: other, original: nil)))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought == ["pro for w1"])
        #expect(model.message == .problem(AppleTransactionFailure.refused(by: other).message))
        #expect(model.message?.text.contains("ask for a refund at reportaproblem.apple.com") == true)
    }

    struct Wasted: Sendable, CustomTestStringConvertible {
        let name: String
        var role = "owner"
        var billing = Answer.billing("pro", store: "stripe")
        var plan = ApplePlan.pro()
        let wasted: Bool
        var testDescription: String { name }
    }

    @Test("When Apple charges for a plan that Embel doesn't use, the page says so, whenever it is opened", arguments: [
        Wasted(name: "the website pays", wasted: true),
        Wasted(name: "Google pays", billing: Answer.billing("pro", store: "google"), wasted: true),
        Wasted(name: "another Apple account pays", billing: Answer.billing("pro", store: "apple", original: "200"), wasted: true),
        Wasted(name: "handed to someone else before it was approved", role: "member", billing: Answer.billing(), wasted: true),
        Wasted(name: "handed to someone else, who uses it", role: "member",
               billing: Answer.billing("pro", store: "apple", original: "100"), wasted: false),
        Wasted(name: "it pays for the workspace", billing: Answer.billing("pro", store: "apple", original: "100"), wasted: false),
        Wasted(name: "Restore purchases can still add it", billing: Answer.billing(), wasted: false),
        Wasted(name: "cancelled already", plan: .pro(next: nil), wasted: false),
        Wasted(name: "ended", plan: .pro(running: false), wasted: false),
        Wasted(name: "it is for another workspace", plan: .pro(for: "w2"), wasted: false),
    ])
    func wasted(_ wasted: Wasted) async {
        store.plan = .success(wasted.plan)
        await model.load(using: StubServer(Answer.workspaces(role: wasted.role), wasted.billing).api(), from: store)
        #expect(model.paysForNothing == wasted.wasted)
    }

    @Test("A purchase approved after the workspace changed hands isn't said to be waiting anymore")
    func approvedTooLate() async {
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(role: "member"), Answer.billing()
        )
        store.outcome = .success(.pending)
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.message != nil)
        store.plan = .success(.pro())
        await model.load(using: api, from: store)
        #expect(model.message == nil)
        #expect(model.paysForNothing)
    }

    @Test("A plan that can't be read again stays, and the page says it may be out of date until it can")
    func stale() async {
        let (_, api) = await opened(then: .noConnection, Answer.workspaces(), Answer.billing("pro", store: "stripe"))
        await model.load(using: api, from: store)
        #expect(model.billing?.currentPlanId == "free")
        #expect(model.message == .problem("Your plan couldn’t be refreshed. Check your connection, then open Plans again."))

        await model.load(using: api, from: store)
        #expect(model.message == nil)
        #expect(model.obstacle == .paysOnWebsite)
        #expect(!model.sells("studio"))
    }

    @Test("Once the plan can be read again, the page doesn't go on saying it couldn't be checked")
    func checkedAgain() async {
        let (_, api) = await opened(then: .noConnection, Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing())
        _ = await model.buy("pro", using: api, from: store)
        await model.load(using: api, from: store, staying: true)
        #expect(model.message == .problem("Your plan couldn’t be checked, so nothing was charged. Check your connection and try again."))
        await model.load(using: api, from: store)
        #expect(model.message == nil)
    }

    @Test("Restoring says what it found")
    func restoring() async throws {
        _ = await opened()
        await model.restore(from: store)
        #expect(model.message == .notice("This Apple account has no Embel plan to restore."))
        store.restored = .success(.init(workspaceId: "W1", billing: try Answer.summary("pro")))
        await model.restore(from: store)
        #expect(model.message == .notice("Your purchases are restored."))
        store.restored = .failure(URLError(.notConnectedToInternet))
        await model.restore(from: store)
        #expect(model.message == .problem("Purchases couldn’t be restored. Check your connection and try again."))
        store.restored = .failure(Purchases.PurchaseError.paymentOverdue)
        await model.restore(from: store)
        #expect(model.message == .problem("The last payment through Apple didn’t go through. Updating the payment method in your Apple account keeps the plan."))
    }

    @Test("A plan just restored is this account's, also while the App Store is late with it")
    func restoredHere() async throws {
        let pro = Answer.billing("pro", store: "apple", original: "100")
        let server = StubServer(Answer.workspaces(), pro, Answer.workspaces(), pro)
        let api = server.api()
        await model.load(using: api, from: store)
        #expect(model.obstacle == .paidByAnotherAppleAccount)
        store.restored = .success(.init(workspaceId: "w1", billing: try Answer.summary("pro")))
        await model.restore(from: store)
        await model.load(using: api, from: store, staying: true)
        #expect(model.obstacle == nil)
        #expect(!model.ending)
        #expect(model.message == .notice("Your purchases are restored."))
    }

    @Test("Restoring a plan of another workspace doesn't say it was restored here, nor that it should be cancelled", arguments: [
        ("w2", nil, "This Apple account’s plan is for Night Owl, so there’s nothing to restore here."),
        ("w9", nil, "This Apple account’s plan is for another workspace, so there’s nothing to restore here."),
        // Handed to someone else, who may well be using it.
        ("w2", "workspace_owner_required", "This Apple account’s plan is for a workspace you don’t own, so there’s nothing to restore here."),
        ("w9", "workspace_unavailable", "This Apple account’s plan is for a workspace you don’t own, so there’s nothing to restore here."),
        ("w1", "apple_other_workspace", "This Apple account’s plan is for another workspace, so there’s nothing to restore here."),
    ] as [(String, String?, String)])
    func restoredElsewhere(workspaceId: String, refusal: String?, says: String) async throws {
        _ = await opened()
        store.restored = if let refusal { .failure(AppleTransactionFailure(status: 409, code: refusal)) }
            else { .success(.init(workspaceId: workspaceId, billing: try Answer.summary("pro"))) }
        await model.restore(from: store)
        #expect(model.message == .notice(says))
        #expect(model.billing?.currentPlanId == "free")
    }
}
