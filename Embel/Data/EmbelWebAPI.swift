import Foundation

/// The web app's API (`/api/...`), called as the signed-in person. Each request carries their Supabase
/// access token (`Authorization: Bearer`) and their user id (`X-Embel-Account`), the way the website's
/// requests carry its session cookie. See docs/iphone-app-access.md in the web app's repository.
final class EmbelWebAPI: Sendable {
    typealias Credentials = @Sendable () async throws -> (token: String, userId: String)

    private let baseURL: URL
    private let credentials: Credentials

    init(baseURL: URL, credentials: @escaping Credentials) {
        self.baseURL = baseURL
        self.credentials = credentials
    }

    // MARK: Brands

    /// Saves a new brand from the person's first message. Retrying with the same `requestKey`
    /// returns the same brand, so a lost answer never creates two.
    func startBrand(prompt: String, requestKey: UUID) async throws -> StartedBrand {
        let body = StartBrandBody(prompt: prompt, requestKey: requestKey.uuidString.lowercased())
        let answer: StartedBrandResponse = try await send("POST", "/api/app/brands", body: body)
        return answer.project
    }

    // MARK: AI steps

    /// Asks for one Strategy step for the brand's saved revision, as the website's project page
    /// does. The key makes a repeated tap (or a retry after a lost answer) reuse the same run.
    func startStrategyStep(projectId: String, operation: String, revision: Int) async throws -> GenerationRun {
        let body = StartGenerationBody(
            kind: operation,
            idempotencyKey: "strategy.engine.v1:\(projectId):\(revision):\(operation)",
            input: .init(expectedRevision: revision)
        )
        let answer: GenerationRunResponse = try await send(
            "POST", "/api/projects/\(projectId)/generations", body: body
        )
        return answer.run
    }

    /// The brand's runs of one kind, newest first.
    func runs(projectId: String, kind: String) async throws -> [GenerationRun] {
        let kindQuery = kind.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? kind
        let answer: GenerationRunsResponse = try await send(
            "GET", "/api/projects/\(projectId)/generations?kind=\(kindQuery)", body: Optional<Empty>.none
        )
        return answer.runs
    }

    // MARK: Transport

    private struct Empty: Encodable {}

    private func send<Body: Encodable, Answer: Decodable>(
        _ method: String, _ path: String, body: Body?
    ) async throws -> Answer {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw WebAPIError.offline
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw WebAPIError.unexpectedAnswer }
        guard (200..<300).contains(status) else {
            let code = (try? JSONDecoder().decode(ErrorAnswer.self, from: data))?.error.code
            throw WebAPIError(status: status, code: code)
        }
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw WebAPIError.unexpectedAnswer
        }
    }
}

/// Why a request to the web app failed, in words the person can act on.
enum WebAPIError: Error, Equatable {
    case signedOut
    case outOfCredits
    case busy
    case unavailable
    case tooManyRequests
    case refused(String?)
    case offline
    case unexpectedAnswer

    init(status: Int, code: String?) {
        switch status {
        case 401: self = .signedOut
        case 402: self = .outOfCredits
        case 409: self = .busy
        case 429: self = .tooManyRequests
        case 503: self = .unavailable
        default: self = .refused(code)
        }
    }

    var message: String {
        switch self {
        case .signedOut: "Your session ended. Sign in again to continue."
        case .outOfCredits: "You’re out of credits for this month. Your brand is saved; you can continue when your credits renew."
        case .busy: "Embel is already working on this step. Wait for it to finish, then try again."
        case .unavailable: "AI is unavailable right now. Your brand is saved; try again in a few minutes."
        case .tooManyRequests: "Too many requests at once. Wait a minute, then try again."
        case .refused: "Embel couldn’t accept this request. Your brand is saved; try again."
        case .offline: "Embel can’t be reached. Check your connection and try again."
        case .unexpectedAnswer: "Embel sent an answer this app doesn’t understand yet. Update the app, or try again."
        }
    }
}

private struct ErrorAnswer: Decodable {
    struct Detail: Decodable { let code: String? }
    let error: Detail
}

private struct StartBrandBody: Encodable {
    let prompt: String
    let requestKey: String
}

private struct StartGenerationBody: Encodable {
    struct Input: Encodable { let expectedRevision: Int }
    let kind: String
    let idempotencyKey: String
    let input: Input
}

private struct StartedBrandResponse: Decodable { let project: StartedBrand }
private struct GenerationRunResponse: Decodable { let run: GenerationRun }
private struct GenerationRunsResponse: Decodable { let runs: [GenerationRun] }

/// A brand as the start route returns it.
struct StartedBrand: Decodable, Hashable {
    let id: String
    let title: String
    let currentRevision: Int

    enum CodingKeys: String, CodingKey {
        case id, title
        case currentRevision = "current_revision"
    }
}
