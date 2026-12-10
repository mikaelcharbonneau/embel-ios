import SwiftUI

/// The sidebar on iPad and Mac: the Embel wordmark, the workspace, New brand, the sections and recent
/// brands, with the credits left and the account at the bottom. Collapsed, it is a rail of icons.
struct PadSidebar: View {
    /// How the sidebar is on screen.
    enum Presentation {
        /// Beside the section in a wide window: full or a rail, as the person left it.
        case inline
        /// Always the rail, in a window too narrow for the full sidebar; its button opens the drawer.
        case rail
        /// The full sidebar drawn over the section, closed by its button or by choosing something.
        case drawer
        /// The Mac window's sidebar column: always full. The window's own button shows and hides it.
        case column
    }

    let account: Account
    let shell: ShellModel
    let chrome: PadChrome
    var presentation: Presentation = .inline
    @Environment(AppModel.self) private var app
    @State private var deletingAccount = false

    static let fullWidth: CGFloat = 248
    private static let railWidth: CGFloat = 68
    private static let recentCount = 4

    private var collapsed: Bool {
        switch presentation {
        case .inline: chrome.collapsed
        case .rail: true
        case .drawer, .column: false
        }
    }

    /// In the drawer, choosing where to go puts the drawer away.
    private func went() {
        if presentation == .drawer { chrome.drawerOpen = false }
    }
    private var controlShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            header
            if !collapsed, let workspace = shell.brands.workspace {
                workspaceRow(workspace)
            }
            newBrand
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    sectionRow("Home", systemImage: "house", tab: .home)
                    sectionRow("Projects", systemImage: "folder", tab: .projects)
                    sectionRow("Library", systemImage: "books.vertical", tab: .library)
                    sectionRow("Styles", systemImage: "paintpalette", tab: .styles)
                    if !collapsed { recent }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            sectionRow("Settings", systemImage: "gearshape", tab: .settings)
            if !collapsed, let credits = shell.credits {
                Button { shell.openPlans(); went() } label: {
                    Text("\(Wording.counted(credits.balance, "credit", "credits")) left · \(credits.planName) plan")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .padding(.horizontal, Tokens.Space.s3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens Plans")
            }
            accountMenu
        }
        .padding(Tokens.Space.s3)
        .frame(width: collapsed ? Self.railWidth : Self.fullWidth, alignment: .leading)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Tokens.Palette.bgPaper.ignoresSafeArea())
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Tokens.Palette.border)
                .frame(width: Tokens.Size.border)
                .ignoresSafeArea()
        }
        // The keyboard covers the bottom of the sidebar; it does not push the account row up.
        .ignoresSafeArea(.keyboard)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
        .accessibilityAddTraits(presentation == .drawer ? .isModal : [])
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: 0) {
            if !collapsed {
                Text("Embel")
                    .font(.embelTitleMedium)
                    .foregroundStyle(Tokens.Palette.text)
                    .padding(.leading, Tokens.Space.s3)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            if presentation != .column {
                Button {
                    switch presentation {
                    case .inline: chrome.collapsed.toggle()
                    case .rail: chrome.drawerOpen = true
                    case .drawer: chrome.drawerOpen = false
                    case .column: break
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(presentation == .drawer ? "Close sidebar" : collapsed ? "Expand sidebar" : "Collapse sidebar")
            }
        }
        // The same height with or without the button, so the rows under it do not move.
        .frame(minHeight: Tokens.Size.control)
    }

    /// The current workspace; choosing it opens Settings, Workspace, to switch or manage it.
    private func workspaceRow(_ workspace: Workspace) -> some View {
        Button { shell.openSettings(.workspace); went() } label: {
            HStack(spacing: Tokens.Space.s3) {
                initial(of: workspace.name)
                Text(workspace.name)
                    .font(.embelLabel)
                    .foregroundStyle(Tokens.Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.embelCaption)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
            .padding(.horizontal, Tokens.Space.s3)
            .frame(minHeight: Tokens.Size.control)
            .contentShape(controlShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Workspace: \(workspace.name)")
        .accessibilityHint("Switch or manage workspaces")
    }

    @ViewBuilder private var newBrand: some View {
        if collapsed {
            Button { shell.newBrand(); went() } label: {
                Image(systemName: "plus")
                    .font(.embelLabel)
                    .foregroundStyle(Tokens.Palette.onAccent)
                    .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                    .background(Tokens.Palette.accent, in: controlShape)
                    .contentShape(controlShape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New brand")
        } else {
            Button { shell.newBrand(); went() } label: {
                Label("New brand", systemImage: "plus")
            }
            .buttonStyle(EmbelButtonStyle())
        }
    }

    private func sectionRow(_ title: String, systemImage: String, tab: ShellModel.Tab) -> some View {
        let selected = shell.tab == tab
        return Button {
            // Choosing Projects from inside a brand returns to the list.
            if tab == .projects { shell.projectsPath = [] }
            shell.tab = tab
            went()
        } label: {
            HStack(spacing: Tokens.Space.s3) {
                Image(systemName: systemImage)
                    .font(.embelBody)
                    .frame(width: 20)
                if !collapsed {
                    Text(title)
                        .font(.embelLabel)
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(Tokens.Palette.text)
            .padding(.horizontal, Tokens.Space.s3)
            .frame(maxWidth: .infinity, minHeight: Tokens.Size.control, alignment: .leading)
            .background(selected ? Tokens.Palette.bgSelected : .clear, in: controlShape)
            .contentShape(controlShape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var recent: some View {
        let brands = Array(shell.brands.brands.prefix(Self.recentCount))
        if !brands.isEmpty {
            Text("Recent")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .padding(.horizontal, Tokens.Space.s3)
                .padding(.top, Tokens.Space.s5)
                .padding(.bottom, Tokens.Space.s1)
                .accessibilityAddTraits(.isHeader)
            ForEach(brands) { brand in
                let current = shell.tab == .projects && shell.projectsPath.first?.id == brand.id
                Button { shell.open(brand); went() } label: {
                    Text(brand.name)
                        .font(.embelLabel)
                        .foregroundStyle(Tokens.Palette.text)
                        .lineLimit(1)
                        .padding(.horizontal, Tokens.Space.s3)
                        .frame(maxWidth: .infinity, minHeight: Tokens.Size.control, alignment: .leading)
                        .background(current ? Tokens.Palette.bgSelected : .clear, in: controlShape)
                        .contentShape(controlShape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }

    private var accountMenu: some View {
        Menu {
            Section(account.email) {
                Button("Settings", systemImage: "gearshape") { shell.openSettings(.account); went() }
                Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") {
                    Task { await app.signOut() }
                }
                Button("Delete account", systemImage: "trash", role: .destructive) {
                    deletingAccount = true
                }
            }
        } label: {
            HStack(spacing: Tokens.Space.s3) {
                initial(of: account.email)
                if !collapsed {
                    Text(account.email)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.embelCaption)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            .padding(.horizontal, collapsed ? 0 : Tokens.Space.s3)
            .frame(maxWidth: .infinity, minHeight: Tokens.Size.control, alignment: collapsed ? .center : .leading)
            .contentShape(controlShape)
        }
        .buttonStyle(.plain)
        #if os(macOS)
        // The row is the whole button; the Mac's own arrow beside it would be a second one.
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel("Account: \(account.email)")
        .cover(isPresented: $deletingAccount) { DeleteAccountView(account: account) }
    }

    /// A name's first letter on a small square, standing in for a picture.
    private func initial(of name: String) -> some View {
        Text(Wording.initial(of: name))
            .font(.embelSmall.weight(.medium))
            .foregroundStyle(Tokens.Palette.text)
            .frame(width: 28, height: 28)
            .background(Tokens.Palette.bgSunken, in: RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous)
                    .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
            )
            .accessibilityHidden(true)
    }
}
