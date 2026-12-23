import Foundation
import Testing
@testable import Embel

/// Apple has already taken the payment when a transaction is sent to the server, so each outcome
/// must say truthfully whether the server answered for good (`definite`) or the purchase must be
/// sent again.
@Suite("Recording an App Store purchase")
struct PurchaseRecordingTests {
    @Test("A recorded purchase returns the workspace's plan")
    func recorded() async throws {
        let server = StubServer(.json(Fixture.billing))
        let billing = try await server.api().recordAppleTransaction("signed.jws", workspaceId: "ABCDEF00-0000-4000-8000-000000000001")
        #expect(billing.planName == "Pro")
        #expect(billing.store == "apple")

        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.line == "POST /api/billing/apple/transactions")
        #expect(sent.headers["X-Embel-Workspace"] == "abcdef00-0000-4000-8000-000000000001")
        let body = try sent.json()
        #expect(body == .object(["signedTransaction": .string("signed.jws")]))
    }

    struct Outcome: Sendable, CustomTestStringConvertible {
        let reply: StubServer.Reply
        let status: Int?
        let code: String?
        let definite: Bool
        let name: String

        var testDescription: String { name }
    }

    @Test("Every failure says whether the server answered for good", arguments: [
        Outcome(reply: .refused(409, code: "billing_active_stripe"), status: 409, code: "billing_active_stripe", definite: true, name: "the website already bills this workspace"),
        Outcome(reply: .refused(403, code: "workspace_owner_required"), status: 403, code: "workspace_owner_required", definite: true, name: "not the owner"),
        Outcome(reply: .refused(401), status: 401, code: nil, definite: false, name: "signed out"),
        Outcome(reply: .refused(429), status: 429, code: nil, definite: false, name: "too many requests"),
        Outcome(reply: .refused(500), status: 500, code: nil, definite: false, name: "server failure"),
        Outcome(reply: .noConnection, status: nil, code: nil, definite: false, name: "no connection"),
        Outcome(reply: .json("<html>"), status: nil, code: nil, definite: false, name: "an answer the app can't read"),
    ])
    func failure(_ outcome: Outcome) async {
        let server = StubServer(outcome.reply)
        let failure = await thrown(AppleTransactionFailure.self) {
            _ = try await server.api().recordAppleTransaction("signed.jws", workspaceId: "w1")
        }
        #expect(failure == AppleTransactionFailure(status: outcome.status, code: outcome.code))
        #expect(failure?.definite == outcome.definite)
    }

    @Test("Without a session the purchase stays to be sent again, and the message says to sign in")
    @MainActor func sessionEnded() async {
        let api = EmbelWebAPI(
            baseURL: URL(string: "https://embel.test")!,
            transport: { _, _ in throw URLError(.badServerResponse) },
            credentials: { throw WebAPIError.signedOut }
        )
        let failure = await thrown(AppleTransactionFailure.self) {
            _ = try await api.recordAppleTransaction("signed.jws", workspaceId: "w1")
        }
        #expect(failure?.status == 401)
        #expect(failure?.definite == false)
        #expect(failure?.message == "Your session ended. Sign in again; your purchase is added to Embel after that.")
    }

    @Test("A purchase that wasn't recorded never reads as 'nothing was charged'")
    @MainActor func messages() {
        let lost = AppleTransactionFailure(status: nil, code: nil)
        #expect(lost.message.hasPrefix("Apple confirmed the purchase, but Embel couldn’t record it yet."))
        let refused = AppleTransactionFailure(status: 400, code: nil)
        #expect(refused.message == "Embel couldn’t confirm this purchase with Apple. \(Platform.tapCapitalized) Restore purchases to try again.")
        // Refused for good, after Apple took the payment: each says how to get it back.
        for code in [
            "workspace_owner_required", "workspace_unavailable", "not_found",
            "billing_active_stripe", "billing_active_google", "apple_other_workspace",
        ] {
            let failure = AppleTransactionFailure(status: 409, code: code)
            #expect(failure.message.contains("ask for a refund at reportaproblem.apple.com"), "\(code)")
        }
    }

    @Test("A month that is over, or a plan a larger one replaced, isn't sent: the server would take it for the plan's end", arguments: [
        (-60.0, false, true), (0, false, true), (60, false, false), (60, true, true), (nil, false, false),
    ] as [(Double?, Bool, Bool)])
    func over(endsIn: Double?, upgraded: Bool, over: Bool) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(Purchases.isOver(expires: endsIn.map(now.addingTimeInterval), upgraded: upgraded, now: now) == over)
    }

    @Test("Each plan has one App Store product, and back")
    func products() {
        for plan in ["pro", "studio"] {
            let product = PlanProducts.productId(for: plan)
            #expect(product.flatMap(PlanProducts.planId(for:)) == plan)
        }
        #expect(PlanProducts.productId(for: "free") == nil)
        #expect(PlanProducts.planId(for: "com.example.other") == nil)
        #expect(Set(PlanProducts.all).count == 2)
    }
}
