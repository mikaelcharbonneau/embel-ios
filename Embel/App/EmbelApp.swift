import SwiftUI

@main
struct EmbelApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            if Self.hostingTests {
                // The unit tests run inside the app. It stays blank meanwhile, so a test run never
                // signs in, reads the backend or listens for purchases.
                Color.clear
            } else {
                RootView()
                    .environment(model)
                    .tint(Tokens.Palette.accent)
                    // The web app is light only; follow it until a dark palette exists.
                    .preferredColorScheme(.light)
            }
        }
    }

    /// True while Xcode runs the unit tests in this app (it sets this for the test run only).
    private static let hostingTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}

/// Chooses the screen for the account's state.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Tokens.Palette.bgCanvas.ignoresSafeArea()
            switch model.phase {
            case .starting:
                ProgressView()
                    .accessibilityLabel("Opening Embel")
            case .notConfigured:
                EmbelEmptyState(
                    systemImage: "wrench.and.screwdriver",
                    title: "Embel is not connected yet",
                    message: "This build has no Supabase address or key. Add them to Config/Local.xcconfig and build again; the steps are in README.md."
                )
            case .signedOut:
                #if DEBUG
                if ShellModel.debugSample {
                    AppShell(account: Account(email: "sample@example.com"))
                } else if UserDefaults.standard.string(forKey: "EmbelDebugAuth") == "newpassword" {
                    NewPasswordView(account: Account(email: "sample@example.com"))
                } else {
                    SignInView()
                }
                #else
                SignInView()
                #endif
            case .signedIn(let account):
                AppShell(account: account)
                    // A different account starts with fresh lists.
                    .id(account.email)
            case .choosingPassword(let account):
                NewPasswordView(account: account)
            }
        }
        .task { await model.start() }
        // Confirmation and password reset emails link back here (embel://auth-callback).
        .onOpenURL { url in Task { await model.openEmailLink(url) } }
        // Known from the first screen on, for the pages that lay out differently on iPhone Duo.
        .onHingeFound()
    }
}
