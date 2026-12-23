import SwiftUI

/// The signed-in app. On iPhone and iPhone Duo it is four tabs with the Menu page; on iPad it is
/// the sidebar (`PadShell`) at every window size; on Mac it is the same sidebar in a window (`MacShell`).
struct AppShell: View {
    private struct Place: Equatable {
        let tab: ShellModel.Tab
        let menu: Bool
    }

    let account: Account
    @Environment(AppModel.self) private var app
    @State private var shell = ShellModel()

    var body: some View {
        @Bindable var shell = shell
        Group {
            #if os(macOS)
            MacShell(account: account, shell: shell)
            #else
            if UIDevice.current.userInterfaceIdiom == .pad {
                PadShell(account: account, shell: shell)
            } else {
                PhoneTabs(shell: shell)
                    .modifier(MenuPresentation(account: account, shell: shell))
                    // On iPhone, Settings lives inside the Menu.
                    .onChange(of: shell.settingsOpen, initial: true) {
                        if shell.settingsOpen { shell.menuOpen = true }
                    }
                    // Plans too.
                    .onChange(of: shell.plansOpen, initial: true) {
                        if shell.plansOpen { shell.menuOpen = true }
                    }
            }
            #endif
        }
        .task { await shell.reload(using: app.backend) }
        // The sections read what they list again on every visit. When that is in another workspace,
        // because the person switched on the website, the rest of the app goes along. The iPhone's Menu,
        // which names the workspace, counts as a visit too.
        .visitTask(id: Place(tab: shell.tab, menu: shell.menuOpen)) { await shell.followWorkspace(using: app.backend) }
    }
}

#if os(iOS)

/// How the Menu comes up on iPhone. On a regular iPhone it is a full-height sheet, so it can be
/// pulled down with a finger: it follows the finger, a flick sends it away, and letting go early
/// brings it back, all with the system's own sheet. Its Close button stays. On iPhone Duo it is the
/// full page it has been, where the system draws its buttons down the side of the screen.
private struct MenuPresentation: ViewModifier {
    let account: Account
    let shell: ShellModel

    private var pullsDown: Bool {
        #if DEBUG
        // Debug builds only: `-EmbelDebugMenuSheet YES` tries the sheet on iPhone Duo too.
        if UserDefaults.standard.bool(forKey: "EmbelDebugMenuSheet") { return true }
        #endif
        return !DeviceHingeState.found
    }

    /// One of the two is ever shown. Both are always attached, so the tabs under them keep their
    /// place whichever it is.
    private func open(sheet: Bool) -> Binding<Bool> {
        Binding(
            get: { shell.menuOpen && pullsDown == sheet },
            set: { if !$0 { shell.menuOpen = false } }
        )
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: open(sheet: true)) {
                MenuView(account: account, shell: shell)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationBackground(Tokens.Palette.bgCanvas)
            }
            .fullScreenCover(isPresented: open(sheet: false)) {
                MenuView(account: account, shell: shell)
            }
    }
}

/// Four tabs, each with its own navigation, as the web app's sidebar has Home, Projects, Library and Styles.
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
                .id(shell.workspaceChanges)
                .tabItem { TabLabel("Library", systemImage: "books.vertical") }
                .tag(ShellModel.Tab.library)
            StylesView(shell: shell)
                .tabItem { TabLabel("Styles", systemImage: "paintpalette") }
                .tag(ShellModel.Tab.styles)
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

#endif

/// The Menu button every tab starts its bar with. On iPad the sidebar holds what the Menu page
/// does, so there is a button only in a phone-width window, where it opens the sidebar as a drawer.
/// A Mac window always has its sidebar, so it never has the button.
struct MenuToolbarItem: ToolbarContent {
    let shell: ShellModel
    @Environment(PadChrome.self) private var pad: PadChrome?

    private var shown: Bool { !Platform.isMac && (pad == nil || pad?.layout == .drawer) }

    var body: some ToolbarContent {
        if shown {
            ToolbarItem(placement: .barLeading) {
                Button {
                    if let pad { pad.drawerOpen = true } else { shell.menuOpen = true }
                } label: {
                    Label("Menu", systemImage: "line.3.horizontal")
                }
            }
        }
    }
}
