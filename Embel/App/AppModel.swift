import Foundation
import Observation

struct Account: Hashable {
    let email: String
}

/// Who is signed in, and the one connection to Embel's backend.
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case starting
        case notConfigured
        case signedOut
        case signedIn(Account)
    }

    private(set) var phase: Phase = .starting {
        didSet { updatePurchases() }
    }
    /// Plans bought with Apple's In-App Purchase. It listens for transactions while someone is signed in,
    /// so a renewal or a purchase left unfinished reaches the server even when Plans is closed.
    let purchases = Purchases()
    /// Whether to offer Continue with Google: only when it is switched on in Supabase.
    private(set) var googleEnabled = false
    /// Whether to offer Sign in with Apple: switched on in Supabase, and this build has the capability.
    private(set) var appleEnabled = false
    @ObservationIgnored private(set) var backend: EmbelBackend?
    @ObservationIgnored private var started = false

    func start() async {
        guard !started else { return }
        started = true
        guard let configuration = AppConfiguration.load() else {
            phase = .notConfigured
            return
        }
        let backend = EmbelBackend(configuration: configuration)
        self.backend = backend
        async let providers = backend.enabledProviders()
        if let email = await backend.currentEmail() {
            phase = .signedIn(Account(email: email))
        } else {
            phase = .signedOut
        }
        let enabled = await providers
        googleEnabled = enabled.contains("google")
        appleEnabled = backend.appleSignInAvailable && enabled.contains("apple")
        // A session that ends elsewhere (revoked, or the account deleted) returns to Sign in.
        for await _ in backend.signedOutEvents() {
            phase = .signedOut
        }
    }

    func signIn(email: String, password: String) async throws {
        guard let backend else { return }
        let signedInEmail = try await backend.signIn(email: email, password: password)
        phase = .signedIn(Account(email: signedInEmail))
    }

    func signInWithGoogle() async throws {
        guard let backend else { return }
        let email = try await backend.signInWithGoogle()
        phase = .signedIn(Account(email: email))
    }

    func signInWithApple(idToken: String, nonce: String, fullName: String?) async throws {
        guard let backend else { return }
        let email = try await backend.signInWithApple(idToken: idToken, nonce: nonce, fullName: fullName)
        phase = .signedIn(Account(email: email))
    }

    /// Permanently deletes the account, then returns to Sign in. Throws when the server refuses or
    /// can't be reached; the person then stays signed in.
    func deleteAccount(_ account: Account) async throws {
        guard let backend else { return }
        do {
            try await backend.deleteAccount(email: account.email)
        } catch WebAPIError.signedOut {
            // The login no longer exists: an earlier try already deleted it.
            await backend.signOut()
        }
        phase = .signedOut
    }

    private func updatePurchases() {
        if case .signedIn = phase, let api = backend?.webAPI {
            purchases.start(api: api)
        } else {
            purchases.stop()
        }
    }

    func signOut() async {
        await backend?.signOut()
        phase = .signedOut
    }
}
