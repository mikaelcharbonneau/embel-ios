import Foundation
import Testing
@testable import Embel

/// The App Store as a test needs it: it says which plan the Apple account has, and counts what is bought.
@MainActor
private final class FakeStore: PlanStore {
    var plan: Result<ApplePlan?, any Error> = .success(nil)
    var outcome: Result<Purchases.Outcome, any Error> = .success(.cancelled)
    var restored: Result<Purchases.Recorded?, any Error> = .success(nil)
    var unrecorded: Set<UInt64> = []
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

    func restore(workspaceId: String) async throws -> Purchases.Recorded? { try restored.get() }
}

private extension ApplePlan {
    /// This Apple account's plan, "100", bought for Harbor unless said otherwise.
    static func ours(for workspaceId: String? = "W1", running: Bool = true) -> ApplePlan {
        ApplePlan(originalId: "100", workspaceId: workspaceId, running: running)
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
        _ plan: String = "free", store: String? = nil, original: String? = nil, next: String? = nil, ending: Bool = false,
        status: String = "active"
    ) -> String {
        let subscription = store.map { _ in
            """
            {"planId": "\(plan)", "status": "\(status)", "cancelAtPeriodEnd": \(ending), "currentPeriodEnd": "2027-01-23T00:00:00Z",
             "pendingPlanId": \(next.map { "\"\($0)\"" } ?? "null"), "appleOriginalTransactionId": \(original.map { "\"\($0)\"" } ?? "null")}
            """
        }
        return """
        {"billing": {"planId": "\(plan)", "balance": 30, "periodEnd": "2027-01-23T00:00:00Z",
         "subscription": \(subscription ?? "null"), "store": \(store.map { "\"\($0)\"" } ?? "null")}}
        """
    }

    static func billing(
        _ plan: String = "free", store: String? = nil, original: String? = nil, next: String? = nil, ending: Bool = false,
        status: String = "active"
    ) -> StubServer.Reply {
        .json(billingText(plan, store: store, original: original, next: next, ending: ending, status: status))
    }

    /// What the server says after recording this Apple account's plan, "100", for a workspace: unless said
    /// otherwise the workspace now has that one.
    static func recorded(
        _ plan: String, for workspaceId: String = "w1", store: String? = "apple", original: String? = "100", ending: Bool = false,
        status: String = "active"
    ) throws -> Purchases.Recorded {
        struct Wrapped: Decodable { let billing: BillingSummary }
        let text = billingText(plan, store: store, original: original, ending: ending, status: status)
        return Purchases.Recorded(
            workspaceId: workspaceId, originalId: "100",
            billing: try JSONDecoder().decode(Wrapped.self, from: Data(text.utf8)).billing
        )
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

    @Test("What was said about a workspace that is gone goes too, once the page shows another one")
    func goneWorkspace() async {
        let gone = Answer.workspaces(current: "w2", ids: ["w2"])
        let (_, api) = await opened(then: gone, gone, Answer.billing())
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.message == .problem("This workspace isn’t available to you anymore. Nothing was charged."))
        await model.load(using: api, from: store)
        #expect(model.workspace?.name == "Night Owl")
        #expect(model.message == nil)
    }

    @Test("A plan that was bought on another device meanwhile isn't bought again", arguments: [
        ("pro", nil), ("studio", "pro"),
        // Pro would now be a switch down, which is not what was pressed.
        ("studio", nil),
    ] as [(String, String?)])
    func alreadyThere(current: String, next: String?) async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing(current, store: "apple", original: "100", next: next))
        store.plan = .success(.ours())
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem("This workspace’s plan has changed. Nothing was charged."))
        #expect(model.billing?.currentPlanId == current)
    }

    @Test("When another Apple account bought the plan meanwhile, the page says so once it knows")
    func boughtByAnotherAccount() async {
        let theirs = Answer.billing("pro", store: "apple", original: "200")
        let (_, api) = await opened(then: Answer.workspaces(), theirs, Answer.workspaces(), theirs)
        _ = await model.buy("pro", using: api, from: store)
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem("This workspace’s plan has changed. Nothing was charged."))
        await model.load(using: api, from: store, staying: true)
        #expect(model.message != nil)
        #expect(model.obstacleNote == PlanObstacle.paidByAnotherAppleAccount.message)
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

    @Test("The button doesn't wait for an App Store that takes minutes, and nothing is bought when it answers after all")
    func appStoreSlow() async {
        let model = PlansModel(patience: .milliseconds(20))
        let server = StubServer(Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing())
        let api = server.api()
        await model.load(using: api, from: store)
        store.asked = { try? await Task.sleep(for: .milliseconds(400)) }
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(!model.busy)
        #expect(model.message == .problem(Self.silent))
        try? await Task.sleep(for: .milliseconds(600))
        #expect(store.bought.isEmpty)
        #expect(model.message == .problem(Self.silent))
    }

    @Test("What the server says stands in the way is said, also when the App Store doesn't answer")
    func serverFirst() async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing("pro", store: "stripe"))
        store.plan = .failure(URLError(.timedOut))
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.message == .problem("This workspace pays for its plan on the Embel website. Change or cancel it there. Nothing was charged."))
    }

    @Test("With another App Store account the page forgets what stood in the last one's way")
    func accountSwitched() async throws {
        store.plan = .success(.ours(for: "w2"))
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), Answer.billing())
        #expect(model.obstacle == .tiedToAnotherWorkspace("Night Owl", running: true))
        store.restored = .success(try Answer.recorded("pro", for: "w2"))
        await model.restore(from: store)
        // It is about this account, so it stays while the account does.
        await model.load(using: api, from: store)
        #expect(model.message == .notice("This Apple account’s plan is for Night Owl, so there’s nothing to restore here."))
        store.plan = .success(nil)
        await model.load(using: api, from: store)
        #expect(model.obstacle == nil)
        #expect(model.sells("pro"))
        #expect(model.message == nil)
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
        Account(name: "its plan ended here", plan: .ours(running: false), obstacle: nil),
        Account(name: "it pays here, and Embel doesn't know", plan: .ours(), obstacle: .notAddedYet),
        Account(name: "it pays for Night Owl", plan: .ours(for: "w2"), obstacle: .tiedToAnotherWorkspace("Night Owl", running: true)),
        // The server keeps the plan with the first workspace, also after it ended.
        Account(name: "it paid for Night Owl", plan: .ours(for: "w2", running: false),
                obstacle: .tiedToAnotherWorkspace("Night Owl", running: false)),
        Account(name: "it pays for a workspace of someone else", plan: .ours(for: "w9"),
                obstacle: .tiedToAnotherWorkspace(nil, running: true)),
        Account(name: "it paid for a workspace of someone else", plan: .ours(for: "w9", running: false),
                obstacle: .tiedToAnotherWorkspace(nil, running: false)),
        Account(name: "it pays, and no purchase named a workspace", plan: .ours(for: nil),
                obstacle: .tiedToAnotherWorkspace(nil, running: true)),
        Account(name: "it paid, and no purchase named a workspace", plan: .ours(for: nil, running: false), obstacle: nil),
        Account(name: "it pays for this one", billing: Answer.billing("pro", store: "apple", original: "100"), plan: .ours(), obstacle: nil),
        Account(name: "another one pays for this one", billing: Answer.billing("pro", store: "apple", original: "200"),
                plan: .ours(running: false), obstacle: .paidByAnotherAppleAccount),
        Account(name: "another one pays, and this one never did", billing: Answer.billing("pro", store: "apple", original: "200"),
                plan: nil, obstacle: .paidByAnotherAppleAccount),
    ])
    func accounts(_ account: Account) async throws {
        store.outcome = .success(.recorded(try Answer.recorded("studio")))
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
            #expect(model.obstacleNote == nil)
        }

        // Once it has answered, the page says so by itself.
        let page = PlansModel()
        await page.load(using: StubServer(Answer.workspaces(), account.billing).api(), from: store)
        #expect(page.obstacle == account.obstacle)
        #expect(page.sells("studio") == (account.obstacle == nil))
        #expect(page.obstacleNote?.hasPrefix(account.obstacle?.message ?? "-") == (account.obstacle == nil ? nil : true))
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
        store.outcome = .success(.recorded(try Answer.recorded("pro")))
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
        #expect(["free", "pro", "studio"].filter(model.sells) == ["studio"])
        #expect(!model.paysAsMember)
    }

    @Test("Switching to the smaller plan says when it starts, not that the larger one was bought")
    func smallerPlan() async throws {
        let studio = Answer.billing("studio", store: "apple", original: "100")
        let server = StubServer(
            Answer.workspaces(), studio, Answer.workspaces(), studio, Answer.workspaces(), studio,
            Answer.workspaces(), Answer.billing("studio", store: "apple", original: "100", next: "pro"), Answer.workspaces(), studio
        )
        let api = server.api()
        store.plan = .success(.ours())
        await model.load(using: api, from: store)
        store.outcome = .success(.recorded(try Answer.recorded("studio")))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(bought)
        #expect(model.message == .notice("Done. This workspace moves to Pro when the current month ends."))
        #expect(model.nextPlan == "pro")
        #expect(!model.sells("pro"))

        // The page reads again at once, and the server may not have heard of it yet.
        await model.load(using: api, from: store, staying: true)
        #expect(model.nextPlan == "pro")
        #expect(model.message != nil)

        // Once it has, the page says so itself; and when the switch is taken back, nothing of it stays.
        await model.load(using: api, from: store)
        #expect(model.nextPlan == "pro")
        #expect(model.message == nil)
        await model.load(using: api, from: store)
        #expect(model.nextPlan == nil)
    }

    @Test("A cancelled plan that is bought again isn't said to end, though the server hasn't heard from Apple yet")
    func boughtAgain() async throws {
        let cancelled = Answer.billing("pro", store: "apple", original: "100", ending: true)
        let studio = { Answer.billing("studio", store: "apple", original: "100", ending: $0) }
        let server = StubServer(
            Answer.workspaces(), cancelled, Answer.workspaces(), cancelled, Answer.workspaces(), studio(true),
            Answer.workspaces(), studio(false), Answer.workspaces(), studio(true)
        )
        let api = server.api()
        store.plan = .success(.ours())
        await model.load(using: api, from: store)
        #expect(model.ending)
        store.outcome = .success(.recorded(try Answer.recorded("studio", ending: true)))
        let bought = await model.buy("studio", using: api, from: store)
        #expect(bought)
        #expect(!model.ending)
        await model.load(using: api, from: store, staying: true)
        #expect(!model.ending)
        // From the next visit on the server knows, also when the person cancels it again.
        for ending in [false, true] {
            await model.load(using: api, from: store)
            #expect(model.ending == ending)
        }
    }

    @Test("What comes after this month is said as the server has it", arguments: [
        (Answer.billing("studio", store: "apple", original: "100"), nil, false),
        (Answer.billing("studio", store: "apple", original: "100", next: "pro"), "pro", false),
        (Answer.billing("studio", store: "stripe", ending: true), nil, true),
        (Answer.billing(), nil, false),
    ] as [(StubServer.Reply, String?, Bool)])
    func coming(billing: StubServer.Reply, next: String?, ending: Bool) async {
        await model.load(using: StubServer(Answer.workspaces(), billing).api(), from: store)
        #expect(model.nextPlan == next)
        #expect(model.ending == ending)
        #expect(next.map(model.sells) != true)
    }

    @Test("When the App Store is late to know a plan just bought, it isn't said to be someone else's, nor bought again")
    func appStoreLate() async throws {
        let pro = Answer.billing("pro", store: "apple", original: "100")
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), pro, Answer.workspaces(), pro
        )
        store.outcome = .success(.recorded(try Answer.recorded("pro")))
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
        store.plan = .success(.ours())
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
        store.outcome = .success(.recorded(try Answer.recorded("pro")))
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
        store.outcome = .success(.recorded(try Answer.recorded("pro")))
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
            // Night Owl has the same plan, paid on the website.
            Answer.workspaces(current: "w2"), Answer.billing("pro", store: "stripe")
        )
        store.outcome = .success(.recorded(try Answer.recorded("pro")))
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

        store.plan = .success(.ours())
        await model.load(using: api, from: store)
        #expect(model.message == nil)
        #expect(model.billing?.currentPlanId == "pro")
        #expect(model.obstacle == nil)
    }

    @Test("What the server refuses all the same says what to do about the payment")
    func refusedAfterwards() async {
        let paid = Answer.billing("pro", store: "stripe")
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), paid, Answer.workspaces(), paid)
        let failure = AppleTransactionFailure(status: 409, code: "billing_active_stripe")
        store.outcome = .failure(failure)
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(model.message == .problem(failure.message))
        #expect(failure.message.contains("ask for a refund at reportaproblem.apple.com"))
        // It says that the website pays, so the note doesn't. How to get the money back stays on the page
        // when the person comes back to it, and on a new one both notes say what is up.
        store.plan = .success(.ours())
        for staying in [true, false] {
            await model.load(using: api, from: store, staying: staying)
            #expect(model.message == .problem(failure.message))
            #expect(model.obstacle == .paysOnWebsite)
            #expect(model.obstacleNote == nil)
        }
        model.clearMessage()
        #expect(model.obstacleNote == PlanObstacle.paysOnWebsite.message)
        #expect(model.paysForNothing)
    }

    @Test("A purchase recorded beside another way of paying isn't said to have gone well", arguments: [
        ("stripe", nil), ("google", nil), ("apple", "200"),
    ] as [(String, String?)])
    func paidTwice(store other: String, original: String?) async throws {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing())
        // The server takes a plan it knew already without looking at the other ones.
        store.plan = .success(.ours(running: false))
        store.outcome = .success(.recorded(try Answer.recorded("pro", store: other, original: original)))
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(store.bought == ["pro for w1"])
        #expect(model.message == .problem(PlansModel.paysForNothingNote))
        #expect(PlansModel.paysForNothingNote.contains("ask for a refund at reportaproblem.apple.com"))
        // Why Embel can't use it.
        let why: [String: PlanObstacle] = ["stripe": .paysOnWebsite, "google": .paysThroughGoogle, "apple": .paidByAnotherAppleAccount]
        #expect(model.obstacleNote == why[other]?.message)
    }

    @Test("A purchase the server couldn't record is said to come later, until it has")
    func recordedLater() async {
        let pro = Answer.billing("pro", store: "apple", original: "100")
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(), pro, Answer.workspaces(), pro, Answer.workspaces(), pro
        )
        let failure = AppleTransactionFailure(status: nil, code: nil)
        store.outcome = .failure(failure)
        store.unrecorded = [1]
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(model.message == .problem(failure.message))
        // Only the answer was lost: the server has the plan, and the app sends the purchase again.
        store.plan = .success(.ours())
        for staying in [true, false] {
            await model.load(using: api, from: store, staying: staying)
            #expect(model.message == .problem(failure.message))
        }
        store.unrecorded = []
        await model.load(using: api, from: store)
        #expect(model.message == nil)
        #expect(model.billing?.currentPlanId == "pro")
    }

    @Test("A purchase that can't be verified isn't said to have cost nothing")
    func unverified() async {
        let (_, api) = await opened(then: Answer.workspaces(), Answer.billing())
        store.outcome = .failure(Purchases.PurchaseError.unverified)
        let bought = await model.buy("pro", using: api, from: store)
        #expect(!bought)
        #expect(model.message?.text.hasPrefix("Apple’s confirmation of this purchase couldn’t be verified") == true)
        #expect(model.message?.text.contains("Nothing was charged") == false)
    }

    struct Wasted: Sendable, CustomTestStringConvertible {
        let name: String
        var role = "owner"
        var billing = Answer.billing("pro", store: "stripe")
        var plan = ApplePlan.ours()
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
        Wasted(name: "ended", plan: .ours(running: false), wasted: false),
        Wasted(name: "it is for another workspace", plan: .ours(for: "w2"), wasted: false),
    ])
    func wasted(_ wasted: Wasted) async {
        store.plan = .success(wasted.plan)
        await model.load(using: StubServer(Answer.workspaces(role: wasted.role), wasted.billing).api(), from: store)
        #expect(model.paysForNothing == wasted.wasted)
    }

    @Test("Who pays for a workspace that someone else owns by now is told, and can stop paying", arguments: [
        (ApplePlan.ours(), true), (.ours(running: false), false), (ApplePlan(originalId: "200", workspaceId: "w1", running: true), false),
    ] as [(ApplePlan, Bool)])
    func handedOver(plan: ApplePlan, pays: Bool) async {
        store.plan = .success(plan)
        let theirs = Answer.billing("pro", store: "apple", original: "100")
        await model.load(using: StubServer(Answer.workspaces(role: "member"), theirs).api(), from: store)
        #expect(model.paysAsMember == pays)
        #expect(model.obstacle == .notOwner)
        #expect(model.obstacleNote?.contains("your Apple account still pays for its plan") == pays)
        #expect(model.obstacleNote?.contains("cancel it under Manage subscription") == pays)
        #expect(!model.sells("studio"))

        let cancelled = Answer.billing("pro", store: "apple", original: "100", ending: true)
        await model.load(using: StubServer(Answer.workspaces(role: "member"), cancelled).api(), from: store)
        #expect(model.obstacleNote?.contains("Manage subscription") == false)
    }

    @Test("A purchase approved after the workspace changed hands isn't said to be waiting anymore")
    func approvedTooLate() async {
        let (_, api) = await opened(
            then: Answer.workspaces(), Answer.billing(), Answer.workspaces(role: "member"), Answer.billing()
        )
        store.outcome = .success(.pending)
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.message != nil)
        store.plan = .success(.ours())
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

    @Test("When the plan can't be read again after a purchase was stopped, the page still says why nothing is for sale")
    func staleAfterStopping() async {
        let paid = Answer.billing("pro", store: "stripe")
        let (_, api) = await opened(then: Answer.workspaces(), paid, .noConnection)
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.obstacleNote == nil)
        model.clearMessage()
        await model.load(using: api, from: store)
        #expect(model.message == .problem("Your plan couldn’t be refreshed. Check your connection, then open Plans again."))
        #expect(model.obstacleNote == PlanObstacle.paysOnWebsite.message)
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
        store.restored = .success(try Answer.recorded("pro", for: "W1"))
        await model.restore(from: store)
        #expect(model.message == .notice("Your purchases are restored."))
        #expect(model.billing?.currentPlanId == "pro")
        #expect(model.obstacle == nil)
        store.restored = .failure(CancellationError())
        await model.restore(from: store)
        #expect(model.message == nil)
        store.restored = .failure(URLError(.notConnectedToInternet))
        await model.restore(from: store)
        #expect(model.message == .problem("Purchases couldn’t be restored. Check your connection and try again."))
        // The app doesn't send a restored plan again by itself, so it doesn't promise to.
        store.restored = .failure(AppleTransactionFailure(status: nil, code: nil))
        await model.restore(from: store)
        #expect(model.message == .problem("Purchases couldn’t be restored. Check your connection and try again."))
        store.restored = .failure(AppleTransactionFailure(status: 401, code: nil))
        await model.restore(from: store)
        #expect(model.message?.text.hasPrefix("Your session ended.") == true)
        store.restored = .failure(Purchases.PurchaseError.paymentOverdue)
        await model.restore(from: store)
        #expect(model.message == .problem("The last payment through Apple didn’t go through. Updating the payment method in your Apple account keeps the plan."))
    }

    @Test("Beside what Restore purchases found, the page still says why there is nothing to buy; a plan it can add isn't advised twice")
    func notesBesideRestoring() async {
        let theirs = StubServer(Answer.workspaces(), Answer.billing("pro", store: "apple", original: "200"))
        await model.load(using: theirs.api(), from: store)
        await model.restore(from: store)
        #expect(model.message == .notice("This Apple account has no Embel plan to restore."))
        #expect(model.obstacleNote == PlanObstacle.paidByAnotherAppleAccount.message)

        let page = PlansModel()
        store.plan = .success(.ours())
        await page.load(using: StubServer(Answer.workspaces(), Answer.billing()).api(), from: store)
        #expect(page.obstacle == .notAddedYet)
        #expect(page.obstacleNote?.contains("ask for a refund at reportaproblem.apple.com") == true)
        store.restored = .failure(URLError(.notConnectedToInternet))
        await page.restore(from: store)
        #expect(page.message != nil)
        #expect(page.obstacleNote == nil)
    }

    @Test("A plan just restored is this account's, also while the App Store is late with it")
    func restoredHere() async throws {
        let pro = Answer.billing("pro", store: "apple", original: "100")
        let server = StubServer(Answer.workspaces(), pro, Answer.workspaces(), pro)
        let api = server.api()
        await model.load(using: api, from: store)
        #expect(model.obstacle == .paidByAnotherAppleAccount)
        store.restored = .success(try Answer.recorded("pro"))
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
            else { .success(try Answer.recorded("pro", for: workspaceId)) }
        await model.restore(from: store)
        #expect(model.message == .notice(says))
        #expect(model.billing?.currentPlanId == "free")
    }

    @Test("Restoring a plan beside another Apple account's says that it is paid for nothing")
    func restoredForNothing() async throws {
        let theirs = Answer.billing("pro", store: "apple", original: "200")
        let server = StubServer(Answer.workspaces(), theirs, Answer.workspaces(), theirs)
        let api = server.api()
        store.plan = .success(.ours())
        await model.load(using: api, from: store)
        #expect(model.paysForNothing)
        store.restored = .success(try Answer.recorded("pro", original: "200"))
        await model.restore(from: store)
        #expect(model.message == .problem(PlansModel.paysForNothingNote))
        await model.load(using: api, from: store, staying: true)
        #expect(model.paysForNothing)
        #expect(model.obstacle == .paidByAnotherAppleAccount)
    }

    @Test("While Apple retries a payment, Restore purchases says so, until it went through")
    func whileOverdue() async throws {
        let overdue = Answer.billing("studio", store: "apple", original: "100", status: "past_due")
        let server = StubServer(
            Answer.workspaces(), overdue, Answer.workspaces(), overdue, Answer.workspaces(), overdue,
            Answer.workspaces(), Answer.billing("studio", store: "apple", original: "100")
        )
        let api = server.api()
        store.plan = .success(.ours())
        await model.load(using: api, from: store)
        store.outcome = .success(.recorded(try Answer.recorded("studio", status: "past_due")))
        _ = await model.buy("pro", using: api, from: store)
        #expect(model.message == .notice("Done. This workspace moves to Pro once the last payment goes through."))
        store.restored = .failure(Purchases.PurchaseError.paymentOverdue)
        await model.restore(from: store)
        let says = PlansModel.Message.notice("This workspace still has its plan, so there’s nothing to restore.")
        #expect(model.message == says)
        await model.load(using: api, from: store)
        #expect(model.message == says)
        await model.load(using: api, from: store)
        #expect(model.message == nil)
    }
}
