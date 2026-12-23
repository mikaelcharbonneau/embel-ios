import Foundation
import os

/// The app's log (Console, and the device's log archive). Where the app carries on after a failure,
/// showing less instead of an error, the failure is written here, so it can be found afterwards.
/// Nothing personal is written: `summary(of:)` names the kind of failure, never what was sent or read.
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.embel.ios"

    /// Requests to the web app's API.
    static let api = Logger(subsystem: subsystem, category: "api")
    /// Signing in, the session and its providers.
    static let auth = Logger(subsystem: subsystem, category: "auth")
    /// Reads from Supabase (workspaces, brands, credits).
    static let data = Logger(subsystem: subsystem, category: "data")
    /// Apple In-App Purchase.
    static let purchases = Logger(subsystem: subsystem, category: "purchases")
    /// Apple App Attest.
    static let attest = Logger(subsystem: subsystem, category: "attest")
    /// Pictures and files read for showing.
    static let files = Logger(subsystem: subsystem, category: "files")

    /// What went wrong, in words safe to log: the kind of error and its code, and for an answer the
    /// app could not read, the field that did not fit. Never a value, a name or an address.
    static func summary(of error: any Error) -> String {
        switch error {
        case let error as WebAPIError:
            return "WebAPIError.\(error.logName)"
        case let error as AppleTransactionFailure:
            return "AppleTransactionFailure(status: \(error.status.map(String.init) ?? "none"), code: \(error.code ?? "none"))"
        case let error as DecodingError:
            return summary(of: error)
        case let error as URLError:
            return "URLError(\(error.code.rawValue))"
        case is CancellationError:
            return "CancellationError"
        default:
            let error = error as NSError
            return "\(error.domain)(\(error.code))"
        }
    }

    /// The field of an answer that did not fit, such as "keyNotFound at conversation.items[2].kind".
    static func summary(of error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, let context):
            return "keyNotFound at \(path(context.codingPath + [key]))"
        case .typeMismatch(let type, let context):
            return "typeMismatch(\(type)) at \(path(context.codingPath))"
        case .valueNotFound(let type, let context):
            return "valueNotFound(\(type)) at \(path(context.codingPath))"
        case .dataCorrupted(let context):
            return "dataCorrupted at \(path(context.codingPath))"
        @unknown default:
            return "DecodingError"
        }
    }

    private static func path(_ keys: [any CodingKey]) -> String {
        guard !keys.isEmpty else { return "the top" }
        return keys.reduce(into: "") { text, key in
            if let index = key.intValue {
                text += "[\(index)]"
            } else {
                text += text.isEmpty ? key.stringValue : ".\(key.stringValue)"
            }
        }
    }
}

extension WebAPIError {
    /// The case and the server's code, for the log.
    fileprivate var logName: String {
        switch self {
        case .signedOut: "signedOut"
        case .outOfCredits: "outOfCredits"
        case .busy: "busy"
        case .unavailable: "unavailable"
        case .tooManyRequests: "tooManyRequests"
        case .dailyLimit: "dailyLimit"
        case .modelUnavailable: "modelUnavailable"
        case .refused(let code): "refused(\(code ?? "no code"))"
        case .offline: "offline"
        case .unexpectedAnswer: "unexpectedAnswer"
        }
    }
}
