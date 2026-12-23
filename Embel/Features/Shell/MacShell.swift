#if os(macOS)
import SwiftUI

/// The signed-in app on Mac: the same sidebar and sections as on iPad, in a window. The sidebar is
/// the window's own sidebar column, full height, shown and hidden with the window's button; each
/// section's title, search and buttons are in the window's toolbar; the menu bar has New Brand,
/// the sections and Reload.
struct MacShell: View {
    let account: Account
    let shell: ShellModel
    @State private var chrome = PadChrome()
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var width: CGFloat?

    /// Narrower than this, "the brand so far" opens over the conversation instead of beside it.
    private static let besideWidth: CGFloat = 720

    private var layout: PadChrome.Layout {
        guard let width else { return .wide }
        return width >= Self.besideWidth ? .wide : .rail
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            PadSidebar(account: account, shell: shell, chrome: chrome, presentation: .column)
                .navigationSplitViewColumnWidth(PadSidebar.fullWidth)
        } detail: {
            section
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .environment(chrome)
        // The menu bar's commands act on this window's sections.
        .focusedSceneValue(\.embelShell, shell)
        .onChange(of: layout, initial: true) {
            chrome.layout = layout
            // Beside the conversation, the panel is in view already.
            if layout == .wide { chrome.panelOpen = false }
        }
        // Menu is the iPhone's page; a Mac window always shows its sidebar instead.
        .onChange(of: shell.menuOpen, initial: true) {
            guard shell.menuOpen else { return }
            shell.menuOpen = false
            columns = .all
        }
        // On Mac, as on iPad, Settings is a section of the sidebar.
        .onChange(of: shell.settingsOpen, initial: true) {
            guard shell.settingsOpen else { return }
            shell.settingsOpen = false
            shell.tab = .settings
        }
        // Plans opens as a sheet over the window.
        .sheet(isPresented: Binding(get: { shell.plansOpen }, set: { shell.plansOpen = $0 })) {
            NavigationStack {
                PlansView(shell: shell)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { shell.plansOpen = false }
                        }
                    }
            }
            .macSheet(width: 860, height: 640)
        }
        #if DEBUG
        // Debug builds only: `-EmbelDebugScreen panel` opens a brand with its panel showing.
        .task {
            if UserDefaults.standard.string(forKey: "EmbelDebugScreen") == "panel" { chrome.panelOpen = true }
        }
        #endif
    }

    /// One section at a time: a Mac window has a single toolbar, and a section kept alive behind
    /// another would leave its title, search field and buttons in it.
    @ViewBuilder private var section: some View {
        switch shell.tab {
        case .home: HomeView(shell: shell)
        case .projects: ProjectsView(shell: shell)
        case .library: LibraryView(shell: shell).id(shell.workspaceChanges)
        case .styles: StylesView(shell: shell)
        case .settings: SettingsView(account: account, shell: shell, standalone: true)
        }
    }
}

// MARK: Menu bar

private struct ShellFocusKey: FocusedValueKey {
    typealias Value = ShellModel
}

extension FocusedValues {
    /// The signed-in window's sections, for the menu bar. Absent on the sign-in screen.
    var embelShell: ShellModel? {
        get { self[ShellFocusKey.self] }
        set { self[ShellFocusKey.self] = newValue }
    }
}

/// The menu bar: New Brand in File, Settings in the app's menu, and the sections and Reload in
/// View, each with the shortcut a Mac app is expected to have. They are switched off while nobody
/// is signed in.
struct EmbelCommands: Commands {
    let app: AppModel
    @FocusedValue(\.embelShell) private var shell

    var body: some Commands {
        // The app has one window, so File > New makes a brand, not a window.
        CommandGroup(replacing: .newItem) {
            Button("New Brand") { shell?.newBrand() }
                .keyboardShortcut("n")
                .disabled(shell == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { shell?.openSettings() }
                .keyboardShortcut(",")
                .disabled(shell == nil)
        }
        CommandGroup(before: .toolbar) {
            Button("Home") { shell?.show(.home) }
                .keyboardShortcut("1")
                .disabled(shell == nil)
            Button("Projects") { shell?.show(.projects) }
                .keyboardShortcut("2")
                .disabled(shell == nil)
            Button("Library") { shell?.show(.library) }
                .keyboardShortcut("3")
                .disabled(shell == nil)
            Button("Styles") { shell?.show(.styles) }
                .keyboardShortcut("4")
                .disabled(shell == nil)
            Divider()
            Button("Reload") {
                guard let shell else { return }
                Task { await shell.reloadEverything(using: app.backend) }
            }
            .keyboardShortcut("r")
            .disabled(shell == nil)
            Divider()
        }
        CommandGroup(replacing: .help) {
            if let help = AppConfiguration.load()?.webURL.appendingPathComponent("help") {
                Link("Embel Help", destination: help)
            }
        }
    }
}
#endif
