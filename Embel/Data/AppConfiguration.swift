import Foundation

/// Where the app finds Embel's Supabase project. The values come from `Config/Local.xcconfig`
/// through Info.plist (see the README); they are the public address and publishable key, never a
/// secret key.
struct AppConfiguration {
    let supabaseURL: URL
    let publishableKey: String
    /// The web app whose API the app calls (creating a brand, AI steps).
    let webURL: URL
    /// Whether this build can offer Sign in with Apple (it has the capability; see Embel.xcconfig).
    let appleSignIn: Bool

    /// `nil` when the build has no Supabase address or key, so the app can say so on screen.
    static func load(from bundle: Bundle = .main) -> AppConfiguration? {
        let host = string("EmbelSupabaseHost", in: bundle)
        let key = string("EmbelSupabasePublishableKey", in: bundle)
        let web = string("EmbelWebHost", in: bundle)
        guard
            !host.isEmpty, !key.isEmpty,
            !host.contains("/"), !host.hasPrefix("your-project-ref"),
            let url = URL(string: "https://\(host)"), url.host != nil,
            !web.isEmpty, !web.contains("/"),
            let webURL = URL(string: "https://\(web)"), webURL.host != nil
        else { return nil }
        return AppConfiguration(
            supabaseURL: url, publishableKey: key, webURL: webURL,
            appleSignIn: string("EmbelAppleSignIn", in: bundle).uppercased() == "YES"
        )
    }

    private static func string(_ name: String, in bundle: Bundle) -> String {
        (bundle.object(forInfoDictionaryKey: name) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
