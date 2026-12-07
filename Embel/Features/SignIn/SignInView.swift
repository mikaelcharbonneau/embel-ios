import SwiftUI

/// Sign in with Google (when it is switched on) or with the email and password of an existing
/// Embel account. Resetting a password and Continue with Apple stay on the web for now.
struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var emailError: String?
    @State private var passwordError: String?
    @State private var formError: String?
    @State private var busy = false
    @State private var passwordShown = false
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    var body: some View {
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
                        Text("Sign in to Embel")
                            .font(.embelTitleLarge)
                            .foregroundStyle(Tokens.Palette.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(model.googleEnabled ? "Continue with Google, or use your email and password." : "Use the email and password of your Embel account.")
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }

                if model.googleEnabled {
                    VStack(spacing: Tokens.Space.s5) {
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
                            Group {
                                if passwordShown {
                                    TextField("", text: $password)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                } else {
                                    SecureField("", text: $password)
                                }
                            }
                            .textContentType(.password)
                            .submitLabel(.go)
                            .focused($focus, equals: .password)
                            .onSubmit(submit)
                            .accessibilityLabel("Password")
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
                            .accessibilityLabel(passwordShown ? "Hide password" : "Show password")
                        }
                    }
                    if let formError {
                        EmbelErrorMessage(text: formError)
                    }
                    Button(action: submit) {
                        if busy {
                            ProgressView().tint(Tokens.Palette.textMuted)
                        } else {
                            Text("Sign in")
                        }
                    }
                    .buttonStyle(EmbelButtonStyle())
                    .disabled(busy)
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
        emailError = address.isEmpty ? "Enter your email address." : nil
        passwordError = password.isEmpty ? "Enter your password." : nil
        formError = nil
        if emailError != nil {
            focus = .email
            return
        }
        if passwordError != nil {
            focus = .password
            return
        }
        busy = true
        Task {
            defer { busy = false }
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
    }
}
