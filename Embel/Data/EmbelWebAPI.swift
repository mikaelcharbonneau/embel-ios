import CryptoKit
import Foundation

/// The web app's API (`/api/...`), called as the signed-in person. Each request carries their Supabase
/// access token (`Authorization: Bearer`) and their user id (`X-Embel-Account`), the way the website's
/// requests carry its session cookie. See docs/iphone-app-access.md in the web app's repository.
final class EmbelWebAPI: Sendable {
    typealias Credentials = @Sendable () async throws -> (token: String, userId: String)

    private let baseURL: URL
    private let credentials: Credentials
    /// Signs the requests that start AI work with Apple App Attest (see `AppAttest.swift`).
    private let attestor: AppAttestor

    init(baseURL: URL, attestor: AppAttestor = AppAttestor(), credentials: @escaping Credentials) {
        self.baseURL = baseURL
        self.attestor = attestor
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
            // A conflict, a lost answer or a server failure may hide a saved name.
            if let reloaded = try? await savedProject(id: id),
               reloaded.currentRevision > saved.currentRevision, reloaded.displayName == name {
                return reloaded.currentRevision
            }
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

    /// One page of the Library: the files of the person's workspace, newest first.
    func library(
        tab: LibraryTab, projectId: String?, format: String?, after cursor: LibraryCursor?
    ) async throws -> LibraryPage {
        var query = [URLQueryItem(name: "tab", value: tab.rawValue)]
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
            do {
                let (body, response) = try await URLSession.shared.data(from: download.url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw WebAPIError.unexpectedAnswer }
                data = body
            } catch let error as WebAPIError {
                throw error
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {
                throw WebAPIError.offline
            }
        }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == version.contentHash else { throw WebAPIError.unexpectedAnswer }
        return data
    }

    // MARK: Attached files

    /// Uploads one picture as an attached file and returns its id. The server checks the bytes
    /// against the hash and reads the picture before accepting it; a retry with the same request
    /// key returns the first upload.
    func upload(_ picture: AttachedPicture) async throws -> String {
        guard let url = URL(string: "/api/home/attachments", relativeTo: baseURL),
              let name = picture.name.addingPercentEncoding(withAllowedCharacters: .alphanumerics)
        else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(picture.mimeType, forHTTPHeaderField: "Content-Type")
        request.setValue(name, forHTTPHeaderField: "X-Fluid-Attachment-Name")
        request.setValue(picture.requestKey.uuidString.lowercased(), forHTTPHeaderField: "X-Fluid-Request-Key")
        request.setValue(picture.contentHash, forHTTPHeaderField: "X-Fluid-Content-Hash")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.upload(for: request, from: picture.data)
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
        guard let answer = try? JSONDecoder().decode(UploadedAttachmentResponse.self, from: data) else {
            throw WebAPIError.unexpectedAnswer
        }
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
        guard let url = URL(string: path, relativeTo: baseURL) else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 60
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (body, response): (Data, URLResponse)
        do {
            (body, response) = try await URLSession.shared.upload(for: request, from: data)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw WebAPIError.offline
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw WebAPIError.unexpectedAnswer }
        guard (200..<300).contains(status) else {
            let code = (try? JSONDecoder().decode(ErrorAnswer.self, from: body))?.error.code
            throw WebAPIError(status: status, code: code)
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: body) else { throw WebAPIError.unexpectedAnswer }
        return answer
    }

    /// Sends a JSON body and returns the answer's raw bytes (a download such as the data export).
    func sendForBytes<Body: Encodable>(
        _ method: String, _ path: String, body: Body, accept: String, timeout: TimeInterval = 60
    ) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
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
        return data
    }

    func bytes(_ path: String, accept: String) async throws -> Data {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw WebAPIError.offline
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw WebAPIError.unexpectedAnswer }
        guard (200..<300).contains(status) else { throw WebAPIError(status: status, code: nil) }
        return data
    }

    // MARK: AI steps

    /// Asks Embel for the open turn, as the website's project page does. The server gives the key,
    /// so a repeated tap, a retry or the website asking for the same step all reuse one run.
    func ask(projectId: String, turn: BrandConversation.OpenTurn) async throws {
        let body = StartGenerationBody(
            kind: turn.kind,
            idempotencyKey: turn.idempotencyKey,
            input: .init(expectedRevision: turn.inputRevision)
        )
        let _: GenerationRunResponse = try await send(
            "POST", "/api/projects/\(projectId)/generations", body: body, signed: true
        )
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
        guard let url = URL(string: "/api/billing/apple/transactions", relativeTo: baseURL) else {
            throw AppleTransactionFailure(status: nil, code: nil)
        }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue(workspaceId.lowercased(), forHTTPHeaderField: "X-Embel-Workspace")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(AppleTransactionBody(signedTransaction: signedTransaction))
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AppleTransactionFailure(status: nil, code: nil)
        }
        let status = (response as? HTTPURLResponse)?.statusCode
        guard let status, (200..<300).contains(status) else {
            let code = (try? JSONDecoder().decode(ErrorAnswer.self, from: data))?.error.code
            throw AppleTransactionFailure(status: status, code: code)
        }
        guard let answer = try? JSONDecoder().decode(AppleBillingAnswer.self, from: data) else {
            throw AppleTransactionFailure(status: nil, code: nil)
        }
        return answer.billing
    }

    // MARK: Transport

    struct Empty: Encodable {}

    /// Sends a request and decodes its answer. A `signed` request (one that starts AI work) carries an
    /// App Attest assertion when the app can make one. If the server refuses it as unverified, it is
    /// sent once more with a fresh assertion, then once with a newly attested key.
    func send<Body: Encodable, Answer: Decodable>(
        _ method: String, _ path: String, body: Body?, signed: Bool = false, timeout: TimeInterval = 30
    ) async throws -> Answer {
        guard signed else { return try await sendOnce(method, path, body: body, signed: false, timeout: timeout) }
        do {
            return try await sendOnce(method, path, body: body, signed: true, timeout: timeout)
        } catch WebAPIError.refused(.some("app_attest_required")) {
            // Two requests signed at once can reach the server out of order; a fresh signature fixes that.
        }
        do {
            return try await sendOnce(method, path, body: body, signed: true, timeout: timeout)
        } catch WebAPIError.refused(.some("app_attest_required")) {
            // The server doesn't know this key (a reinstall, or it was revoked): attest a new one.
            let (_, userId) = try await credentials()
            await attestor.forgetKey(for: userId)
        }
        return try await sendOnce(method, path, body: body, signed: true, timeout: timeout)
    }

    private func sendOnce<Body: Encodable, Answer: Decodable>(
        _ method: String, _ path: String, body: Body?, signed: Bool, timeout: TimeInterval
    ) async throws -> Answer {
        guard let url = URL(string: path, relativeTo: baseURL) else { throw WebAPIError.unexpectedAnswer }
        let (token, userId) = try await credentials()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(userId, forHTTPHeaderField: "X-Embel-Account")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        if signed {
            let headers = await attestor.headers(
                method: method,
                path: url.absoluteURL.path(percentEncoded: true),
                body: request.httpBody ?? Data(),
                userId: userId,
                challenge: { [self] in try await attestChallenge() },
                register: { [self] keyId, attestation, challenge in
                    try await registerAttestedKey(keyId: keyId, attestation: attestation, challenge: challenge)
                }
            )
            for (name, value) in headers ?? [:] { request.setValue(value, forHTTPHeaderField: name) }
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
    /// Today's limit for this kind of step is reached (`daily_limit`).
    case dailyLimit
    case refused(String?)
    case offline
    case unexpectedAnswer

    init(status: Int, code: String?) {
        switch status {
        case 401: self = .signedOut
        case 402: self = .outOfCredits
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

    var message: String {
        switch code {
        case "workspace_owner_required": return "Only the workspace owner can change the plan."
        case "billing_active_stripe":
            return "This workspace already pays for its plan on the Embel website. Manage it there."
        case "billing_active_google":
            return "This workspace pays for its plan through Google Play. Change or cancel it in the Google Play Store app."
        case "apple_other_workspace":
            return "Your Apple ID already pays for another Embel workspace. Change or cancel that plan in your iPhone’s Settings."
        default: break
        }
        if status == 401 { return "Your session ended. Sign in again; your purchase is added to Embel after that." }
        if definite { return "Embel couldn’t confirm this purchase with Apple. Tap Restore purchases to try again." }
        return "Apple confirmed the purchase, but Embel couldn’t record it yet. Embel tries again by itself; you can also tap Restore purchases."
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
    struct Input: Encodable { let expectedRevision: Int }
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
