import SwiftUI

/// Choose a new password, as on the website's /reset-password: shown after a password reset link
/// opened this app. The person is signed in already; saving opens the app, and so does Not now
/// (the old password then stays).
struct NewPasswordView: View {
    let account: Account
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var shown = false
    @State private var passwordError: String?
    @State private var confirmError: String?
    @State private var formError: String?
    @State private var busy = false
    @FocusState private var focus: Field?

    private enum Field { case password, confirm }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    Text("Choose a new password")
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(account.email)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                VStack(alignment: .leading, spacing: Tokens.Space.s5) {
                    EmbelField(label: "New password", error: passwordError) {
                        HStack(spacing: Tokens.Space.s2) {
                            secret($password, field: .password, label: "New password")
                                .submitLabel(.next)
                                .onSubmit { focus = .confirm }
                            Button {
                                shown.toggle()
                            } label: {
                                Image(systemName: shown ? "eye.slash" : "eye")
                                    .foregroundStyle(Tokens.Palette.textMuted)
                                    .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, -Tokens.Space.s3)
                            .accessibilityLabel(shown ? "Hide passwords" : "Show passwords")
                        }
                    }
                    if passwordError == nil {
                        Text("Use at least 12 characters.")
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                            .padding(.top, -Tokens.Space.s3)
                    }
                    EmbelField(label: "Confirm new password", error: confirmError) {
                        secret($confirmPassword, field: .confirm, label: "Confirm new password")
                            .submitLabel(.done)
                            .onSubmit(save)
                    }
                    if let formError {
                        EmbelErrorMessage(text: formError)
                    }
                    Button(action: save) {
                        if busy { ProgressView().tint(Tokens.Palette.textMuted) } else { Text("Save new password") }
                    }
                    .buttonStyle(EmbelButtonStyle())
                    .disabled(busy)
                    Button("Not now") { model.skipNewPassword() }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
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
        .onAppear { focus = .password }
    }

    @ViewBuilder private func secret(_ text: Binding<String>, field: Field, label: String) -> some View {
        Group {
            if shown {
                TextField("", text: text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } else {
                SecureField("", text: text)
            }
        }
        .textContentType(.newPassword)
        .focused($focus, equals: field)
        .accessibilityLabel(label)
    }

    private func save() {
        guard !busy else { return }
        formError = nil
        if password.isEmpty || password.count < 12 || password.count > 1024 {
            passwordError = password.count > 1024
                ? "Use a password of 1,024 characters or fewer."
                : password.isEmpty
                    ? "Use a password of at least 12 characters."
                    : "This password has \(password.count) character\(password.count == 1 ? "" : "s"). Use at least 12."
            confirmError = nil
            focus = .password
            return
        }
        passwordError = nil
        guard confirmPassword == password else {
            confirmError = "The two passwords don’t match. Enter them again."
            confirmPassword = ""
            focus = .confirm
            return
        }
        confirmError = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.saveNewPassword(password)
            } catch {
                password = ""
                confirmPassword = ""
                if isRateLimited(error) {
                    formError = "Too many attempts. Wait a few minutes before trying again."
                } else if let message = accountRequestMessage(error) {
                    passwordError = message
                } else {
                    formError = "Your password couldn’t be saved. Check your connection and try again."
                }
            }
        }
    }
}
