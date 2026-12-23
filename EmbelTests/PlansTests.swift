import Foundation
import Testing
@testable import Embel

/// The App Store as a test needs it: it says which plan the Apple account has, and counts what is bought.
@MainActor
private final class FakeStore: PlanStore {
    var plan: Result<ApplePlan?, any Error> = .success(nil)
    var outcome: Result<Purchases.Outcome, any Error> = .success(.cancelled)
    var restored: Result<BillingSummary?, any Error> = .success(nil)
    /// What happens while Apple's sheet is open.
    var meanwhile: () async -> Void = {}
    private(set) var bought: [String] = []

    func applePlan() async throws -> ApplePlan? { try plan.get() }

    func buy(_ plan: String, workspaceId: String) async throws -> Purchases.Outcome {
        bought.append("\(plan) for \(workspaceId)")
        await meanwhile()
        return try outcome.get()
    }

    func restore(workspaceId: String) async throws -> BillingSummary? { try restored.get() }
}

private enum Answer {
    /// The person's workspaces: "w1" Harbor, "w2" Night Owl. They are in `current`.
    static func workspaces(current: String = "w1", role: String = "owner", ids: [String] = ["w1", "w2"]) -> StubServer.Reply {
        let rows = ids.map {
            #"{"id": "\#($0)", "name": "\#($0 == "w1" ? "Harbor" : "Night Owl")", "role": "\#(role)", "first": \#($0 == "w1"), "memberCount": 1}"#
        }
        return .json(#"{"workspaceId": "\#(current)", "workspaces": [\#(rows.joined(separator: ","))]}"#)
    }

    static func billingText(_ plan: String = "free", store: String? = nil, original: String? = nil, next: String? = nil) -> String {
        let subscription = store.map { _ in
            """
            {"planId": "\(plan)", "status": "active", "cancelAtPeriodEnd": false, "currentPeriodEnd": "2027-01-23T00:00:00Z",
             "pendingPlanId": \(next.map { "\"\($0)\"" } ?? "null"), "appleOriginalTransactionId": \(original.map { "\"\($0)\"" } ?? "null")}
            """
        }
        return """
        {"billing": {"planId": "\(plan)", "balance": 30, "periodEnd": "2027-01-23T00:00:00Z",
         "subscription": \(subscription ?? "null"), "store": \(store.map { "\"\($0)\"" } ?? "null")}}
        """
    }

    static func billing(_ plan: String = "free", store: String? = nil, original: String? = nil, next: String? = nil) -> StubServer.Reply {
        .json(billingText(plan, store: store, original: original, next: next))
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
        let server = StubServer(replies: [Answer.workspaces(), Answer.billing()] + change.replies)
        let api = server.api()
        await model.load(using: api, from: store)
        #expect(model.sells("pro"))

        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem(change.says))
        #expect(model.buying == nil)
    }

    @Test("A plan that was bought on another device meanwhile isn't bought again", arguments: [
        ("pro", nil), ("studio", "pro"),
    ] as [(String, String?)])
    func alreadyThere(current: String, next: String?) async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing(current, store: "apple", original: "100", next: next))
        store.plan = .success(ApplePlan(originalId: "100", workspaceId: "w1", running: true))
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
        #expect(model.message == .problem("Your plan couldn’t be checked, so nothing was charged. Check your connection and try again."))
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
        Account(name: "its plan ended here", plan: ApplePlan(originalId: "100", workspaceId: "W1", running: false), obstacle: nil),
        Account(name: "it pays for Night Owl", plan: ApplePlan(originalId: "100", workspaceId: "w2", running: true),
                obstacle: .tiedToAnotherWorkspace("Night Owl")),
        Account(name: "it paid for Night Owl", plan: ApplePlan(originalId: "100", workspaceId: "w2", running: false),
                obstacle: .tiedToAnotherWorkspace("Night Owl")),
        Account(name: "it pays for a workspace of someone else", plan: ApplePlan(originalId: "100", workspaceId: "w9", running: true),
                obstacle: .tiedToAnotherWorkspace(nil)),
        Account(name: "it paid for a workspace that is gone", plan: ApplePlan(originalId: "100", workspaceId: "w9", running: false),
                obstacle: nil),
        Account(name: "it pays for this one", billing: Answer.billing("pro", store: "apple", original: "100"),
                plan: ApplePlan(originalId: "100", workspaceId: "w1", running: true), obstacle: nil),
        Account(name: "another one pays for this one", billing: Answer.billing("pro", store: "apple", original: "100"),
                plan: ApplePlan(originalId: "200", workspaceId: "w1", running: false), obstacle: .paidByAnotherAppleAccount),
        Account(name: "another one pays, and this one never did", billing: Answer.billing("pro", store: "apple", original: "100"),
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
        #expect(Array(askedBefore.suffix(2)) == ["GET /api/workspaces", "GET /api/billing"])
        #expect(model.billing?.currentPlanId == "pro")
        #expect(model.message == .notice("Thank you. This workspace’s Pro plan is active."))
        #expect(model.obstacle == nil)
    }

    @Test("Switching to the smaller plan says when it starts, not that the larger one was bought")
    func smallerPlan() async throws {
        let studio = Answer.billing("studio", store: "apple", original: "100")
        let server = StubServer(Answer.workspaces(), studio, Answer.workspaces(), studio)
        let api = server.api()
        store.plan = .success(ApplePlan(originalId: "100", workspaceId: "w1", running: true))
        await model.load(using: api, from: store)
        store.outcome = .success(.recorded(try Answer.summary("studio")))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(bought)
        #expect(model.message == .notice("Done. This workspace moves to Pro when the current month ends."))
    }

    @Test("When the App Store is late to know a plan just bought, it isn't said to be someone else's")
    func appStoreLate() async throws {
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing("pro", store: "apple", original: "100")
        )
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        _ = await model.buy("pro", using: api, from: store)
        await model.load(using: api, from: store)
        #expect(model.obstacle == nil)
        #expect(model.sells("studio"))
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

    @Test("While Apple's sheet is open the page stays with the workspace that is being paid for")
    func visitMeanwhile() async throws {
        let (server, api) = await opened(then: Answer.workspaces(), Answer.billing(), Answer.workspaces(current: "w2"), Answer.billing())
        store.outcome = .success(.recorded(try Answer.summary("pro")))
        store.meanwhile = { [model, store] in await model.load(using: api, from: store) }
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.workspace?.id == "w1")
        #expect(await server.sent.count == 4)

        // Afterwards it follows, and what was said about the last workspace goes.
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

        store.plan = .success(ApplePlan(originalId: "100", workspaceId: "w1", running: true))
        await model.load(using: api, from: store)
        #expect(model.message == nil)
        #expect(model.billing?.currentPlanId == "pro")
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

    @Test("Restoring says what it found")
    func restoring() async throws {
        _ = await opened()
        await model.restore(from: store)
        #expect(model.message == .notice("This Apple ID has no Embel plan to restore."))
        store.restored = .success(try Answer.summary("pro"))
        await model.restore(from: store)
        #expect(model.message == .notice("Your purchases are restored."))
        store.restored = .failure(URLError(.notConnectedToInternet))
        await model.restore(from: store)
        #expect(model.message == .problem("Purchases couldn’t be restored. Check your connection and try again."))
    }
}
