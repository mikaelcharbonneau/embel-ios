import SwiftUI

/// The Menu: a full page, not a drawer. The workspace and its credits, recent projects, and the
/// account. New brand sits in the bar.
struct MenuView: View {
    let account: Account
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @State private var deletingAccount = false

    private static let recentCount = 5

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                    Text("Embel")
                        .font(.largeTitle.weight(.medium))
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)

                    if let workspace = shell.brands.workspace {
                        section("Workspace") {
                            row(workspace.name)
                            if let credits = shell.credits {
                                row(
                                    credits.balance == 1 ? "1 credit left this month" : "\(credits.balance) credits left this month",
                                    detail: "\(credits.planName) plan"
                                )
                            }
                        }
                    }

                    let recent = Array(shell.brands.brands.prefix(Self.recentCount))
                    if !recent.isEmpty {
                        section("Recent projects") {
                            ForEach(recent) { brand in
                                Button { shell.open(brand) } label: { row(brand.name, below: brand.idea) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }

                    section("Account") {
                        row(account.email)
                        Button {
                            Task { await app.signOut() }
                        } label: {
                            row("Sign out")
                        }
                        .buttonStyle(.plain)
                        Button { deletingAccount = true } label: { row("Delete account") }
                            .buttonStyle(.plain)
                    }
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Tokens.Palette.bgCanvas)
            .fullScreenCover(isPresented: $deletingAccount) { DeleteAccountView(account: account) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { shell.menuOpen = false } label: {
                        Label("Close", systemImage: "xmark")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { shell.newBrand() } label: {
                        Label("New brand", systemImage: "plus")
                    }
                }
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .padding(.bottom, Tokens.Space.s1)
            content()
        }
    }

    private func row(_ text: String, detail: String? = nil, below: String? = nil) -> some View {
        HStack(spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(text)
                    .font(.embelBody)
                    .foregroundStyle(Tokens.Palette.text)
                    .lineLimit(1)
                if let below {
                    Text(below)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let detail {
                Text(detail)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
        }
        .frame(minHeight: Tokens.Size.control)
        .contentShape(Rectangle())
    }
}
