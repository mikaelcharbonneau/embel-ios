import SwiftUI

/// The Menu: a full page, not a drawer. The workspace and its credits, recent projects, and the
/// account. New brand sits in the bar.
struct MenuView: View {
    let account: Account
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @State private var deletingAccount = false

    private static let recentCount = 5

    @Environment(\.horizontalSizeClass) private var widthClass

    /// One column on a phone-width screen, two on a wide one such as iPhone Duo's inner display, with
    /// the same gutter as Projects so the gap between the columns falls on the fold.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.s4, alignment: .top), count: widthClass == .regular ? 2 : 1)
    }

    var body: some View {
        @Bindable var shell = shell
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                    Text("Embel")
                        .font(.largeTitle.weight(.medium))
                        .foregroundStyle(Tokens.Palette.text)
                        .padding(.horizontal, Tokens.Space.s4)
                        .accessibilityAddTraits(.isHeader)

                    if widthClass == .regular {
                        LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.Space.s6) {
                            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                                workspaceGroup
                                accountGroup
                            }
                            recentGroup
                        }
                    } else {
                        workspaceGroup
                        recentGroup
                        accountGroup
                    }
                }
                .padding(.horizontal, Tokens.Space.s4)
                .padding(.vertical, Tokens.Space.s6)
            }
            .background(Tokens.Palette.bgCanvas)
            .fullScreenCover(isPresented: $deletingAccount) { DeleteAccountView(account: account) }
            .navigationDestination(isPresented: $shell.settingsOpen) {
                SettingsView(account: account, shell: shell)
            }
            .navigationDestination(isPresented: $shell.plansOpen) {
                PlansView(shell: shell)
            }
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
        // On the stack, not its first page: that page disappears whenever Settings is pushed over it,
        // which would close Settings straight away. The stack itself goes only when the Menu closes.
        .onDisappear {
            shell.settingsOpen = false
            shell.plansOpen = false
        }
    }

    @ViewBuilder private var workspaceGroup: some View {
        if let workspace = shell.brands.workspace {
            EmbelGroup(title: "Workspace") {
                Button { shell.openSettings(.workspace) } label: {
                    EmbelGroupRow(title: workspace.name, subtitle: "Switch or manage workspaces", showsChevron: true)
                }
                .buttonStyle(EmbelRowButtonStyle())
                if let credits = shell.credits {
                    EmbelGroupDivider()
                    // As on the website, the credits row opens Plans.
                    Button { shell.openPlans() } label: {
                        EmbelGroupRow(
                            title: credits.balance == 1 ? "1 credit left this month" : "\(credits.balance) credits left this month",
                            value: "\(credits.planName) plan",
                            showsChevron: true
                        )
                    }
                    .buttonStyle(EmbelRowButtonStyle())
                }
            }
        } else if loading {
            placeholderGroup("Workspace", rows: 2)
        }
    }

    /// Before the workspace has loaded: grey rows in place of its groups, so Account doesn't jump.
    private var loading: Bool { shell.brands.status == .loading && shell.brands.workspace == nil }

    private func placeholderGroup(_ title: String, rows: Int) -> some View {
        EmbelGroup(title: title) {
            ForEach(0..<rows, id: \.self) { index in
                if index > 0 { EmbelGroupDivider() }
                EmbelGroupRow(title: "Loading this workspace", subtitle: "Please wait")
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading \(title.lowercased())")
    }

    @ViewBuilder private var recentGroup: some View {
        let recent = Array(shell.brands.brands.prefix(Self.recentCount))
        if loading {
            placeholderGroup("Recent projects", rows: 3)
        } else if !recent.isEmpty {
            EmbelGroup(title: "Recent projects") {
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, brand in
                    if index > 0 { EmbelGroupDivider() }
                    Button { shell.open(brand) } label: {
                        EmbelGroupRow(title: brand.name, subtitle: brand.idea, showsChevron: true)
                    }
                    .buttonStyle(EmbelRowButtonStyle())
                }
            }
        }
    }

    private var accountGroup: some View {
        EmbelGroup(title: "Account") {
            EmbelGroupRow(title: account.email)
            EmbelGroupDivider()
            Button { shell.openSettings(.account) } label: {
                EmbelGroupRow(title: "Settings", showsChevron: true)
            }
            .buttonStyle(EmbelRowButtonStyle())
            EmbelGroupDivider()
            Button {
                Task { await app.signOut() }
            } label: {
                EmbelGroupRow(title: "Sign out", role: .destructive)
            }
            .buttonStyle(EmbelRowButtonStyle())
            EmbelGroupDivider()
            Button { deletingAccount = true } label: {
                EmbelGroupRow(title: "Delete account", role: .destructive)
            }
            .buttonStyle(EmbelRowButtonStyle())
        }
    }
}
