import Foundation
import Supabase

/// Everything the app asks of Embel's backend. It talks to Supabase directly with the signed-in
/// person's own login, so the database's row security decides what they can read, exactly as it
/// does for the web app. Nothing here writes, and nothing here needed a backend change.
final class EmbelBackend: Sendable {
    private let client: SupabaseClient

    init(configuration: AppConfiguration) {
        client = SupabaseClient(
            supabaseURL: configuration.supabaseURL,
            supabaseKey: configuration.publishableKey
        )
    }

    // MARK: Session

    /// The email of the signed-in person, or `nil` when nobody is signed in. Reading the session
    /// refreshes it when it has expired; the session itself is kept in the Keychain by Supabase.
    func currentEmail() async -> String? {
        guard let session = try? await client.auth.session else { return nil }
        return session.user.email ?? ""
    }

    func signIn(email: String, password: String) async throws -> String {
        let session = try await client.auth.signIn(email: email, password: password)
        return session.user.email ?? email
    }

    func signOut() async {
        // Signing out on this device must always work, even offline.
        try? await client.auth.signOut(scope: .local)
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

    /// The workspace the person works in: the one they chose last on the web, else their first
    /// (`public.current_workspace`).
    func currentWorkspace() async throws -> Workspace {
        let id: String? = try await client.rpc("current_workspace").execute().value
        guard let id else { throw BackendError.noWorkspace }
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
            .select("id,owner_id,title,current_revision,created_at")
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
        let names = await displayNames(for: page, in: workspace)
        let brands = page.map { row in
            Brand(
                id: row.id,
                name: names[row.id.lowercased()] ?? row.title,
                createdAt: Timestamps.date(from: row.created_at),
                cursor: BrandCursor(createdAt: row.created_at, id: row.id)
            )
        }
        return BrandPage(brands: brands, next: rows.count > limit ? brands.last?.cursor : nil)
    }

    /// Each brand's visible name from its current saved revision. Names are display details only:
    /// if they cannot be read, the saved titles are shown instead.
    private func displayNames(for rows: [ProjectRow], in workspace: Workspace) async -> [String: String] {
        var names: [String: String] = [:]
        let chunkSize = 25 // Keeps each request address short.
        for start in stride(from: 0, to: rows.count, by: chunkSize) {
            let chunk = rows[start..<min(start + chunkSize, rows.count)]
            let filter = chunk
                .map { "and(project_id.eq.\($0.id),revision.eq.\($0.current_revision))" }
                .joined(separator: ",")
            let found: [RevisionNameRow]? = try? await client.from("project_revisions")
                .select("project_id,owner_id,revision,selected_name:context->>selectedName,display_name:context->>displayName")
                .eq("owner_id", value: workspace.id)
                .or(filter)
                .limit(chunk.count)
                .execute()
                .value
            for row in found ?? [] where row.owner_id.lowercased() == workspace.id.lowercased() {
                let name = [row.display_name, row.selected_name]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first { !$0.isEmpty }
                if let name { names[row.project_id.lowercased()] = name }
            }
        }
        return names
    }
}

enum BackendError: Error {
    case noWorkspace
    case unexpectedAnswer
}

/// True when Supabase refused the email and password together.
func isWrongCredentials(_ error: Error) -> Bool {
    (error as? AuthError)?.errorCode == .invalidCredentials
}

/// True when the account exists but its email address has not been confirmed yet.
func isEmailNotConfirmed(_ error: Error) -> Bool {
    (error as? AuthError)?.errorCode == .emailNotConfirmed
}

// Column names as the database writes them.
private struct ProjectRow: Decodable {
    let id: String
    let owner_id: String
    let title: String
    let current_revision: Int
    let created_at: String
}

private struct RevisionNameRow: Decodable {
    let project_id: String
    let owner_id: String
    let revision: Int
    let selected_name: String?
    let display_name: String?
}
