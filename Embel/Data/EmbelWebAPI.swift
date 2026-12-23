import CryptoKit
import Foundation

/// The web app's API (`/api/...`), called as the signed-in person. Each request carries their Supabase
/// access token (`Authorization: Bearer`) and their user id (`X-Embel-Account`), the way the website's
/// requests carry its session cookie. See docs/iphone-app-access.md in the web app's repository.
///
/// Every failure leaves here as a `WebAPIError` (or the more specific `ProjectChangeFailure` and
/// `AppleTransactionFailure`), or as `CancellationError` when the task was cancelled. What is behind
/// a failure is written to the log (`Log.api`).
final class EmbelWebAPI: Sendable {
    typealias Credentials = @Sendable () async throws -> (token: String, userId: String)
    /// How a request leaves the app. `upload` is the body of an upload, sent apart from the request.
    typealias Transport = @Sendable (_ request: URLRequest, _ upload: Data?) async throws -> (Data, URLResponse)

    private let baseURL: URL
    private let credentials: Credentials
    private let transport: Transport
    /// Signs the requests that start AI work with Apple App Attest (see `AppAttest.swift`).
    private let attestor: AppAttestor

    /// The app sends through `URLSession`; tests pass a `transport` that answers from memory.
    init(
        baseURL: URL, attestor: AppAttestor = AppAttestor(), transport: @escaping Transport = EmbelWebAPI.urlSession,
        credentials: @escaping Credentials
    ) {
        self.baseURL = baseURL
        self.attestor = attestor
        self.transport = transport
        self.credentials = credentials
    }

    static let urlSession: Transport = { request, upload in
        if let upload { return try await URLSession.shared.upload(for: request, from: upload) }
        return try await URLSession.shared.data(for: request)
    }

    // MARK: Brands

    /// Saves a new brand from the person's first message. Retrying with the same `requestKey`
    /// returns the same brand, so a lost answer never creates two.
    func startBrand(prompt: String, requestKey: UUID) async throws -> StartedBrand {
        let body = StartBrandBody(prompt: prompt, requestKey: requestKey.uuidString.lowercased())
        let answer: StartedBrandResponse = try await send("POST", "/api/app/brands", body: body)
        return answer.project
    }

    /// The brand's conversation: the person's messages, Embel's replies and the turn that is open.
    func conversation(projectId: String) async throws -> BrandConversation {
        let answer: ConversationResponse = try await send(
            "GET", "/api/app/brands/\(projectId)/conversation", body: Optional<Empty>.none
        )
        return answer.conversation
    }

    /// Saves the person's choice among the open turn's options and opens the next step.
    func answer(projectId: String, turnId: String, optionIds: [String], revision: Int) async throws -> BrandConversation {
        let body = AnswerBody(turnId: turnId, optionIds: optionIds, expectedRevision: revision)
        let answer: ConversationResponse = try await send(
            "POST", "/api/app/brands/\(projectId)/answers", body: body
        )
        return answer.conversation
    }

    /// Saves a reply the person typed (an answer in their own words, or a question) as the next
    /// turn. It starts no AI work.
    func message(projectId: String, text: String, revision: Int) async throws -> BrandConversation {
        let body = MessageBody(text: text, expectedRevision: revision)
        let answer: ConversationResponse = try await send(
            "POST", "/api/app/brands/\(projectId)/messages", body: body
        )
        return answer.conversation
    }

    /// Applies Embel's reply to the open turn when it settles something by itself (an accepted
    /// answer, or a redirect to another step). It starts no AI work.
    func advance(projectId: String, turnId: String, revision: Int) async throws -> BrandConversation {
        let body = AdvanceBody(turnId: turnId, expectedRevision: revision)
        let answer: ConversationResponse = try await send(
            "POST", "/api/app/brands/\(projectId)/advance", body: body
        )
        return answer.conversation
    }

    /// Try again: asks Embel again for the open turn, as a new turn. It starts no AI work itself;
    /// the new turn is asked for like any other.
    func retry(projectId: String, turnId: String, revision: Int) async throws -> BrandConversation {
        let body = AdvanceBody(turnId: turnId, expectedRevision: revision)
        let answer: ConversationResponse = try await send(
            "POST", "/api/app/brands/\(projectId)/retry", body: body
        )
        return answer.conversation
    }

    /// Rates one of Embel's replies "up" or "down", or clears the rating with nil.
    func rateReply(projectId: String, turnId: String, rating: String?) async throws {
        let _: ReplyFeedbackAnswer = try await send(
            "PUT", "/api/projects/\(projectId)/reply-feedback", body: ReplyFeedbackBody(turnId: turnId, rating: rating)
        )
    }

    // MARK: Projects (rename, delete, restore)

    /// The brand's latest saved state (`GET /api/projects/{id}`).
    func savedProject(id: String) async throws -> SavedProject {
        let answer: ProjectAnswer = try await send("GET", "/api/projects/\(id)", body: Optional<Empty>.none)
        guard answer.project.id.lowercased() == id.lowercased() else { throw WebAPIError.unexpectedAnswer }
        return answer.project
    }

    /// Renames a brand: the name its card shows from then on, even after a brand name is chosen. The
    /// chosen brand name, logo and brand kit are not touched. The name is saved as a new revision of
    /// the latest saved brand, as the website's Rename does. Returns the revision that holds it.
    /// When the answer is lost or the brand changed meanwhile, the brand is read again before saying
    /// anything, so a name that was saved is never reported as a failure.
    func renameProject(id: String, to name: String) async throws -> Int {
        let saved: SavedProject
        do {
            saved = try await savedProject(id: id)
        } catch {
            throw Self.renameFailure(error)
        }
        // Already saved under this name (an earlier attempt whose answer was lost, or no change).
        if saved.displayName == name { return saved.currentRevision }
        guard case .object(var fields) = saved.context else { throw Self.renameFailure(WebAPIError.unexpectedAnswer) }
        fields["displayName"] = .string(name)
        let body = ProjectRenameBody(expectedRevision: saved.currentRevision, context: .object(fields))
        do {
            let answer: ProjectRevisionAnswer = try await send("PATCH", "/api/projects/\(id)", body: body)
            guard
                answer.revision.projectId.lowercased() == id.lowercased(),
                answer.revision.revision == saved.currentRevision + 1,
                answer.revision.context["displayName"]?.string == name
            else { throw WebAPIError.unexpectedAnswer }
            return answer.revision.revision
        } catch WebAPIError.signedOut {
            throw Self.renameFailure(WebAPIError.signedOut)
        } catch WebAPIError.refused(let code) where code != nil && code != "conflict" {
            throw Self.renameFailure(WebAPIError.refused(code))
        } catch {
            if error is CancellationError { throw error }
            // A conflict, a lost answer or a server failure may hide a saved name. If the brand
            // can't be read either, the first failure is the one to report.
            do {
                let reloaded = try await savedProject(id: id)
                if reloaded.currentRevision > saved.currentRevision, reloaded.displayName == name {
                    return reloaded.currentRevision
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {}
            if case WebAPIError.busy = error {
                throw ProjectChangeFailure(
                    message: "This project changed while you were renaming it. Try again to save the new name.",
                    recovery: .retry
                )
            }
            throw Self.renameFailure(error)
        }
    }

    private static func renameFailure(_ error: Error) -> ProjectChangeFailure {
        switch error {
        case WebAPIError.signedOut: return ProjectChangeFailure(message: WebAPIError.signedOut.message, recovery: .none)
        case WebAPIError.refused(.some("not_found")):
            return ProjectChangeFailure(message: "This project is no longer available to this account.", recovery: .refresh)
        default:
            return ProjectChangeFailure(message: "The name couldn’t be saved. Check your connection and try again.", recovery: .retry)
        }
    }

    /// Moves a brand to Deleted projects (`delete`), or brings it back (`restore`). Deleting also asks
    /// the server to stop the brand's AI work; restoring never restarts it. The change is tied to the
    /// revision and lifecycle version the person saw, so a brand that changed elsewhere is never
    /// changed by mistake. A lost answer is settled by reading the brand, never by sending again.
    func changeDeletion(
        id: String, revision: Int, lifecycleVersion: Int, delete: Bool
    ) async throws -> ProjectLifecycle {
        let body = ProjectDeletionBody(
            expectedRevision: revision, expectedLifecycleVersion: lifecycleVersion, stopActiveWork: delete ? true : nil
        )
        do {
            let answer: ProjectLifecycleAnswer = try await send(
                delete ? "POST" : "DELETE", "/api/projects/\(id)/deletion", body: body
            )
            let saved = answer.project
            guard
                saved.id.lowercased() == id.lowercased(),
                saved.currentRevision == revision,
                saved.lifecycleVersion == lifecycleVersion + 1,
                (saved.deletionState != .active) == delete
            else { throw WebAPIError.unexpectedAnswer }
            return saved
        } catch WebAPIError.signedOut {
            throw ProjectChangeFailure(message: WebAPIError.signedOut.message, recovery: .none)
        } catch WebAPIError.refused(let code) where code != "conflict" {
            throw ProjectChangeFailure(
                message: code == "not_found"
                    ? "This project is no longer available here. Refresh projects to check its current state."
                    : "This change could not be made. Refresh projects before trying again.",
                recovery: .refresh
            )
        } catch {
            if error is CancellationError { throw error }
            return try await settleDeletion(id: id, revision: revision, lifecycleVersion: lifecycleVersion, delete: delete)
        }
    }

    /// Reads where a brand's deletion stands after an answer was lost, and says what happened.
    func settleDeletion(
        id: String, revision: Int, lifecycleVersion: Int, delete: Bool
    ) async throws -> ProjectLifecycle {
        let saved: ProjectLifecycle
        do {
            saved = try await projectLifecycle(id: id)
        } catch WebAPIError.signedOut {
            throw ProjectChangeFailure(message: WebAPIError.signedOut.message, recovery: .none)
        } catch {
            if error is CancellationError { throw error }
            throw ProjectChangeFailure(
                message: delete
                    ? "Moving this project to Deleted projects could not be confirmed. Check its status before trying again."
                    : "Restoring this project could not be confirmed. Check its status before trying again.",
                recovery: .checkStatus
            )
        }
        if saved.currentRevision == revision, saved.lifecycleVersion == lifecycleVersion + 1,
           (saved.deletionState != .active) == delete {
            return saved
        }
        if saved.currentRevision == revision, saved.lifecycleVersion == lifecycleVersion,
           (saved.deletionState != .active) != delete {
            throw ProjectChangeFailure(
                message: delete
                    ? "The deletion has not been confirmed. You can try again safely."
                    : "The restoration has not been confirmed. You can try again safely.",
                recovery: .retry
            )
        }
        throw ProjectChangeFailure(
            message: "This project changed since it was loaded. Refresh projects before trying again.",
            recovery: .refresh
        )
    }

    /// Where a brand's deletion stands (`GET /api/projects/{id}/deletion`).
    func projectLifecycle(id: String) async throws -> ProjectLifecycle {
        let answer: ProjectLifecycleAnswer = try await send(
            "GET", "/api/projects/\(id)/deletion", body: Optional<Empty>.none
        )
        guard answer.project.id.lowercased() == id.lowercased() else { throw WebAPIError.unexpectedAnswer }
        return answer.project
    }

    /// One page of Deleted projects, newest first (`GET /api/projects/page?state=deleted`, the read the
    /// website's Deleted projects page uses). Names follow the same rule as the active list.
    func deletedProjects(after cursor: BrandCursor?, limit: Int = 50) async throws -> DeletedProjectPage {
        var query = [URLQueryItem(name: "state", value: "deleted"), URLQueryItem(name: "limit", value: String(limit))]
        if let cursor {
            query.append(URLQueryItem(name: "cursorCreatedAt", value: cursor.createdAt))
            query.append(URLQueryItem(name: "cursorId", value: cursor.id))
        }
        var components = URLComponents()
        components.path = "/api/projects/page"
        components.queryItems = query
        // A "+" in a time zone would be read as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let path = components.string else { throw WebAPIError.unexpectedAnswer }
        let answer: ProjectPageAnswer = try await send("GET", path, body: Optional<Empty>.none)
        guard answer.items.allSatisfy({ $0.ownerId.lowercased() == answer.ownerId.lowercased() && $0.deletionState != .active })
        else { throw WebAPIError.unexpectedAnswer }
        let projects = answer.items.map { item in
            DeletedProject(
                id: item.id, name: item.title, revision: item.currentRevision,
                lifecycleVersion: item.lifecycleVersion, state: item.deletionState,
                createdAt: Timestamps.date(from: item.createdAt),
                cursor: BrandCursor(createdAt: item.createdAt, id: item.id)
            )
        }
        return DeletedProjectPage(
            projects: projects,
            next: answer.nextCursor.map { BrandCursor(createdAt: $0.createdAt, id: $0.id) }
        )
    }

    // MARK: Library

    /// One page of the Library: the files of the person's workspace, newest first. The server sends 40
    /// at a time unless it is asked for another number, up to 100.
    func library(
        tab: LibraryTab, projectId: String?, format: String?, after cursor: LibraryCursor?, limit: Int? = nil
    ) async throws -> LibraryPage {
        var query = [URLQueryItem(name: "tab", value: tab.rawValue)]
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        if let projectId { query.append(URLQueryItem(name: "projectId", value: projectId.lowercased())) }
        if let format { query.append(URLQueryItem(name: "format", value: format)) }
        if let cursor {
            let json = String(decoding: try JSONEncoder().encode(cursor), as: UTF8.self)
            query.append(URLQueryItem(name: "cursor", value: json))
        }
        var components = URLComponents()
        components.queryItems = query
        // A "+" in a time zone would be read as a space on the way in.
        let encoded = (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        return try await send("GET", "/api/assets?\(encoded)", body: Optional<Empty>.none)
    }

    /// The bytes of a stored file, checked against the hash its record carries, so what is shown or
    /// shared is exactly the file Embel saved. Pictures come through the private preview route;
    /// other files through a signed address that lasts a minute.
    func file(of version: AssetVersion) async throws -> Data {
        let data: Data
        if version.canPreview {
            data = try await bytes("/api/assets/\(version.versionId)/preview", accept: version.previewMime)
        } else {
            let download: AssetDownload = try await send(
                "GET", "/api/assets/\(version.versionId)/download", body: Optional<Empty>.none
            )
            guard download.versionId.lowercased() == version.versionId.lowercased(),
                  download.contentHash == version.contentHash, download.url.scheme == "https"
            else { throw WebAPIError.unexpectedAnswer }
            // The signed address is the storage service's own: no login goes with it.
            let (status, body) = try await exchange(URLRequest(url: download.url))
            guard status == 200 else {
                Log.files.error("A file's signed address answered \(status, privacy: .public)")
                throw WebAPIError.unexpectedAnswer
            }
            data = body
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == version.contentHash else {
            Log.files.error("A file's bytes did not match its hash (version \(version.versionId, privacy: .public))")
            throw WebAPIError.unexpectedAnswer
        }
        return data
    }

    // MARK: Attached files

    /// Uploads one picture as an attached file and returns its id. The server checks the bytes
    /// against the hash and reads the picture before accepting it; a retry with the same request
    /// key returns the first upload.
    func upload(_ picture: AttachedPicture) async throws -> String {
        guard let name = picture.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw WebAPIError.unexpectedAnswer
        }
        let answer: UploadedAttachmentResponse = try await sendBytes(
            "POST", "/api/home/attachments", data: picture.data, contentType: picture.mimeType,
            headers: [
                "X-Fluid-Attachment-Name": name,
                "X-Fluid-Request-Key": picture.requestKey.uuidString.lowercased(),
                "X-Fluid-Content-Hash": picture.contentHash,
            ]
        )
        return answer.attachment.id
    }

    /// Adds uploaded files to a brand. Repeating the call with the same files is harmless.
    func attach(projectId: String, attachmentIds: [String]) async throws {
        let _: BriefFilesResponse = try await send(
            "POST", "/api/projects/\(projectId)/brief-files", body: AttachFilesBody(attachmentIds: attachmentIds)
        )
    }

    /// How many files the brand already holds.
    func attachedFileCount(projectId: String) async throws -> Int {
        let answer: BriefFilesResponse = try await send(
            "GET", "/api/projects/\(projectId)/brief-files", body: Optional<Empty>.none
        )
        return answer.files.count
    }

    /// Asks Embel to read the brand's files (no credits) and returns the run to follow.
    func readAttachedFiles(projectId: String) async throws -> String {
        let body = ReadFilesBody(kind: "brief.read_files", idempotencyKey: "brief-files-\(UUID().uuidString.lowercased())")
        let answer: GenerationRunResponse = try await send(
            "POST", "/api/projects/\(projectId)/generations", body: body, signed: true
        )
        return answer.run.id
    }

    /// Whether a reading is still under way.
    func isReadingAttachedFiles(projectId: String, runId: String) async throws -> Bool {
        let answer: GenerationRunsResponse = try await send(
            "GET", "/api/projects/\(projectId)/generations?kind=brief.read_files", body: Optional<Empty>.none
        )
        guard let run = answer.runs.first(where: { $0.id == runId }) else { return false }
        return ["queued", "running"].contains(run.status)
    }

    /// Sends raw bytes (an uploaded picture) and decodes the JSON answer.
    func sendBytes<Answer: Decodable>(
        _ method: String, _ path: String, data: Data, contentType: String, headers: [String: String] = [:]
    ) async throws -> Answer {
        var request = try await self.request(method, path, timeout: 60).request
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return try decoded(try await accepted(request, upload: data), answering: request)
    }

    /// Sends a JSON body and returns the answer's raw bytes (a download such as the data export).
    func sendForBytes<Body: Encodable>(
        _ method: String, _ path: String, body: Body, accept: String, timeout: TimeInterval = 60
    ) async throws -> Data {
        var request = try await self.request(method, path, accept: accept, timeout: timeout).request
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await accepted(request)
    }

    func bytes(_ path: String, accept: String) async throws -> Data {
        try await accepted(try await self.request("GET", path, accept: accept, timeout: 30).request)
    }

    // MARK: AI steps

    /// Asks Embel for the open turn, as the website's project page does. The server gives the key,
    /// so a repeated tap, a retry or the website asking for the same step all reuse one run. `model` is
    /// the AI model the person picked, or nil for Embel's default.
    func ask(projectId: String, turn: BrandConversation.OpenTurn, model: String? = nil) async throws {
        let body = StartGenerationBody(
            kind: turn.kind,
            idempotencyKey: turn.idempotencyKey,
            input: .init(expectedRevision: turn.inputRevision, model: model)
        )
        let _: GenerationRunResponse = try await send(
            "POST", "/api/projects/\(projectId)/generations", body: body, signed: true
        )
    }

    /// The AI models the person can pick for the brand conversation, Embel's default first.
    func aiModels() async throws -> [AIModelOption] {
        let answer: AIModelsResponse = try await send("GET", "/api/models", body: Optional<Empty>.none)
        return answer.models
    }

    // MARK: App Attest

    /// A one-time challenge to attest a new App Attest key with. 503 (`unavailable`) while the server
    /// has App Attest switched off.
    private func attestChallenge() async throws -> String {
        let answer: AttestChallengeResponse = try await send(
            "POST", "/api/app/attest/challenge", body: Optional<Empty>.none
        )
        return answer.challenge
    }

    /// Registers a key Apple has just attested, for the signed-in account.
    private func registerAttestedKey(keyId: String, attestation: Data, challenge: String) async throws {
        let body = AttestKeyBody(keyId: keyId, attestation: attestation.base64EncodedString(), challenge: challenge)
        let _: AttestKeyResponse = try await send("POST", "/api/app/attest/keys", body: body)
    }

    // MARK: Account

    /// Permanently deletes the signed-in account: its brands, files and workspaces, any paid plan
    /// and the login itself (`POST /api/account/deletion`, the route the website's Settings uses).
    /// The server refuses unless the person signed in within the last 15 minutes.
    func deleteAccount(confirmEmail: String) async throws {
        // Rows, files and the login are deleted inside this one request; a large account takes a while.
        let _: AccountDeleted = try await send(
            "POST", "/api/account/deletion", body: DeleteAccountBody(confirmEmail: confirmEmail), timeout: 300
        )
    }

    // MARK: Apple In-App Purchase

    /// Sends a verified App Store transaction to the server, which checks Apple's signature and gives
    /// the workspace its plan. Throws `AppleTransactionFailure`, whose `definite` says whether the
    /// transaction may be finished (the server answered for good) or must stay for a retry.
    func recordAppleTransaction(_ signedTransaction: String, workspaceId: String) async throws -> BillingSummary {
        // Apple has already taken the payment when this runs, so every failure here says whether the
        // server answered: one that didn't (no connection, no login, an unreadable answer) is sent again.
        let status: Int
        let data: Data
        var request: URLRequest
        do {
            request = try await self.request("POST", "/api/billing/apple/transactions", timeout: 30).request
            request.setValue(workspaceId.lowercased(), forHTTPHeaderField: "X-Embel-Workspace")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(AppleTransactionBody(signedTransaction: signedTransaction))
            (status, data) = try await exchange(request)
        } catch WebAPIError.signedOut {
            throw AppleTransactionFailure(status: 401, code: nil)
        } catch is WebAPIError {
            throw AppleTransactionFailure(status: nil, code: nil)
        }
        guard (200..<300).contains(status) else {
            let failure = AppleTransactionFailure(status: status, code: Self.errorCode(in: data))
            Log.purchases.error("The server did not record a purchase: \(Log.summary(of: failure), privacy: .public)")
            throw failure
        }
        do {
            let answer: AppleBillingAnswer = try decoded(data, answering: request)
            return answer.billing
        } catch {
            throw AppleTransactionFailure(status: nil, code: nil)
        }
    }

    // MARK: Transport

    struct Empty: Encodable {}

    /// Sends a request and decodes its answer. A `signed` request (one that starts AI work) carries an
    /// App Attest assertion when the app can make one. If the server refuses it as unverified, it is
    /// sent once more with a fresh assertion, then once with a newly attested key. `workspaceId` names the
    /// workspace it is about; without one the server takes the workspace the person is in.
    func send<Body: Encodable, Answer: Decodable>(
        _ method: String, _ path: String, body: Body?, signed: Bool = false, workspaceId: String? = nil,
        timeout: TimeInterval = 30
    ) async throws -> Answer {
        guard signed else {
            return try await sendOnce(
                method, path, body: body, signed: false, workspaceId: workspaceId, timeout: timeout
            )
        }
        do {
            return try await sendOnce(
                method, path, body: body, signed: true, workspaceId: workspaceId, timeout: timeout
            )
        } catch WebAPIError.refused(.some("app_attest_required")) {
            // Two requests signed at once can reach the server out of order; a fresh signature fixes that.
        }
        do {
            return try await sendOnce(
                method, path, body: body, signed: true, workspaceId: workspaceId, timeout: timeout
            )
        } catch WebAPIError.refused(.some("app_attest_required")) {
            // The server doesn't know this key (a reinstall, or it was revoked): attest a new one.
            let (_, userId) = try await login()
            await attestor.forgetKey(for: userId)
        }
        return try await sendOnce(method, path, body: body, signed: true, workspaceId: workspaceId, timeout: timeout)
    }

    private func sendOnce<Body: Encodable, Answer: Decodable>(
        _ method: String, _ path: String, body: Body?, signed: Bool, workspaceId: String?, timeout: TimeInterval
    ) async throws -> Answer {
        let made = try await self.request(method, path, timeout: timeout)
        var request = made.request
        if let workspaceId { request.setValue(workspaceId.lowercased(), forHTTPHeaderField: "X-Embel-Workspace") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        if signed {
            let headers = await attestor.headers(
                method: method,
                path: request.url?.absoluteURL.path(percentEncoded: true) ?? path,
                body: request.httpBody ?? Data(),
                userId: made.userId,
                challenge: { [self] in try await attestChallenge() },
                register: { [self] keyId, attestation, challenge in
                    try await registerAttestedKey(keyId: keyId, attestation: attestation, challenge: challenge)
                }
            )
            for (name, value) in headers ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
        }
        return try decoded(try await accepted(request), answering: request)
    }

    /// A request to the web app as the signed-in person, and whose login it carries.
    private func request(
        _ method: String, _ path: String, accept: String = "application/json", timeout: TimeInterval
    ) async throws -> (request: URLRequest, userId: String) {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await login()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return (request, userId)
    }

    /// The person's access token and user id. `credentials` says `WebAPIError.signedOut` when the
    /// session has ended; a login that can't be read for another reason (refreshing it needs the
    /// network) counts as no connection.
    private func login() async throws -> (token: String, userId: String) {
        do {
            return try await credentials()
        } catch let error as WebAPIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            Log.api.error("The login could not be read: \(Log.summary(of: error), privacy: .public)")
            throw WebAPIError.offline
        }
    }

    /// Sends a request and returns the answer's status and body, whatever the status.
    private func exchange(_ request: URLRequest, upload: Data? = nil) async throws -> (status: Int, body: Data) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(request, upload)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            Log.api.error("\(Self.name(of: request), privacy: .public) got no answer: \(Log.summary(of: error), privacy: .public)")
            throw WebAPIError.offline
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw WebAPIError.unexpectedAnswer }
        return (status, data)
    }

    /// Sends a request and returns the body of a successful answer. Any other status is thrown as
    /// the failure it stands for.
    private func accepted(_ request: URLRequest, upload: Data? = nil) async throws -> Data {
        let (status, body) = try await exchange(request, upload: upload)
        guard (200..<300).contains(status) else {
            let failure = WebAPIError(status: status, code: Self.errorCode(in: body))
            Log.api.notice(
                "\(Self.name(of: request), privacy: .public) answered \(status, privacy: .public): \(Log.summary(of: failure), privacy: .public)"
            )
            throw failure
        }
        return body
    }

    /// Reads a successful answer. One that doesn't fit is `.unexpectedAnswer`; the log says which
    /// field didn't fit.
    private func decoded<Answer: Decodable>(_ body: Data, answering request: URLRequest) throws -> Answer {
        do {
            return try JSONDecoder().decode(Answer.self, from: body)
        } catch {
            Log.api.error(
                "The answer to \(Self.name(of: request), privacy: .public) could not be read: \(Log.summary(of: error), privacy: .public)"
            )
            throw WebAPIError.unexpectedAnswer
        }
    }

    /// The code a refusal carries (`{"error": {"code": …}}`). A refusal without one is told by its status.
    static func errorCode(in body: Data) -> String? {
        (try? JSONDecoder().decode(ErrorAnswer.self, from: body))?.error.code
    }

    /// "POST /api/projects/…/generations": the method and the path, without the query (a search's
    /// words travel there).
    private static func name(of request: URLRequest) -> String {
        "\(request.httpMethod ?? "GET") \(request.url?.path ?? "")"
    }
}

/// Why a request to the web app failed, in words the person can act on.
enum WebAPIError: Error, Equatable {
    case signedOut
    case outOfCredits
    case busy
    case unavailable
    case tooManyRequests
    /// Today's limit for this kind of step is reached (`daily_limit`).
    case dailyLimit
    /// The AI model asked for is switched off (`model_unavailable`). No credits were used.
    case modelUnavailable
    case refused(String?)
    case offline
    case unexpectedAnswer

    init(status: Int, code: String?) {
        switch status {
        case 401: self = .signedOut
        case 402: self = .outOfCredits
        case 409 where code == "model_unavailable": self = .modelUnavailable
        // Conflicts that say what to do (a style's, a workspace's) keep their code; the rest mean busy.
        case 409: self = code.map { Self.namedConflicts.contains($0) || $0.hasPrefix("style_") } == true ? .refused(code) : .busy
        case 429: self = code == "daily_limit" ? .dailyLimit : .tooManyRequests
        case 503: self = .unavailable
        default: self = .refused(code)
        }
    }

    private static let namedConflicts: Set<String> = [
        "workspace_full", "already_member", "owner_cannot_leave", "last_workspace", "workspace_limit",
        "first_workspace", "workspace_unavailable", "transfer_owner_limit", "invitation_used",
    ]

    /// The server's code, when it gave one the app keeps.
    var code: String? {
        if case .refused(let code) = self { return code }
        return nil
    }

    var message: String {
        switch self {
        case .signedOut: "Your session ended. Sign in again to continue."
        case .outOfCredits: "You’re out of credits for this month. Your brand is saved; you can continue when your credits renew."
        case .busy: "Embel is already working on this step. Wait for it to finish, then try again."
        case .unavailable: "AI is unavailable right now. Your brand is saved; try again in a few minutes."
        case .tooManyRequests: "Too many requests at once. Wait a minute, then try again."
        case .dailyLimit: "You’ve reached today’s limit for this step. Try again tomorrow. Your conversation is saved."
        case .modelUnavailable: "That AI model isn’t available right now, so Embel is back on its default. No credits were used. Your conversation is saved. Try again."
        case .refused: "Embel couldn’t accept this request. Your brand is saved; try again."
        case .offline: "Embel can’t be reached. Check your connection and try again."
        case .unexpectedAnswer: "Embel sent an answer this app doesn’t understand yet. Update the app, or try again."
        }
    }
}

/// Why the server didn't record an App Store transaction.
struct AppleTransactionFailure: Error, Equatable {
    /// The HTTP status, or nil when no answer arrived.
    let status: Int?
    let code: String?

    /// The server answered for good (a 4xx other than sign-in and rate limits): the transaction can be
    /// finished. Otherwise it stays unfinished, and StoreKit offers it again for a retry.
    var definite: Bool {
        guard let status, (400..<500).contains(status) else { return false }
        return ![401, 408, 429].contains(status)
    }

    /// Where Apple takes requests for a refund.
    static let refunds = "reportaproblem.apple.com"

    /// What the server answers when the workspace already pays another way.
    static func refused(by store: String?) -> AppleTransactionFailure {
        switch store {
        case "stripe": AppleTransactionFailure(status: 409, code: "billing_active_stripe")
        case "google": AppleTransactionFailure(status: 409, code: "billing_active_google")
        default: AppleTransactionFailure(status: nil, code: nil)
        }
    }

    /// Said after Apple took the payment. Plans asks before (`PlanObstacle`), so a refusal here is about
    /// something that changed while the person was paying.
    @MainActor var message: String {
        let refund = " If Apple charged you, cancel the new plan in \(Platform.subscriptionSettingsShort) and ask for a refund at \(Self.refunds)."
        switch code {
        case "workspace_owner_required":
            return "Only the workspace owner can change the plan, so Embel can’t use this purchase." + refund
        case "workspace_unavailable", "not_found":
            return "This workspace isn’t available to you anymore, so Embel can’t use this purchase." + refund
        case "billing_active_stripe":
            return "This workspace already pays for its plan on the Embel website, so Embel can’t use this purchase." + refund
        case "billing_active_google":
            return "This workspace already pays for its plan through Google Play, so Embel can’t use this purchase." + refund
        case "apple_other_workspace":
            // Apple changed the plan its account already had, and tells the server so by itself.
            return "Your Apple account pays for another Embel workspace, so this purchase went there. If you don’t want it, cancel it in \(Platform.subscriptionSettingsShort) and ask for a refund at \(Self.refunds)."
        default: break
        }
        if status == 401 { return "Your session ended. Sign in again; your purchase is added to Embel after that." }
        if definite { return "Embel couldn’t confirm this purchase with Apple. \(Platform.tapCapitalized) Restore purchases to try again." }
        return "Apple confirmed the purchase, but Embel couldn’t record it yet. Embel tries again by itself; you can also \(Platform.tap) Restore purchases."
    }

    /// Said instead when Restore purchases sent a plan bought before: nothing was charged, and the plan
    /// may well be in use where it belongs.
    var restoreNotice: String? {
        switch code {
        case "workspace_owner_required", "workspace_unavailable", "not_found":
            "This Apple account’s plan is for a workspace you don’t own, so there’s nothing to restore here."
        case "apple_other_workspace":
            "This Apple account’s plan is for another workspace, so there’s nothing to restore here."
        default: nil
        }
    }
}

struct ErrorAnswer: Decodable {
    struct Detail: Decodable { let code: String? }
    let error: Detail
}

private struct AppleTransactionBody: Encodable { let signedTransaction: String }
private struct AppleBillingAnswer: Decodable { let billing: BillingSummary }
private struct DeleteAccountBody: Encodable { let confirmEmail: String }
private struct AccountDeleted: Decodable { let deleted: Bool }

private struct StartBrandBody: Encodable {
    let prompt: String
    let requestKey: String
}

private struct StartGenerationBody: Encodable {
    struct Input: Encodable {
        let expectedRevision: Int
        /// Left out of the request when nil.
        let model: String?
    }
    let kind: String
    let idempotencyKey: String
    let input: Input
}

private struct AnswerBody: Encodable {
    let turnId: String
    let optionIds: [String]
    let expectedRevision: Int
}

private struct MessageBody: Encodable {
    let text: String
    let expectedRevision: Int
}

private struct AdvanceBody: Encodable {
    let turnId: String
    let expectedRevision: Int
}

/// The rating is always sent, as null when it is cleared.
private struct ReplyFeedbackBody: Encodable {
    let turnId: String
    let rating: String?

    enum CodingKeys: String, CodingKey { case turnId, rating }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(turnId, forKey: .turnId)
        try container.encode(rating, forKey: .rating)
    }
}
private struct ReplyFeedbackAnswer: Decodable { let turnId: String }

private struct AttestKeyBody: Encodable {
    let keyId: String
    let attestation: String
    let challenge: String
}

private struct AttestChallengeResponse: Decodable { let challenge: String }
private struct AttestKeyResponse: Decodable { let keyId: String }

private struct AttachFilesBody: Encodable { let attachmentIds: [String] }

private struct ReadFilesBody: Encodable {
    let kind: String
    let idempotencyKey: String
}

private struct UploadedAttachmentResponse: Decodable {
    struct Attachment: Decodable { let id: String }
    let attachment: Attachment
}

private struct BriefFilesResponse: Decodable {
    struct File: Decodable {}
    let files: [File]
}

private struct GenerationRunsResponse: Decodable {
    struct Run: Decodable {
        let id: String
        let status: String
    }
    let runs: [Run]
}

private struct ConversationResponse: Decodable { let conversation: BrandConversation }
private struct StartedBrandResponse: Decodable { let project: StartedBrand }
private struct GenerationRunResponse: Decodable { let run: GenerationRun }
private struct AIModelsResponse: Decodable { let models: [AIModelOption] }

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
