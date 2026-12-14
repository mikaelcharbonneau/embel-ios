import SwiftUI

@main
struct EmbelApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        #if os(macOS)
        // One window: a second one would be a second copy of the same account's lists. Closing it
        // leaves Embel running, and the Dock icon or the Window menu brings it back.
        Window("Embel", id: "main") {
            content
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1200, height: 800)
        .windowResizability(.contentMinSize)
        .commands { EmbelCommands(app: model) }
        #else
        WindowGroup {
            content
        }
        #endif
    }

    @ViewBuilder private var content: some View {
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
                // Embel draws its own field borders (a Mac would add a second one).
                .embelFieldStyle()
                #if DEBUG && os(macOS)
                // Debug builds only: `-EmbelDebugSnapshot <name>` saves a picture of the window.
                .task { await MacSnapshot.takeIfAsked() }
                #endif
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
