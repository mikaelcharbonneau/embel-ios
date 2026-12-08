import Observation
import SwiftUI

/// What the iPad sidebar and the screens beside it share. Screens read it from the environment as
/// an optional: it is there only beside the sidebar, never on iPhone or in the narrow fallback.
@MainActor
@Observable
final class PadChrome {
    /// The sidebar shows as its icon rail.
    var collapsed = false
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
    }
}

/// The signed-in app on iPad: a full-height sidebar on the left and the chosen section beside it,
/// as in the web app. In a narrow window (portrait on most iPads, Slide Over, a small Split View)
/// it is the same tabs as on iPhone.
struct PadShell: View {
    let account: Account
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var chrome = PadChrome()
    @State private var width: CGFloat?
    /// Sections are made when first shown and then kept, so each keeps its place and what was typed.
    @State private var visited: Set<ShellModel.Tab> = []

    /// Narrower than this, the sidebar would crowd the section beside it.
    private static let minimumWidth: CGFloat = 900

    private var wide: Bool {
        widthClass == .regular && (width ?? Self.minimumWidth) >= Self.minimumWidth
    }

    var body: some View {
        Group {
            if wide {
                HStack(spacing: 0) {
                    PadSidebar(account: account, shell: shell, chrome: chrome)
                    sections
                }
                .environment(chrome)
                .animation(.easeOut(duration: 0.2), value: chrome.collapsed)
            } else {
                PhoneTabs(shell: shell)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: wide) {
            // The two layouts are different screens: a brand started from Home in one is found in
            // Projects in the other, so the list should know it.
            Task { await shell.reload(using: app.backend) }
        }
    }

    private var sections: some View {
        ZStack {
            section(.home) { HomeView(shell: shell) }
            section(.projects) { ProjectsView(shell: shell) }
            section(.library) { LibraryView(shell: shell) }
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

/// A brand beside the iPad sidebar: the conversation on the left, the panel on the right, a
/// 1-point line between them.
struct PadBrandPanes<Chat: View, Panel: View>: View {
    @ViewBuilder var chat: Chat
    @ViewBuilder var panel: Panel

    var body: some View {
        HStack(spacing: 0) {
            chat
                .frame(maxWidth: .infinity)
            Rectangle()
                .fill(Tokens.Palette.border)
                .frame(width: Tokens.Size.border)
                .ignoresSafeArea(edges: .bottom)
            panel
                .frame(minWidth: 300, idealWidth: 400, maxWidth: 440)
        }
        .background(Tokens.Palette.bgCanvas)
    }
}
