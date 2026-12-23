import Foundation
import Testing
@testable import Embel

/// Stands in for the web app. A test lists the answers in the order the requests should arrive;
/// the server gives them out one by one and keeps what was sent, so the test can check both.
actor StubServer {
    struct Sent: Sendable {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: Data

        var path: String { url.path }
        var query: String { URLComponents(url: url, resolvingAgainstBaseURL: true)?.percentEncodedQuery ?? "" }
        /// "POST /api/x", for comparing a whole exchange at once.
        var line: String { "\(method) \(path)" }

        func json() throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: body) }
    }

    enum Reply: Sendable {
        case answer(status: Int, body: Data)
        /// Nothing comes back, as without a connection.
        case noConnection
        /// The request was cancelled on its way.
        case cancelled

        static func json(_ text: String, status: Int = 200) -> Reply {
            .answer(status: status, body: Data(text.utf8))
        }

        /// A refusal as the web app writes it: a status and `{"error": {"code": …}}`.
        static func refused(_ status: Int, code: String? = nil) -> Reply {
            .json(code.map { #"{"error":{"code":"\#($0)"}}"# } ?? #"{"error":{}}"#, status: status)
        }
    }

    private var replies: [Reply]
    private(set) var sent: [Sent] = []

    init(_ replies: Reply...) {
        self.replies = replies
    }

    init(replies: [Reply]) {
        self.replies = replies
    }

    /// The methods and paths that arrived, in order.
    var lines: [String] { sent.map(\.line) }

    func respond(to request: URLRequest, upload: Data?) throws -> (Data, URLResponse) {
        let url = request.url?.absoluteURL ?? URL(fileURLWithPath: "/")
        sent.append(Sent(
            method: request.httpMethod ?? "GET", url: url,
            headers: request.allHTTPHeaderFields ?? [:], body: upload ?? request.httpBody ?? Data()
        ))
        guard !replies.isEmpty else {
            Issue.record("The app sent a request the test did not expect: \(request.httpMethod ?? "GET") \(url.path)")
            throw URLError(.badServerResponse)
        }
        switch replies.removeFirst() {
        case .answer(let status, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            return (body, try #require(response))
        case .noConnection:
            throw URLError(.notConnectedToInternet)
        case .cancelled:
            throw URLError(.cancelled)
        }
    }

    /// The web API as the app builds it, sending to this server as a signed-in person.
    nonisolated func api(userId: String = "user-1") -> EmbelWebAPI {
        EmbelWebAPI(
            baseURL: URL(string: "https://embel.test")!,
            // Its own storage, so a test never touches the app's saved App Attest key; and no signing,
            // so the requests are the same on a Mac (which has App Attest) as in the Simulator.
            attestor: AppAttestor(
                defaults: UserDefaults(suiteName: "EmbelTests.\(UUID().uuidString)") ?? .standard, enabled: false
            ),
            transport: { request, upload in try await self.respond(to: request, upload: upload) },
            credentials: { ("token-1", userId) }
        )
    }
}

/// The error `work` throws, when it is of the type asked for.
func thrown<Failure: Error>(
    _ type: Failure.Type = Failure.self, by work: () async throws -> Void
) async -> Failure? {
    do {
        try await work()
        return nil
    } catch {
        return error as? Failure
    }
}
