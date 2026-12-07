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

    private(set) var phase: Phase = .starting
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
        if let email = await backend.currentEmail() {
            phase = .signedIn(Account(email: email))
        } else {
            phase = .signedOut
        }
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

    func signOut() async {
        await backend?.signOut()
        phase = .signedOut
    }
}
