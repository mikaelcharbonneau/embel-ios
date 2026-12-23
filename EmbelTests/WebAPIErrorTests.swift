import Foundation
import Testing
@testable import Embel

/// How the web app's refusals become the failures the app shows.
@Suite("Web API failures")
struct WebAPIErrorTests {
    struct Refusal: Sendable, CustomTestStringConvertible {
        let status: Int
        let code: String?
        let expected: WebAPIError

        var testDescription: String { "\(status) \(code ?? "no code")" }
    }

    @Test("A status and code become the failure the app shows", arguments: [
        Refusal(status: 401, code: nil, expected: .signedOut),
        Refusal(status: 402, code: "insufficient_credits", expected: .outOfCredits),
        Refusal(status: 409, code: nil, expected: .busy),
        Refusal(status: 409, code: "conflict", expected: .busy),
        // Conflicts that say what to do keep their code, so the screen can say it.
        Refusal(status: 409, code: "workspace_full", expected: .refused("workspace_full")),
        Refusal(status: 409, code: "style_changed", expected: .refused("style_changed")),
        Refusal(status: 409, code: "model_unavailable", expected: .modelUnavailable),
        Refusal(status: 429, code: "daily_limit", expected: .dailyLimit),
        Refusal(status: 429, code: "rate_limited", expected: .tooManyRequests),
        Refusal(status: 429, code: nil, expected: .tooManyRequests),
        Refusal(status: 503, code: "unavailable", expected: .unavailable),
        Refusal(status: 403, code: "app_attest_required", expected: .refused("app_attest_required")),
        Refusal(status: 404, code: "not_found", expected: .refused("not_found")),
        Refusal(status: 500, code: nil, expected: .refused(nil)),
    ])
    func mapping(_ refusal: Refusal) {
        #expect(WebAPIError(status: refusal.status, code: refusal.code) == refusal.expected)
    }

    @Test("Only a refusal carries a code")
    func code() {
        #expect(WebAPIError.refused("workspace_full").code == "workspace_full")
        #expect(WebAPIError.busy.code == nil)
        #expect(WebAPIError.refused(nil).code == nil)
    }

    @Test("The error code is read from a refusal's body, and a body without one is not a failure of its own")
    func errorCode() {
        #expect(EmbelWebAPI.errorCode(in: Data(#"{"error":{"code":"daily_limit","message":"x"}}"#.utf8)) == "daily_limit")
        #expect(EmbelWebAPI.errorCode(in: Data(#"{"error":{}}"#.utf8)) == nil)
        #expect(EmbelWebAPI.errorCode(in: Data("<html>Bad gateway</html>".utf8)) == nil)
        #expect(EmbelWebAPI.errorCode(in: Data()) == nil)
    }
}

/// What the log says about a failure: its kind, never what was sent or read.
@Suite("Log summaries")
struct LogSummaryTests {
    private struct Page: Decodable {
        struct Item: Decodable { let id: String }
        let items: [Item]
    }

    @Test("An answer that doesn't fit names the field, not its value")
    func decodingFailureNamesTheField() {
        let failure = #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Page.self, from: Data(#"{"items":[{"id":"a"},{"name":"secret"}]}"#.utf8))
        }
        let summary = failure.map { Log.summary(of: $0 as any Error) } ?? ""
        #expect(summary == "keyNotFound at items[1].id")
        #expect(!summary.contains("secret"))
    }

    @Test("A wrong type names the field and the type")
    func typeMismatch() {
        let failure = #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Page.self, from: Data(#"{"items":[{"id":7}]}"#.utf8))
        }
        #expect(failure.map { Log.summary(of: $0) } == "typeMismatch(String) at items[0].id")
    }

    @Test("Web API failures are named with the server's code")
    func webFailures() {
        #expect(Log.summary(of: WebAPIError.refused("not_found")) == "WebAPIError.refused(not_found)")
        #expect(Log.summary(of: WebAPIError.offline) == "WebAPIError.offline")
        #expect(Log.summary(of: URLError(.timedOut)) == "URLError(-1001)")
        #expect(Log.summary(of: CancellationError()) == "CancellationError")
    }
}
