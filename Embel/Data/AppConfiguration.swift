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
        AppConfiguration { name in bundle.object(forInfoDictionaryKey: name) as? String }
    }

    /// Reads the build's values by their Info.plist names. `nil` when the Supabase address or key is
    /// missing, is still the example's placeholder, or isn't a bare host name.
    init?(values: (String) -> String?) {
        func string(_ name: String) -> String {
            values(name)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        let host = string("EmbelSupabaseHost")
        let key = string("EmbelSupabasePublishableKey")
        let web = string("EmbelWebHost")
        guard
            !host.isEmpty, !key.isEmpty,
            !host.contains("/"), !host.hasPrefix("your-project-ref"),
            let url = URL(string: "https://\(host)"), url.host != nil,
            !web.isEmpty, !web.contains("/"),
            let webURL = URL(string: "https://\(web)"), webURL.host != nil
        else { return nil }
        supabaseURL = url
        publishableKey = key
        self.webURL = webURL
        appleSignIn = string("EmbelAppleSignIn").uppercased() == "YES"
    }
}
