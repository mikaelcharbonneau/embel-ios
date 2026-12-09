import AuthenticationServices
import CryptoKit
import SwiftUI

/// Sign in with Apple or Google (when they are switched on) or with an email and password, as on
/// the website: create an account, or ask for a password reset link. Email links come back to the
/// app (`AppModel.openEmailLink`).
struct SignInView: View {
    enum Mode { case signIn, signUp }

    @Environment(AppModel.self) private var model
    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var emailError: String?
    @State private var passwordError: String?
    @State private var confirmError: String?
    @State private var formError: String?
    @State private var busy = false
    @State private var passwordShown = false
    /// The address a confirmation email went to: the page then says to check it.
    @State private var confirmationSentTo: String?
    @State private var resent = false
    @State private var forgotOpen = false
    /// The unhashed value for the Apple request in progress; Supabase checks the token against it.
    @State private var appleNonce = ""
    @FocusState private var focus: Field?

    private enum Field { case email, password, confirm }

    private var signingUp: Bool { mode == .signUp }

    var body: some View {
        NavigationStack {
            page
                .toolbar(.hidden, for: .navigationBar)
                // Signing in or creating the account was refused; the form says why.
                .onChange(of: formError) { _, message in
                    if message != nil { Haptics.play(.failure) }
                }
                .navigationDestination(isPresented: $forgotOpen) {
                    ForgotPasswordView(initialEmail: email.trimmingCharacters(in: .whitespacesAndNewlines))
                }
        }
        #if DEBUG
        .onAppear(perform: applyDebugStart)
        #endif
    }

    #if DEBUG
    /// Debug builds only, for screenshots: `-EmbelDebugAuth signup|check|forgot|newpassword`.
    private func applyDebugStart() {
        switch UserDefaults.standard.string(forKey: "EmbelDebugAuth") {
        case "signup": mode = .signUp
        case "check": confirmationSentTo = "you@example.com"
        case "forgot": forgotOpen = true
        default: break
        }
    }
    #endif

    @ViewBuilder private var page: some View {
        if let address = confirmationSentTo {
            checkEmail(address)
        } else {
            form
        }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                    Image("EmbelMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                        Text(signingUp ? "Create your Embel account" : "Sign in to Embel")
                            .font(.embelTitleLarge)
                            .foregroundStyle(Tokens.Palette.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(introduction)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }

                if let notice = model.linkNotice {
                    EmbelNotice(text: notice)
                }

                if model.appleEnabled || model.googleEnabled {
                    VStack(spacing: Tokens.Space.s5) {
                        if model.appleEnabled {
                            // Apple's own button, as its guidelines ask, at the size and corners of ours.
                            SignInWithAppleButton(.continue, onRequest: prepareAppleRequest, onCompletion: finishAppleSignIn)
                                .signInWithAppleButtonStyle(.black)
                                .frame(height: Tokens.Size.control)
                                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                                .disabled(busy)
                        }
                        if model.googleEnabled {
                            Button(action: continueWithGoogle) {
                                HStack(spacing: Tokens.Space.s2) {
                                    Image("GoogleMark")
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 18, height: 18)
                                        .accessibilityHidden(true)
                                    Text("Continue with Google")
                                }
                            }
                            .buttonStyle(EmbelButtonStyle(variant: .secondary))
                            .disabled(busy)
                        }
                        HStack(spacing: Tokens.Space.s3) {
                            Rectangle().fill(Tokens.Palette.border).frame(height: Tokens.Size.border)
                            Text("or")
                                .font(.embelSmall)
                                .foregroundStyle(Tokens.Palette.textMuted)
                            Rectangle().fill(Tokens.Palette.border).frame(height: Tokens.Size.border)
                        }
                        .accessibilityHidden(true)
                    }
                }

                VStack(alignment: .leading, spacing: Tokens.Space.s5) {
                    EmbelField(label: "Email", error: emailError) {
                        TextField("", text: $email, prompt: Text("you@example.com"))
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .focused($focus, equals: .email)
                            .onSubmit { focus = .password }
                            .accessibilityLabel("Email")
                    }
                    EmbelField(label: "Password", error: passwordError) {
                        HStack(spacing: Tokens.Space.s2) {
                            secret($password, field: .password, label: "Password")
                                .submitLabel(signingUp ? .next : .go)
                                .onSubmit { if signingUp { focus = .confirm } else { submit() } }
                            Button {
                                passwordShown.toggle()
                            } label: {
                                Image(systemName: passwordShown ? "eye.slash" : "eye")
                                    .foregroundStyle(Tokens.Palette.textMuted)
                                    .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, -Tokens.Space.s3)
                            .accessibilityLabel(passwordShown
                                ? (signingUp ? "Hide passwords" : "Hide password")
                                : (signingUp ? "Show passwords" : "Show password"))
                        }
                    }
                    if signingUp {
                        if passwordError == nil {
                            Text("Use at least 12 characters.")
                                .font(.embelSmall)
                                .foregroundStyle(Tokens.Palette.textMuted)
                                .padding(.top, -Tokens.Space.s3)
                        }
                        EmbelField(label: "Confirm password", error: confirmError) {
                            secret($confirmPassword, field: .confirm, label: "Confirm password")
                                .submitLabel(.go)
                                .onSubmit(submit)
                        }
                    } else {
                        Button("Forgot password?") { forgotOpen = true }
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.text)
                            .underline()
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.top, -Tokens.Space.s3)
                            .disabled(busy)
                    }
                    if let formError {
                        EmbelErrorMessage(text: formError)
                    }
                    Button(action: submit) {
                        if busy {
                            ProgressView().tint(Tokens.Palette.textMuted)
                        } else {
                            Text(signingUp ? "Create account" : "Sign in")
                        }
                    }
                    .buttonStyle(EmbelButtonStyle())
                    .disabled(busy)
                    if signingUp, let web = AppConfiguration.load()?.webURL {
                        Text(LocalizedStringKey(consent(web)))
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                            .tint(Tokens.Palette.text)
                    }
                }

                HStack(spacing: Tokens.Space.s1) {
                    Text(signingUp ? "Already have an account?" : "New to Embel?")
                        .foregroundStyle(Tokens.Palette.textMuted)
                    Button(signingUp ? "Sign in" : "Create account") { switchMode() }
                        .foregroundStyle(Tokens.Palette.text)
                        .underline()
                        .buttonStyle(.plain)
                        .disabled(busy)
                }
                .font(.embelSmall)

                if let web = AppConfiguration.load()?.webURL {
                    HStack(spacing: Tokens.Space.s4) {
                        Link("Terms", destination: web.appendingPathComponent("terms"))
                        Link("Privacy", destination: web.appendingPathComponent("privacy"))
                        Link("Help", destination: web.appendingPathComponent("help"))
                    }
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: Tokens.Size.fieldMax)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Tokens.Palette.bgCanvas)
    }

    /// After Create account: the confirmation email is on its way.
    private func checkEmail(_ address: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                    Image("EmbelMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityHidden(true)
                    Text("Check your email")
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                }
                EmbelNotice(text: "If \(address) is eligible, a confirmation email will arrive shortly. Open its link on this device to finish and sign in. Check your spam folder too.")
                if resent {
                    EmbelNotice(text: "If this address is awaiting confirmation, a new email will arrive shortly. Wait a minute before requesting another.")
                }
                if let formError {
                    EmbelErrorMessage(text: formError)
                }
                VStack(spacing: Tokens.Space.s3) {
                    Button { resend(to: address) } label: {
                        if busy { ProgressView().tint(Tokens.Palette.textMuted) } else { Text("Send a new confirmation email") }
                    }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .disabled(busy || resent)
                    Button("Back to sign in") {
                        confirmationSentTo = nil
                        resent = false
                        formError = nil
                        mode = .signIn
                    }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .disabled(busy)
                }
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: Tokens.Size.fieldMax)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Tokens.Palette.bgCanvas)
    }

    /// The sign-up agreement, with its two links, as Markdown.
    private func consent(_ web: URL) -> String {
        let terms = web.appendingPathComponent("terms").absoluteString
        let privacy = web.appendingPathComponent("privacy").absoluteString
        return "By creating an account, you agree to the [Terms of Service](\(terms)) and [Privacy Policy](\(privacy))."
    }

    /// A password field, shown in clear text while the eye is on.
    @ViewBuilder private func secret(_ text: Binding<String>, field: Field, label: String) -> some View {
        Group {
            if passwordShown {
                TextField("", text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else {
                SecureField("", text: text)
            }
        }
        .textContentType(signingUp ? .newPassword : .password)
        .focused($focus, equals: field)
        .accessibilityLabel(label)
    }

    private func switchMode() {
        mode = signingUp ? .signIn : .signUp
        password = ""
        confirmPassword = ""
        emailError = nil
        passwordError = nil
        confirmError = nil
        formError = nil
        model.clearLinkNotice()
    }

    private func resend(to address: String) {
        guard !busy else { return }
        formError = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.resendConfirmation(email: address)
                resent = true
            } catch {
                formError = accountRequestMessage(error)
                    ?? "The email couldn’t be sent just now. Check your connection and try again."
            }
        }
    }

    private var introduction: String {
        switch (model.appleEnabled, model.googleEnabled) {
        case (true, true): "Continue with Apple or Google, or use your email and password."
        case (true, false): "Continue with Apple, or use your email and password."
        case (false, true): "Continue with Google, or use your email and password."
        case (false, false): "Use the email and password of your Embel account."
        }
    }

    private func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        emailError = nil
        passwordError = nil
        formError = nil
        focus = nil
        let nonce = UUID().uuidString + UUID().uuidString
        appleNonce = nonce
        request.requestedScopes = [.email, .fullName]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func finishAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        let failed = "We couldn’t sign you in with Apple just now. Try again, or use your email and password."
        switch result {
        case .failure(let error):
            // Closing Apple's sheet is not an error to report.
            if (error as? ASAuthorizationError)?.code != .canceled { formError = failed }
        case .success(let authorization):
            guard
                let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
                !appleNonce.isEmpty, !busy
            else {
                formError = failed
                return
            }
            let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) }
            let nonce = appleNonce
            busy = true
            Task {
                defer { busy = false }
                do {
                    try await model.signInWithApple(idToken: token, nonce: nonce, fullName: name)
                    password = ""
                } catch {
                    formError = failed
                }
            }
        }
    }

    private func continueWithGoogle() {
        guard !busy else { return }
        emailError = nil
        passwordError = nil
        formError = nil
        focus = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.signInWithGoogle()
                password = ""
            } catch {
                if isSignInCancelled(error) { return }
                formError = isEmailNotConfirmed(error)
                    ? "Google hasn’t confirmed this email address, so we couldn’t sign you in."
                    : "We couldn’t sign you in with Google just now. Try again, or use your email and password."
            }
        }
    }

    private func submit() {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        emailError = emailProblem(address)
        passwordError = passwordProblem()
        confirmError = signingUp && passwordError == nil ? confirmProblem() : nil
        formError = nil
        model.clearLinkNotice()
        if emailError != nil {
            focus = .email
            return
        }
        if passwordError != nil {
            focus = .password
            return
        }
        if confirmError != nil {
            focus = .confirm
            return
        }
        busy = true
        Task {
            defer { busy = false }
            if signingUp {
                await createAccount(address)
            } else {
                await signIn(address)
            }
        }
    }

    private func signIn(_ address: String) async {
        do {
            try await model.signIn(email: address, password: password)
            password = ""
        } catch {
            if isWrongCredentials(error) {
                formError = "That email and password don’t match an account. Check both and try again."
            } else if isEmailNotConfirmed(error) {
                formError = "This email address isn’t confirmed yet. Open the confirmation link we emailed you, then sign in."
            } else {
                formError = "We couldn’t sign you in just now. Check your connection and try again."
            }
        }
    }

    private func createAccount(_ address: String) async {
        do {
            let confirming = try await model.signUp(email: address, password: password)
            password = ""
            confirmPassword = ""
            if confirming {
                resent = false
                confirmationSentTo = address
            }
        } catch {
            password = ""
            confirmPassword = ""
            formError = accountRequestMessage(error)
                ?? "Account creation couldn’t be confirmed. Check your connection and email before trying again."
        }
    }

    private func emailProblem(_ address: String) -> String? {
        if address.isEmpty { return "Enter your email address." }
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        let valid = address.count <= 320 && parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
            && !address.contains(" ")
        return valid ? nil : "Enter a valid email address, like name@example.com."
    }

    private func passwordProblem() -> String? {
        if password.isEmpty { return signingUp ? "Create a password of at least 12 characters." : "Enter your password." }
        if password.count > 1024 { return "Use a password of 1,024 characters or fewer." }
        if signingUp, password.count < 12 {
            return "This password has \(password.count) character\(password.count == 1 ? "" : "s"). Use at least 12."
        }
        return nil
    }

    private func confirmProblem() -> String? {
        if confirmPassword.isEmpty { return "Enter the same password again." }
        if confirmPassword != password { return "The two passwords don’t match. Enter the same password again." }
        return nil
    }
}
