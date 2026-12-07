import SwiftUI

/// The signed-in app: three tabs, each with its own navigation, and the Menu page.
///
/// Everything in the bars is a standard tab or toolbar item with a title and a symbol, so on
/// iPhone Duo the system can draw them down the side of the screen: the Menu button and the
/// screen's own buttons at the top, the tabs at the bottom.
struct AppShell: View {
    let account: Account
    @Environment(AppModel.self) private var app
    @State private var shell = ShellModel()

    var body: some View {
        @Bindable var shell = shell
        TabView(selection: $shell.tab) {
            HomeView(shell: shell)
                .tabItem { TabLabel("Home", systemImage: "house") }
                .tag(ShellModel.Tab.home)
            ProjectsView(shell: shell)
                .tabItem { TabLabel("Projects", systemImage: "folder") }
                .tag(ShellModel.Tab.projects)
            LibraryView(shell: shell)
                .tabItem { TabLabel("Library", systemImage: "books.vertical") }
                .tag(ShellModel.Tab.library)
        }
        .task { await shell.reload(using: app.backend) }
        .fullScreenCover(isPresented: $shell.menuOpen) {
            MenuView(account: account, shell: shell)
        }
    }
}

/// A tab's label with its symbol in outline: the system would fill it, which reads heavy beside
/// the bar's other buttons.
private struct TabLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label(title, systemImage: systemImage)
            .environment(\.symbolVariants, .none)
    }
}

/// The Menu button every tab starts its bar with.
struct MenuToolbarItem: ToolbarContent {
    let shell: ShellModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { shell.menuOpen = true } label: {
                Label("Menu", systemImage: "line.3.horizontal")
            }
        }
    }
}

/// Library is not on iPhone yet; the tab says so instead of showing an empty list.
struct LibraryView: View {
    let shell: ShellModel

    var body: some View {
        NavigationStack {
            EmbelEmptyState(
                systemImage: "books.vertical",
                title: "Library isn’t on iPhone yet",
                message: "Everything Embel has made for your brands is in Library on the web."
            )
            .background(Tokens.Palette.bgCanvas)
            .navigationTitle("Library")
            .toolbar { MenuToolbarItem(shell: shell) }
        }
    }
}
