import Foundation
import Testing
@testable import Embel

/// One request to the web app, from the login it carries to the failure it becomes.
@Suite("Web API requests")
struct WebAPITransportTests {
    private struct Echo: Decodable, Equatable { let ok: Bool }

    @Test("A request carries the person's login and a JSON body")
    func signedInRequest() async throws {
        let server = StubServer(.json(#"{"ok": true}"#))
        let answer: Echo = try await server.api(userId: "user-9").send("POST", "/api/things", body: ["name": "Kestrel"])
        #expect(answer == Echo(ok: true))

        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.line == "POST /api/things")
        #expect(sent.url.host == "embel.test")
        #expect(sent.headers["Authorization"] == "Bearer token-1")
        #expect(sent.headers["X-Embel-Account"] == "user-9")
        #expect(sent.headers["Accept"] == "application/json")
        #expect(sent.headers["Content-Type"] == "application/json")
        let body = try sent.json()
        #expect(body == .object(["name": .string("Kestrel")]))
    }

    @Test("A request without a body sends none")
    func noBody() async throws {
        let server = StubServer(.json(#"{"ok": true}"#))
        let _: Echo = try await server.api().send("GET", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.method == "GET")
        #expect(sent.body.isEmpty)
        #expect(sent.headers["Content-Type"] == nil)
    }

    @Test("A refusal is thrown as the failure its status and code stand for")
    func refusal() async {
        let server = StubServer(.refused(402, code: "insufficient_credits"), .refused(429, code: "daily_limit"))
        let api = server.api()
        await #expect(throws: WebAPIError.outOfCredits) {
            let _: Echo = try await api.send("POST", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
        await #expect(throws: WebAPIError.dailyLimit) {
            let _: Echo = try await api.send("POST", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
    }

    @Test("A successful answer the app can't read is reported as such, never as success")
    func unreadableAnswer() async {
        let server = StubServer(.json(#"{"ok": "yes"}"#), .json("<html>"))
        let api = server.api()
        for _ in 0..<2 {
            await #expect(throws: WebAPIError.unexpectedAnswer) {
                let _: Echo = try await api.send("GET", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
            }
        }
    }

    @Test("No answer at all is 'can't be reached'")
    func noConnection() async {
        let server = StubServer(.noConnection)
        await #expect(throws: WebAPIError.offline) {
            let _: Echo = try await server.api().send("GET", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
    }

    @Test("A cancelled request is a cancellation, not a failure to show")
    func cancelled() async {
        let server = StubServer(.cancelled)
        await #expect(throws: CancellationError.self) {
            let _: Echo = try await server.api().send("GET", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
    }

    @Test("Without a session nothing is sent, and the failure says the session ended")
    func sessionEnded() async {
        let server = StubServer()
        let api = EmbelWebAPI(
            baseURL: URL(string: "https://embel.test")!,
            transport: { request, upload in try await server.respond(to: request, upload: upload) },
            credentials: { throw WebAPIError.signedOut }
        )
        await #expect(throws: WebAPIError.signedOut) {
            let _: Echo = try await api.send("GET", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
        let sent = await server.sent
        #expect(sent.isEmpty)
    }

    @Test("A login that can't be refreshed without a connection is 'can't be reached'")
    func loginNeedsConnection() async {
        let server = StubServer()
        let api = EmbelWebAPI(
            baseURL: URL(string: "https://embel.test")!,
            transport: { request, upload in try await server.respond(to: request, upload: upload) },
            credentials: { throw URLError(.notConnectedToInternet) }
        )
        await #expect(throws: WebAPIError.offline) {
            let _: Echo = try await api.send("GET", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
        let sent = await server.sent
        #expect(sent.isEmpty)
    }

    // MARK: Requests that start AI work

    @Test("A request the server wants attested is sent again, at most three times in all")
    func attestRetries() async throws {
        let server = StubServer(
            .refused(403, code: "app_attest_required"), .refused(403, code: "app_attest_required"), .json(#"{"ok": true}"#)
        )
        let answer: Echo = try await server.api().send(
            "POST", "/api/projects/p1/generations", body: ["kind": "strategy.competitors"], signed: true
        )
        #expect(answer == Echo(ok: true))
        let sent = await server.sent
        #expect(sent.count == 3)
    }

    @Test("After three refusals the refusal is reported")
    func attestGivesUp() async {
        let server = StubServer(
            .refused(403, code: "app_attest_required"), .refused(403, code: "app_attest_required"),
            .refused(403, code: "app_attest_required")
        )
        await #expect(throws: WebAPIError.refused("app_attest_required")) {
            let _: Echo = try await server.api().send(
                "POST", "/api/projects/p1/generations", body: ["kind": "strategy.competitors"], signed: true
            )
        }
        let sent = await server.sent
        #expect(sent.count == 3)
    }

    @Test("Another failure of a signed request is not sent again: it may have started paid work")
    func signedFailureIsNotRepeated() async {
        let server = StubServer(.noConnection)
        await #expect(throws: WebAPIError.offline) {
            let _: Echo = try await server.api().send(
                "POST", "/api/projects/p1/generations", body: ["kind": "strategy.competitors"], signed: true
            )
        }
        let sent = await server.sent
        #expect(sent.count == 1)
    }

    @Test("An ordinary request is never sent twice")
    func unsignedIsSentOnce() async {
        let server = StubServer(.refused(403, code: "app_attest_required"))
        await #expect(throws: WebAPIError.refused("app_attest_required")) {
            let _: Echo = try await server.api().send("POST", "/api/things", body: Optional<EmbelWebAPI.Empty>.none)
        }
        let sent = await server.sent
        #expect(sent.count == 1)
    }

    @Test("Asking Embel for a step sends the server's own key, so a repeat reuses one run")
    func ask() async throws {
        let server = StubServer(.json(#"{"run": {"id": "run-1"}}"#))
        let open = try JSONDecoder().decode(
            BrandConversation.OpenTurn.self, from: Data(Fixture.open(turnId: "t1", next: "ask", inputRevision: 6).utf8)
        )
        try await server.api().ask(projectId: "p1", turn: open)
        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.line == "POST /api/projects/p1/generations")
        let body = try sent.json()
        #expect(body == .object([
            "kind": .string("strategy.competitors"),
            "idempotencyKey": .string("key-t1"),
            "input": .object(["expectedRevision": .int(6)]),
        ]))
    }

    // MARK: Uploads

    @Test("An attached picture is uploaded with its hash and the key that makes a retry harmless")
    func upload() async throws {
        let server = StubServer(.json(#"{"attachment": {"id": "att-1"}}"#))
        let picture = AttachedPicture(
            assetId: "a1", name: "Kestrel Logo concept 3.png", mimeType: "image/png",
            data: Data([1, 2, 3]), contentHash: "abc123"
        )
        let attachmentId = try await server.api().upload(picture)
        #expect(attachmentId == "att-1")

        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.line == "POST /api/home/attachments")
        #expect(sent.body == Data([1, 2, 3]))
        #expect(sent.headers["Content-Type"] == "image/png")
        #expect(sent.headers["X-Fluid-Content-Hash"] == "abc123")
        #expect(sent.headers["X-Fluid-Request-Key"] == picture.requestKey.uuidString.lowercased())
        #expect(sent.headers["X-Fluid-Attachment-Name"] == "Kestrel%20Logo%20concept%203%2Epng")
    }
}
