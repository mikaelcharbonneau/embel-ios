import Observation
import SwiftUI

/// What the sidebar and the screens beside it share, on iPad and on Mac. Screens read it from the
/// environment as an optional: it is there on iPad at every window size and on Mac, never on iPhone.
@MainActor
@Observable
final class PadChrome {
    /// How the window's width is used.
    enum Layout {
        /// Landscape and other wide windows: the sidebar beside the section, a brand beside its panel.
        case wide
        /// Portrait and medium windows: the icon rail beside the section. The full sidebar and a
        /// brand's panel open over the section instead of taking room from it.
        case rail
        /// Slide Over and other phone-width windows: the section alone, with a Menu button that
        /// opens the sidebar as a drawer.
        case drawer
    }

    var layout: Layout = .wide
    /// The sidebar shows as its icon rail (wide windows; the narrower layouts decide by themselves).
    var collapsed = false
    /// The full sidebar is open over the section (rail and drawer layouts).
    var drawerOpen = false
    /// "The brand so far" is open over the conversation (rail and drawer layouts).
    var panelOpen = false
    /// Moves the sidebar drawer; shared so the icon rail can pull the drawer out.
    @ObservationIgnored let sidebarDrive = DrawerDrive()
    @ObservationIgnored private var openBrands = 0
    @ObservationIgnored private var collapsedBeforeBrand = false

    /// A brand came on screen: the sidebar narrows by itself to leave it the room.
    func brandOpened() {
        openBrands += 1
        guard openBrands == 1 else { return }
        collapsedBeforeBrand = collapsed
        collapsed = true
    }

    /// The brand left: the sidebar returns to how it was before.
    func brandClosed() {
        openBrands = max(0, openBrands - 1)
        guard openBrands == 0 else { return }
        collapsed = collapsedBeforeBrand
        panelOpen = false
    }
}

#if os(iOS)
/// The signed-in app on iPad: a full-height sidebar on the left and the chosen section beside it,
/// as in the web app. The sidebar follows the window's width as the web app's does: full beside the
/// section when wide, an icon rail in portrait, and a drawer behind a Menu button when the window
/// is as narrow as a phone. The sections are the same views throughout, so turning the iPad or
/// resizing the window keeps the place and what was typed.
struct PadShell: View {
    let account: Account
    let shell: ShellModel
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var chrome = PadChrome()
    @State private var width: CGFloat?
    /// Sections are made when first shown and then kept, so each keeps its place and what was typed.
    @State private var visited: Set<ShellModel.Tab> = []

    /// Narrower than this, the full sidebar would crowd the section beside it.
    private static let wideWidth: CGFloat = 900
    /// Narrower than this, even the rail would.
    private static let railWidth: CGFloat = 600

    private var layout: PadChrome.Layout {
        guard let width else { return widthClass == .compact ? .drawer : .wide }
        if widthClass == .compact || width < Self.railWidth { return .drawer }
        return width >= Self.wideWidth ? .wide : .rail
    }

    var body: some View {
        HStack(spacing: 0) {
            if chrome.layout != .drawer {
                PadSidebar(
                    account: account, shell: shell, chrome: chrome,
                    presentation: chrome.layout == .wide ? .inline : .rail
                )
                // Dragging the rail towards the page pulls the full sidebar out under the finger.
                .modifier(DrawerPan(
                    drive: chrome.sidebarDrive,
                    direction: DrawerDrive.closingDirection(edge: .leading, layoutDirection: layoutDirection),
                    opensOnly: true,
                    enabled: chrome.layout == .rail
                ))
            }
            sections
        }
        .overlay { drawer }
        .environment(chrome)
        .animation(.easeOut(duration: 0.2), value: chrome.collapsed)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: layout, initial: true) {
            chrome.layout = layout
            // A wide window has the sidebar and the panel in view already.
            if layout == .wide {
                chrome.drawerOpen = false
                chrome.panelOpen = false
            }
        }
        // Menu is the iPhone's page; on iPad the same request opens the drawer.
        .onChange(of: shell.menuOpen, initial: true) {
            guard shell.menuOpen else { return }
            shell.menuOpen = false
            chrome.drawerOpen = chrome.layout != .wide
        }
        // On iPad, Plans opens as a sheet over the section.
        .sheet(isPresented: Binding(get: { shell.plansOpen }, set: { shell.plansOpen = $0 })) {
            NavigationStack {
                PlansView(shell: shell)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { shell.plansOpen = false }
                        }
                    }
            }
        }
        // On iPad, Settings is a section of the sidebar.
        .onChange(of: shell.settingsOpen, initial: true) {
            guard shell.settingsOpen else { return }
            shell.settingsOpen = false
            shell.tab = .settings
            chrome.drawerOpen = false
        }
        #if DEBUG
        // Debug builds only: `-EmbelDebugScreen panel` opens a brand with its panel showing.
        .task {
            if UserDefaults.standard.string(forKey: "EmbelDebugScreen") == "panel" { chrome.panelOpen = true }
        }
        #endif
    }

    /// The full sidebar over the section, with the section dimmed behind it. It follows the finger:
    /// dragged away or flicked, it closes; tapping the dimmed part closes it too.
    @ViewBuilder private var drawer: some View {
        if chrome.layout != .wide {
            SideDrawer(
                isOpen: Binding(get: { chrome.drawerOpen }, set: { chrome.drawerOpen = $0 }),
                closeLabel: "Close sidebar",
                drive: chrome.sidebarDrive
            ) {
                PadSidebar(account: account, shell: shell, chrome: chrome, presentation: .drawer)
            }
        }
    }

    private var sections: some View {
        ZStack {
            section(.home) { HomeView(shell: shell) }
            section(.projects) { ProjectsView(shell: shell) }
            section(.library) { LibraryView(shell: shell) }
            section(.styles) { StylesView(shell: shell) }
            section(.settings) { SettingsView(account: account, shell: shell, standalone: true) }
        }
        .onChange(of: shell.tab, initial: true) { visited.insert(shell.tab) }
    }

    @ViewBuilder private func section(_ tab: ShellModel.Tab, @ViewBuilder content: () -> some View) -> some View {
        let shown = shell.tab == tab
        if shown || visited.contains(tab) {
            content()
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
                .accessibilityHidden(!shown)
        }
    }
}

#endif

/// A brand on iPad and Mac. In a wide window the conversation is on the left and the panel on the right,
/// with a 1-point line between them. In a narrower one the conversation has the whole width and the
/// panel opens over its right side from a button in the bar.
struct PadBrandPanes<Chat: View, Panel: View>: View {
    @ViewBuilder var chat: Chat
    @ViewBuilder var panel: Panel
    @Environment(PadChrome.self) private var chrome: PadChrome?

    private static var panelWidth: CGFloat { 400 }
    private var beside: Bool { (chrome?.layout ?? .wide) == .wide }
    private var open: Bool { chrome?.panelOpen ?? false }

    var body: some View {
        HStack(spacing: 0) {
            chat
                .frame(maxWidth: .infinity)
            if beside {
                line
                panel
                    .frame(minWidth: 300, idealWidth: Self.panelWidth, maxWidth: 440)
            }
        }
        .overlay { over }
        .background(Tokens.Palette.bgCanvas)
    }

    private var line: some View {
        Rectangle()
            .fill(Tokens.Palette.border)
            .frame(width: Tokens.Size.border)
            .ignoresSafeArea(edges: .bottom)
    }

    /// The panel over the conversation's right side. It follows the finger as the sidebar drawer does.
    @ViewBuilder private var over: some View {
        if !beside {
            SideDrawer(
                isOpen: Binding(get: { open }, set: { chrome?.panelOpen = $0 }),
                edge: .trailing,
                backing: Tokens.Palette.bgCanvas,
                bleed: .bottom,
                closeLabel: "Close the brand so far"
            ) {
                HStack(spacing: 0) {
                    line
                    panel
                }
                .frame(maxWidth: Self.panelWidth)
                .background(Tokens.Palette.bgCanvas.ignoresSafeArea(edges: .bottom))
                // Some of the conversation stays in view, to tap and close the panel.
                .padding(.leading, Tokens.Space.s12)
                .accessibilityAddTraits(.isModal)
            }
        }
    }
}
