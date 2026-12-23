import AuthenticationServices
import Foundation
import Supabase

/// Everything the app asks of Embel's backend. Reads go to Supabase directly with the signed-in
/// person's own login, so the database's row security decides what they can read, exactly as it
/// does for the web app. Anything that writes or starts AI work goes through the web app's API
/// (`webAPI`), signed in with the same login.
final class EmbelBackend: Sendable {
    private let client: SupabaseClient
    private let configuration: AppConfiguration
    /// The web app's API, for creating brands and AI steps.
    let webAPI: EmbelWebAPI

    /// Where Google sends the person back to after they sign in. It must be on the Supabase
    /// project's list of allowed redirect addresses (Authentication, URL Configuration).
    static let providerRedirect = URL(string: "embel://auth-callback")!

    init(configuration: AppConfiguration) {
        self.configuration = configuration
        let client = SupabaseClient(
            supabaseURL: configuration.supabaseURL,
            supabaseKey: configuration.publishableKey
        )
        self.client = client
        webAPI = EmbelWebAPI(baseURL: configuration.webURL) {
            do {
                // Reading the session refreshes the access token when it is about to expire.
                let session = try await client.auth.session
                return (session.accessToken, session.user.id.uuidString.lowercased())
            } catch let error as AuthError {
                // Supabase removes the stored session only when the server has ended it. A refresh
                // refused for another reason (too many requests, a server fault) keeps it, so that
                // is thrown on as it is, like having no network, for the web API to report as no
                // connection. Only a session that is gone means signed out.
                guard client.auth.currentSession == nil else { throw error }
                Log.auth.notice("No session for a request: \(error.errorCode.rawValue, privacy: .public)")
                throw WebAPIError.signedOut
            }
        }
    }

    // MARK: Session

    /// The email of the signed-in person, or `nil` when nobody is signed in. Reading the session
    /// refreshes it when it has expired; the session itself is kept in the Keychain by Supabase.
    ///
    /// A session that could not be refreshed just now (the app was opened without a connection) is
    /// still a session: the person stays signed in, and each screen says what it couldn't load.
    /// Supabase removes the stored session itself when the server says it has ended (signed out
    /// elsewhere, expired for good, the refresh token already used, the account banned), so a login
    /// that was revoked or deleted still ends here.
    func currentEmail() async -> String? {
        do {
            return try await client.auth.session.user.email ?? ""
        } catch {
            guard let stored = client.auth.currentSession else { return nil }
            Log.auth.error("The session could not be refreshed on opening: \(Self.summary(of: error), privacy: .public)")
            return stored.user.email ?? ""
        }
    }

    /// An error from Supabase in words safe to log: its code, never its message.
    private static func summary(of error: any Error) -> String {
        if let error = error as? AuthError { return "AuthError(\(error.errorCode.rawValue))" }
        return Log.summary(of: error)
    }

    /// Forgets the session on this device after Supabase gave one the app must not keep.
    private func dropSession() async {
        do {
            try await client.auth.signOut(scope: .local)
        } catch {
            Log.auth.error("The session could not be removed from this device: \(Self.summary(of: error), privacy: .public)")
        }
    }

    func signIn(email: String, password: String) async throws -> String {
        let session = try await client.auth.signIn(email: email, password: password)
        return session.user.email ?? email
    }

    // MARK: Email accounts

    /// Creates an account with an email and password, as the website's Create account does. A
    /// confirmation email goes out with a link back to this app. An address that already has an
    /// account gets the same answer as a new one, so the app never tells whether an account exists.
    func signUp(email: String, password: String) async throws -> SignUpOutcome {
        do {
            let response = try await client.auth.signUp(email: email, password: password, redirectTo: Self.providerRedirect)
            guard case .session(let session) = response else { return .confirmationRequired }
            // The same rule as signing in: no session without a confirmed email address.
            guard session.user.emailConfirmedAt != nil else {
                await dropSession()
                return .confirmationRequired
            }
            return .signedIn(email: session.user.email ?? email)
        } catch let error as AuthError where error.errorCode == .userAlreadyExists || error.errorCode == .emailExists {
            return .confirmationRequired
        }
    }

    /// Sends the sign-up confirmation email again. Succeeds whether or not the address has an account.
    func resendConfirmation(email: String) async throws {
        try await client.auth.resend(email: email, type: .signup, emailRedirectTo: Self.providerRedirect)
    }

    /// Emails a link for choosing a new password. Succeeds whether or not the address has an account.
    func requestPasswordReset(email: String) async throws {
        try await client.auth.resetPasswordForEmail(email, redirectTo: Self.providerRedirect)
    }

    /// Finishes an email link (a confirmation or a password reset) opened on this device: the link
    /// carries a one-time code that only the app that asked for it can exchange for a session.
    func finishEmailLink(_ url: URL) async throws -> String {
        let session = try await client.auth.session(from: url)
        guard session.user.emailConfirmedAt != nil else {
            await dropSession()
            throw BackendError.emailNotConfirmed
        }
        return session.user.email ?? ""
    }

    /// Sets a new password for the signed-in account (after a password reset link).
    func updatePassword(_ password: String) async throws {
        _ = try await client.auth.update(user: UserAttributes(password: password))
    }

    /// The sign-in services switched on in the Supabase project ("google", "apple"), read from its
    /// public settings as the web app does. Uncertain means none: their buttons are then not shown.
    func enabledProviders() async -> Set<String> {
        var request = URLRequest(url: configuration.supabaseURL.appendingPathComponent("auth/v1/settings"))
        request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey")
        request.timeoutInterval = 5
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                Log.auth.error("The sign-in services could not be read: status \((response as? HTTPURLResponse)?.statusCode ?? 0, privacy: .public)")
                return []
            }
            return Self.providers(inSettings: data)
        } catch {
            Log.auth.error("The sign-in services could not be read: \(Self.summary(of: error), privacy: .public)")
            return []
        }
    }

    /// The services switched on in Supabase's public Auth settings (`{"external": {"google": true, …}}`).
    static func providers(inSettings data: Data) -> Set<String> {
        do {
            let settings = try JSONDecoder().decode(AuthSettings.self, from: data)
            return Set(settings.external.filter { $0.value }.keys)
        } catch {
            Log.auth.error("The sign-in services could not be read: \(Log.summary(of: error), privacy: .public)")
            return []
        }
    }

    /// Whether this build may offer Sign in with Apple at all (the capability is in the build).
    var appleSignInAvailable: Bool { configuration.appleSignIn }

    /// Finishes Sign in with Apple: Supabase checks the token Apple gave the app. `nonce` is the
    /// unhashed value whose SHA-256 went to Apple, so a token made for another request is refused.
    func signInWithApple(idToken: String, nonce: String, fullName: String?) async throws -> String {
        let session = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: nonce)
        )
        guard session.user.emailConfirmedAt != nil else {
            await dropSession()
            throw BackendError.emailNotConfirmed
        }
        // Apple gives the name only the first time, and never inside the token.
        if let fullName, !fullName.isEmpty {
            do {
                _ = try await client.auth.update(user: UserAttributes(data: ["full_name": .string(fullName)]))
            } catch {
                // The person is signed in all the same; they can set their name in Settings.
                Log.auth.error("The name Apple gave could not be saved: \(Self.summary(of: error), privacy: .public)")
            }
        }
        return session.user.email ?? ""
    }

    /// Permanently deletes the signed-in account on the server (the web app's own deletion), then
    /// forgets the session on this device.
    func deleteAccount(email: String) async throws {
        try await webAPI.deleteAccount(confirmEmail: email)
        await dropSession()
    }

    /// Opens Google's sign-in page in the system's sign-in sheet and finishes the session when it
    /// returns. Supabase runs the exchange with Google; the app never sees the Google password.
    func signInWithGoogle() async throws -> String {
        let session = try await client.auth.signInWithOAuth(
            provider: .google,
            redirectTo: Self.providerRedirect
        ) { (webSession: ASWebAuthenticationSession) in
            // Share the browser's cookies, so someone already signed in to Google is not asked again.
            webSession.prefersEphemeralWebBrowserSession = false
        }
        // The same rule as the web app: no session without a confirmed email address.
        guard session.user.emailConfirmedAt != nil else {
            await dropSession()
            throw BackendError.emailNotConfirmed
        }
        return session.user.email ?? ""
    }

    func signOut() async {
        // Signing out on this device must always work, even offline.
        await dropSession()
    }

    /// Tells the caller when the session ends for a reason other than the Sign out button (for
    /// example the account was deleted, or the refresh token was revoked).
    func signedOutEvents() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let task = Task {
                for await (event, _) in client.auth.authStateChanges where event == .signedOut {
                    continuation.yield()
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Workspaces and brands

    /// The id of the workspace the person works in: the one they chose last on any device, else their
    /// first (`public.current_workspace`).
    func currentWorkspaceId() async throws -> String {
        let id: String? = try await client.rpc("current_workspace").execute().value
        guard let id else { throw BackendError.noWorkspace }
        return id
    }

    func currentWorkspace() async throws -> Workspace {
        let id = try await currentWorkspaceId()
        let all: [Workspace] = try await client.rpc("list_my_workspaces").execute().value
        guard let workspace = all.first(where: { $0.id.lowercased() == id.lowercased() }) else {
            throw BackendError.noWorkspace
        }
        return workspace
    }

    /// One page of a workspace's brands, newest first, leaving out brands in the trash. The same
    /// read as the web app's Projects page (`src/server/data/project-pages.ts`).
    func brands(in workspace: Workspace, after cursor: BrandCursor?, limit: Int = 50) async throws -> BrandPage {
        var query = client.from("projects")
            .select("id,owner_id,title,current_revision,lifecycle_version,created_at")
            .eq("owner_id", value: workspace.id)
            .is("deleted_at", value: nil)
            .is("deletion_requested_at", value: nil)
        if let cursor {
            let at = Timestamps.filterValue(cursor.createdAt)
            query = query.or("created_at.lt.\(at),and(created_at.eq.\(at),id.lt.\(cursor.id))")
        }
        let rows: [ProjectRow] = try await query
            .order("created_at", ascending: false)
            .order("id", ascending: false)
            .limit(limit + 1)
            .execute()
            .value
        // Row security already limits the rows; a row from another workspace means something is
        // wrong, so show nothing rather than someone else's brand.
        guard rows.allSatisfy({ $0.owner_id.lowercased() == workspace.id.lowercased() }) else {
            throw BackendError.unexpectedAnswer
        }
        let page = Array(rows.prefix(limit))
        let details = await revisionDetails(for: page, in: workspace)
        let brands = page.map { row in
            let detail = details[row.id.lowercased()]
            return Brand(
                id: row.id,
                name: detail?.name ?? row.title,
                idea: detail?.idea,
                createdAt: Timestamps.date(from: row.created_at),
                cursor: BrandCursor(createdAt: row.created_at, id: row.id),
                revision: row.current_revision,
                lifecycleVersion: row.lifecycle_version
            )
        }
        return BrandPage(brands: brands, next: rows.count > limit ? brands.last?.cursor : nil)
    }

    /// The workspace's plan and the credits left this month (`public.get_credit_summary`, the read
    /// the web app uses). `nil` when it cannot be read, so the app shows nothing rather than a guess.
    func creditSummary(for workspace: Workspace) async -> CreditSummary? {
        do {
            return try await client.rpc("get_credit_summary", params: ["p_workspace_id": workspace.id]).execute().value
        } catch is CancellationError {
            return nil
        } catch {
            Log.data.error("The credits could not be read: \(Log.summary(of: error), privacy: .public)")
            return nil
        }
    }

    /// Each brand's visible name from its current saved revision. Names are display details only:
    /// if they cannot be read, the saved titles are shown instead.
    private func revisionDetails(for rows: [ProjectRow], in workspace: Workspace) async -> [String: RevisionDetail] {
        var details: [String: RevisionDetail] = [:]
        let chunkSize = 25 // Keeps each request address short.
        for start in stride(from: 0, to: rows.count, by: chunkSize) {
            let chunk = rows[start..<min(start + chunkSize, rows.count)]
            let filter = chunk
                .map { "and(project_id.eq.\($0.id),revision.eq.\($0.current_revision))" }
                .joined(separator: ",")
            let found: [RevisionNameRow]
            do {
                found = try await client.from("project_revisions")
                    .select("project_id,owner_id,revision,selected_name:context->>selectedName,display_name:context->>displayName,description:context->>description")
                    .eq("owner_id", value: workspace.id)
                    .or(filter)
                    .limit(chunk.count)
                    .execute()
                    .value
            } catch {
                if !(error is CancellationError) {
                    Log.data.error("Brand names could not be read; saved titles are shown: \(Log.summary(of: error), privacy: .public)")
                }
                continue
            }
            for row in found where row.owner_id.lowercased() == workspace.id.lowercased() {
                details[row.project_id.lowercased()] = RevisionDetail(
                    displayName: row.display_name, selectedName: row.selected_name, description: row.description
                )
            }
        }
        return details
    }
}

enum SignUpOutcome: Equatable {
    case signedIn(email: String)
    /// A confirmation email is on its way (or the address already has an account).
    case confirmationRequired
}

enum BackendError: Error {
    case noWorkspace
    case emailNotConfirmed
    case unexpectedAnswer
}

/// True when Supabase refused the email and password together.
func isWrongCredentials(_ error: Error) -> Bool {
    (error as? AuthError)?.errorCode == .invalidCredentials
}

/// True when the account exists but its email address has not been confirmed yet.
func isEmailNotConfirmed(_ error: Error) -> Bool {
    if case BackendError.emailNotConfirmed = error { return true }
    return (error as? AuthError)?.errorCode == .emailNotConfirmed
}

/// True when Supabase refused an account request because too many were made.
func isRateLimited(_ error: Error) -> Bool {
    let code = (error as? AuthError)?.errorCode
    return code == .overRequestRateLimit || code == .overEmailSendRateLimit
}

/// The words for a refused account request (create account, reset password, new password), as the
/// website says them; `nil` when the cause isn't one of these.
func accountRequestMessage(_ error: Error) -> String? {
    guard let code = (error as? AuthError)?.errorCode else { return nil }
    switch code {
    case .overRequestRateLimit, .overEmailSendRateLimit:
        return "Too many account attempts. Wait a little before trying again."
    case .weakPassword:
        return "Choose a stronger password. Avoid common passwords and ones exposed in data breaches."
    case .samePassword:
        return "Choose a password you haven’t used for this account."
    case .captchaFailed:
        return "The security check didn’t pass. Please try again."
    case .signupDisabled:
        return "Account creation is unavailable right now. Please try again shortly."
    default:
        return nil
    }
}

/// True when the person closed the sign-in sheet themselves.
func isSignInCancelled(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    return (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
}

/// The part of Supabase's public Auth settings the app reads.
private struct AuthSettings: Decodable {
    let external: [String: Bool]
}

// Column names as the database writes them.
private struct ProjectRow: Decodable {
    let id: String
    let owner_id: String
    let title: String
    let current_revision: Int
    let lifecycle_version: Int
    let created_at: String
}

private struct RevisionNameRow: Decodable {
    let project_id: String
    let owner_id: String
    let revision: Int
    let selected_name: String?
    let display_name: String?
    let description: String?
}

/// What a brand's current revision adds to its row: the name people see, and the idea.
struct RevisionDetail: Equatable {
    let name: String?
    let idea: String?

    /// The name given with Rename, else the chosen brand name; blank text counts as none.
    init(displayName: String?, selectedName: String?, description: String?) {
        name = [displayName, selectedName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let idea = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.idea = idea?.isEmpty == false ? idea : nil
    }
}
