import SwiftUI

/// The signed-in app. On iPhone and iPhone Duo it is three tabs with the Menu page; on iPad it is
/// the sidebar (`PadShell`), which falls back to the same tabs when the window is narrow.
struct AppShell: View {
    let account: Account
    @Environment(AppModel.self) private var app
    @State private var shell = ShellModel()

    var body: some View {
        @Bindable var shell = shell
        Group {
            if UIDevice.current.userInterfaceIdiom == .pad {
                PadShell(account: account, shell: shell)
            } else {
                PhoneTabs(shell: shell)
            }
        }
        .task { await shell.reload(using: app.backend) }
        .fullScreenCover(isPresented: $shell.menuOpen) {
            MenuView(account: account, shell: shell)
        }
    }
}

/// Three tabs, each with its own navigation.
///
/// Everything in the bars is a standard tab or toolbar item with a title and a symbol, so on
/// iPhone Duo the system can draw them down the side of the screen: the Menu button and the
/// screen's own buttons at the top, the tabs at the bottom.
struct PhoneTabs: View {
    let shell: ShellModel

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

/// The Menu button every tab starts its bar with. Beside the iPad sidebar there is none: the
/// sidebar holds what the Menu page does.
struct MenuToolbarItem: ToolbarContent {
    let shell: ShellModel
    @Environment(PadChrome.self) private var pad: PadChrome?

    var body: some ToolbarContent {
        if pad == nil {
            ToolbarItem(placement: .topBarLeading) {
                Button { shell.menuOpen = true } label: {
                    Label("Menu", systemImage: "line.3.horizontal")
                }
            }
        }
    }
}
