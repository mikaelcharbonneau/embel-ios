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
        /// Signed in from a password reset link: the person chooses a new password first.
        case choosingPassword(Account)
    }

    /// Which email the app asked for last, kept across launches because the person leaves the app
    /// to open it. Only the latest request's link can finish here (it carries that request's code).
    private enum EmailLink: String {
        case signUp
        case recovery
    }

    private(set) var phase: Phase = .starting {
        didSet {
            updatePurchases()
            if case .signedIn = phase { linkNotice = nil }
        }
    }
    /// Plans bought with Apple's In-App Purchase. It listens for transactions while someone is signed in,
    /// so a renewal or a purchase left unfinished reaches the server even when Plans is closed.
    let purchases = Purchases()
    /// The AI model that answers in the brand conversation.
    let aiModels = AIModelChoice()
    /// Whether to offer Continue with Google: only when it is switched on in Supabase.
    private(set) var googleEnabled = false
    /// Whether to offer Sign in with Apple: switched on in Supabase, and this build has the capability.
    private(set) var appleEnabled = false
    /// What became of an email link that couldn't sign the person in, shown on Sign in.
    private(set) var linkNotice: String?
    @ObservationIgnored private(set) var backend: EmbelBackend?
    private static let pendingLinkKey = "EmbelPendingEmailLink"
    @ObservationIgnored private var started = false
    @ObservationIgnored private var queuedLink: URL?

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
        if let link = queuedLink {
            queuedLink = nil
            await openEmailLink(link)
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

    // MARK: Email accounts

    /// Creates an account. Returns `true` when a confirmation email is on its way, `false` when the
    /// person is signed in straight away (a project that doesn't ask for confirmation).
    func signUp(email: String, password: String) async throws -> Bool {
        guard let backend else { throw BackendError.unexpectedAnswer }
        pendingLink = .signUp
        switch try await backend.signUp(email: email, password: password) {
        case .confirmationRequired:
            return true
        case .signedIn(let signedInEmail):
            pendingLink = nil
            phase = .signedIn(Account(email: signedInEmail))
            return false
        }
    }

    func resendConfirmation(email: String) async throws {
        guard let backend else { throw BackendError.unexpectedAnswer }
        pendingLink = .signUp
        try await backend.resendConfirmation(email: email)
    }

    func requestPasswordReset(email: String) async throws {
        guard let backend else { throw BackendError.unexpectedAnswer }
        pendingLink = .recovery
        try await backend.requestPasswordReset(email: email)
    }

    /// An `embel://auth-callback` link from a confirmation or password reset email.
    func openEmailLink(_ url: URL) async {
        guard url.scheme == "embel", url.host == "auth-callback" else { return }
        guard let backend else {
            // Opened before the app finished starting: finished once it has.
            queuedLink = url
            return
        }
        let flow = pendingLink
        pendingLink = nil
        let refused = Self.linkWasRefused(url)
        do {
            guard !refused else { throw BackendError.unexpectedAnswer }
            let email = try await backend.finishEmailLink(url)
            linkNotice = nil
            phase = flow == .recovery ? .choosingPassword(Account(email: email)) : .signedIn(Account(email: email))
        } catch {
            switch (flow, refused) {
            case (.recovery, true):
                linkNotice = "This reset link has expired or was already used. Ask for a new one."
            case (.recovery, false):
                linkNotice = "This reset link can’t be used here. Ask for a new link on this device, then open it here."
            case (_, true):
                linkNotice = "This confirmation link has expired or was already used. Sign in, or create your account again to get a new link."
            case (_, false):
                linkNotice = "Your email address may already be confirmed. Sign in with your email and password."
            }
        }
    }

    func clearLinkNotice() {
        linkNotice = nil
    }

    /// Saves the new password chosen after a reset link, then opens the app.
    func saveNewPassword(_ password: String) async throws {
        guard let backend, case .choosingPassword(let account) = phase else { throw BackendError.unexpectedAnswer }
        try await backend.updatePassword(password)
        phase = .signedIn(account)
    }

    /// Leaves the new-password screen signed in, keeping the old password, as leaving the website's page does.
    func skipNewPassword() {
        if case .choosingPassword(let account) = phase { phase = .signedIn(account) }
    }

    private var pendingLink: EmailLink? {
        get { UserDefaults.standard.string(forKey: Self.pendingLinkKey).flatMap(EmailLink.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: Self.pendingLinkKey) }
    }

    /// Supabase sends the person back with an error instead of a code when a link expired or was used.
    private static func linkWasRefused(_ url: URL) -> Bool {
        let parts = [url.query, url.fragment].compactMap { $0 }.joined(separator: "&")
        let names = parts.split(separator: "&").map { $0.split(separator: "=").first.map(String.init) ?? "" }
        return names.contains("error") || names.contains("error_code") || names.contains("error_description")
            || !names.contains("code")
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
