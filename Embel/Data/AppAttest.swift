import CryptoKit
import DeviceCheck
import Foundation

/// Apple App Attest, the app's half: proves to Embel's server that a request that starts AI work comes
/// from this genuine app on a genuine iPhone, which BotID (the website's bot check) can't see in an app.
/// See "Apple App Attest" in docs/iphone-app-access.md in the web app's repository.
///
/// Once per account on this install the app makes a key in the Secure Enclave, has Apple attest it
/// against a one-time challenge from the server, and registers it. Each AI request is then signed with
/// that key. Everything here is best effort: when App Attest is unsupported (the Simulator, a Mac on an
/// older macOS), switched off on the server, or fails, the request goes out unsigned and the server
/// decides.
actor AppAttestor {
    typealias Challenge = @Sendable () async throws -> String
    typealias Register = @Sendable (_ keyId: String, _ attestation: Data, _ challenge: String) async throws -> Void

    /// The headers a signed request carries.
    static let keyHeader = "X-Embel-Attest-Key"
    static let assertionHeader = "X-Embel-Attest-Assertion"

    private let service = DCAppAttestService.shared
    private let defaults: UserDefaults
    /// `false` only in the unit tests, so they behave the same on every machine: the Simulator has no
    /// App Attest, while a real iPhone has it and so does a Mac on macOS 27.
    private let enabled: Bool
    /// Set when the server says App Attest is off, so the app stops asking until it is launched again.
    private var serverOff = false
    /// An attestation under way, per account, so two requests at once don't each attest a key.
    private var attesting: [String: Task<String?, Never>] = [:]

    init(defaults: UserDefaults = .standard, enabled: Bool = true) {
        self.defaults = defaults
        self.enabled = enabled
    }

    /// What the app signs for a request: the method, the path and the hash of the exact body, so a
    /// signature for one request proves nothing about another. The server builds the same text
    /// (`assertionClientData` in src/server/app/attest/verify.ts); change both together.
    static func clientData(method: String, path: String, body: Data) -> Data {
        let bodyHash = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        return Data("embel-app-attest-v1\n\(method.uppercased())\n\(path)\n\(bodyHash)".utf8)
    }

    /// The headers that sign this request, or `nil` when it can't be signed (it then goes out unsigned).
    func headers(
        method: String, path: String, body: Data, userId: String,
        challenge: @escaping Challenge, register: @escaping Register
    ) async -> [String: String]? {
        guard enabled, service.isSupported, !serverOff else { return nil }
        guard let keyId = await key(for: userId, challenge: challenge, register: register) else { return nil }
        let hash = Data(SHA256.hash(data: Self.clientData(method: method, path: path, body: body)))
        do {
            let assertion = try await service.generateAssertion(keyId, clientDataHash: hash)
            return [Self.keyHeader: keyId, Self.assertionHeader: assertion.base64EncodedString()]
        } catch let error as DCError where error.code == .invalidKey {
            // The Secure Enclave no longer has the key (for example after restoring a backup).
            Log.attest.notice("The App Attest key is gone from this device; a new one is attested next time")
            forgetKey(for: userId)
            return nil
        } catch {
            Log.attest.error("A request could not be signed: \(Self.summary(of: error), privacy: .public)")
            return nil
        }
    }

    /// An App Attest failure in words safe to log.
    private static func summary(of error: any Error) -> String {
        if let error = error as? DCError { return "DCError(\(error.code.rawValue))" }
        return Log.summary(of: error)
    }

    /// Forgets this account's key, so the next signed request attests a new one. Called when the server
    /// no longer knows the key (`app_attest_required`).
    func forgetKey(for userId: String) {
        defaults.removeObject(forKey: Self.storageKey(userId))
    }

    // MARK: Key

    private static func storageKey(_ userId: String) -> String { "embel.appAttest.keyId.\(userId.lowercased())" }

    /// The account's attested key id, attesting a new key when there is none. The key id is not secret
    /// (the private key never leaves the Secure Enclave), so it is kept in UserDefaults.
    private func key(for userId: String, challenge: @escaping Challenge, register: @escaping Register) async -> String? {
        if let stored = defaults.string(forKey: Self.storageKey(userId)) { return stored }
        if let running = attesting[userId] { return await running.value }
        let task = Task { await attest(for: userId, challenge: challenge, register: register) }
        attesting[userId] = task
        let keyId = await task.value
        attesting[userId] = nil
        return keyId
    }

    private func attest(for userId: String, challenge: Challenge, register: Register) async -> String? {
        do {
            let keyId = try await service.generateKey()
            let text = try await challenge()
            let hash = Data(SHA256.hash(data: Data(text.utf8)))
            let attestation = try await service.attestKey(keyId, clientDataHash: hash)
            try await register(keyId, attestation, text)
            defaults.set(keyId, forKey: Self.storageKey(userId))
            return keyId
        } catch WebAPIError.unavailable {
            Log.attest.notice("App Attest is switched off on the server; requests go unsigned until the app is opened again")
            serverOff = true
            return nil
        } catch {
            // Apple's servers may be unreachable or the device refused; try again on the next request.
            Log.attest.error("A new key could not be attested: \(Self.summary(of: error), privacy: .public)")
            return nil
        }
    }
}
