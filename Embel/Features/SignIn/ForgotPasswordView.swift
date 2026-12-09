import SwiftUI

/// Reset your password, as on the website's /forgot-password: the email gets a link that opens
/// this app, where the person chooses a new password (`NewPasswordView`). Whether the address has
/// an account is never said.
struct ForgotPasswordView: View {
    let initialEmail: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var emailError: String?
    @State private var formError: String?
    @State private var busy = false
    @State private var sent = false
    @FocusState private var focused: Bool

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
                    Text(sent ? "Check your email" : "Reset your password")
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                }
                if sent {
                    EmbelNotice(text: "If an account uses this address, a reset link will arrive shortly. Open it on this device. The link works once and expires after a short time. Check your spam folder too.")
                    Button("Send another link") { sent = false }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                } else {
                    VStack(alignment: .leading, spacing: Tokens.Space.s5) {
                        EmbelField(label: "Email", error: emailError) {
                            TextField("", text: $email, prompt: Text("you@example.com"))
                                .textContentType(.username)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.send)
                                .focused($focused)
                                .onSubmit(send)
                                .accessibilityLabel("Email")
                        }
                        if let formError {
                            EmbelErrorMessage(text: formError)
                        }
                        Button(action: send) {
                            if busy { ProgressView().tint(Tokens.Palette.textMuted) } else { Text("Send reset link") }
                        }
                        .buttonStyle(EmbelButtonStyle())
                        .disabled(busy)
                    }
                }
                Button("Sign in") { dismiss() }
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .underline()
                    .buttonStyle(.plain)
                    .disabled(busy)
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: Tokens.Size.fieldMax)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Tokens.Palette.bgCanvas)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if email.isEmpty { email = initialEmail } }
    }

    private func send() {
        guard !busy else { return }
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        let valid = address.count <= 320 && parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
            && !address.contains(" ")
        formError = nil
        guard valid else {
            emailError = address.isEmpty
                ? "Enter the email address you use for Embel."
                : "Enter a valid email address, like name@example.com."
            focused = true
            return
        }
        emailError = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.requestPasswordReset(email: address)
                sent = true
            } catch {
                formError = isRateLimited(error)
                    ? "Too many reset requests. Wait a few minutes before asking for another link."
                    : accountRequestMessage(error) ?? "The reset link couldn’t be requested. Check your connection and try again."
            }
        }
    }
}
