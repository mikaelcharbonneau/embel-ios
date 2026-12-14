import SwiftUI

/// Deleting the account from inside the app, as the App Store requires (guideline 5.1.1(v)). It is
/// the web app's own deletion (`POST /api/account/deletion`): brands, files, workspaces, any paid
/// plan and the login go together, and nothing can be brought back.
struct DeleteAccountView: View {
    let account: Account
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    @State private var deleting = false
    @State private var problem: Problem?

    private enum Problem: Equatable {
        /// The server only deletes within 15 minutes of signing in.
        case signInAgain
        case sharedWorkspace
        case offline
        case unfinished

        var message: String {
            switch self {
            case .signInAgain:
                "For your security, deleting needs a recent sign-in. Sign out, sign in again, then delete your account within 15 minutes."
            case .sharedWorkspace:
                "You own a workspace that other people use. On embel.xyz, open Settings and transfer it or remove its other members, then delete your account."
            case .offline:
                "The connection dropped before Embel confirmed the deletion. Try again to make sure it finishes."
            case .unfinished:
                "Deletion didn’t finish. Some of your data may already be deleted. Try again to finish it."
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                    VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                        Text("Delete your account")
                            .font(.embelTitleLarge)
                            .foregroundStyle(Tokens.Palette.text)
                            .accessibilityAddTraits(.isHeader)
                        Text(account.email)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                    VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                        point("Your brands, and every file Embel made for them, are deleted.")
                        point("Workspaces you own are deleted, and any plan paid on the Embel website is cancelled.")
                        point("A plan paid through Apple isn’t cancelled by this. Cancel it first in \(Platform.subscriptionSettings).")
                        point("Your login is removed. You can’t sign in or get anything back afterwards.")
                    }
                    if let problem {
                        EmbelErrorMessage(text: problem.message)
                    }
                    VStack(spacing: Tokens.Space.s3) {
                        if problem == .signInAgain {
                            Button("Sign out") {
                                Task { await app.signOut() }
                            }
                            .buttonStyle(EmbelButtonStyle())
                        } else {
                            Button { confirming = true } label: {
                                if deleting {
                                    ProgressView().tint(Tokens.Palette.textMuted)
                                } else {
                                    Text("Delete account")
                                }
                            }
                            .buttonStyle(DangerButtonStyle())
                            .disabled(deleting)
                        }
                        Button("Keep my account") { dismiss() }
                            .buttonStyle(EmbelButtonStyle(variant: .secondary))
                            .disabled(deleting)
                    }
                    if deleting {
                        Text("Deleting. This can take a few minutes; keep Embel open.")
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: Tokens.Size.fieldMax, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Tokens.Palette.bgCanvas)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Close", systemImage: "xmark") }
                        .disabled(deleting)
                }
            }
            .confirmationDialog(
                "Delete your account permanently?", isPresented: $confirming, titleVisibility: .visible
            ) {
                Button("Delete account", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can’t be undone.")
            }
        }
        .interactiveDismissDisabled(deleting)
        .macSheet(width: 560, height: 620)
    }

    private func point(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.s2) {
            Text("•").accessibilityHidden(true)
            Text(text)
        }
        .font(.embelBody)
        .foregroundStyle(Tokens.Palette.text)
    }

    private func delete() {
        guard !deleting else { return }
        deleting = true
        problem = nil
        Task {
            defer { deleting = false }
            do {
                // On success the app returns to Sign in, which closes this page with everything else.
                try await app.deleteAccount(account)
            } catch let error as WebAPIError {
                switch error {
                case .refused("reauthentication_required"): problem = .signInAgain
                case .busy: problem = .sharedWorkspace
                case .offline: problem = .offline
                default: problem = .unfinished
                }
            } catch {
                problem = .unfinished
            }
        }
    }
}

/// A destructive action: danger text on the soft danger fill, at the size and corners of `.e-button`.
private struct DangerButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
        configuration.label
            .font(.embelLabel)
            .lineLimit(1)
            .padding(.horizontal, Tokens.Space.s4)
            .frame(maxWidth: .infinity, minHeight: Tokens.Size.control)
            .foregroundStyle(isEnabled ? Tokens.Palette.textDanger : Tokens.Palette.textMuted)
            .background(background(pressed: configuration.isPressed), in: shape)
            .overlay(shape.strokeBorder(isEnabled ? Tokens.Palette.textDanger : .clear, lineWidth: Tokens.Size.border))
            .contentShape(shape)
    }

    /// Pressed, the fill deepens at once; the button keeps its size and stays fully opaque.
    private func background(pressed: Bool) -> Color {
        guard isEnabled else { return Tokens.Palette.bgSunken }
        return pressed ? Tokens.Palette.bgDangerSoftPressed : Tokens.Palette.bgDangerSoft
    }
}
