import SwiftUI

extension EnvironmentValues {
    /// Whether the section this screen belongs to is the one being shown. Only iPad ever says no
    /// (`keptAlive`).
    @Entry fileprivate var sectionShown = true
}

extension View {
    /// A section that stays alive while another one is on screen, out of sight and out of reach. On iPad
    /// every section that was opened does (`PadShell`), so its place and anything typed are kept.
    func keptAlive(shown: Bool) -> some View {
        opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .environment(\.sectionShown, shown)
    }

    /// `task`, for each visit: it starts when the person comes to the section, from another one or back
    /// to the app, and is cancelled when they leave. A plain `task` starts when a view appears, and a
    /// section that is kept alive never disappears, so it would read its list a single time. It also
    /// starts over when `id` changes during a visit.
    func visitTask(id: some Equatable = 0, _ action: @escaping @MainActor () async -> Void) -> some View {
        modifier(VisitTask(id: id, action: action))
    }

    /// `onDisappear`, also for a section that is kept alive: when the person goes to another one.
    func onLeaving(_ action: @escaping @MainActor () -> Void) -> some View {
        modifier(Leaving(action: action))
    }
}

private struct Leaving: ViewModifier {
    let action: @MainActor () -> Void
    @Environment(\.sectionShown) private var shown

    func body(content: Content) -> some View {
        content
            .onDisappear { action() }
            .onChange(of: shown) { if !shown { action() } }
    }
}

private struct VisitTask<ID: Equatable>: ViewModifier {
    private struct Visit: Equatable {
        let here: Bool
        let id: ID
    }

    let id: ID
    let action: @MainActor () async -> Void
    @Environment(\.sectionShown) private var shown
    @Environment(\.scenePhase) private var scenePhase

    private var visiting: Bool {
        #if os(iOS)
        shown && scenePhase != .background
        #else
        // A Mac window makes each section anew, and has Reload in its View menu.
        shown
        #endif
    }

    func body(content: Content) -> some View {
        let visit = Visit(here: visiting, id: id)
        content.task(id: visit) {
            if visit.here { await action() }
        }
    }
}
