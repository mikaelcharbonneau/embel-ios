import Foundation
import Observation

/// What the tabs and the Menu share: the workspace's brands and its credits, each read once and
/// refreshed together.
@MainActor
@Observable
final class ShellModel {
    enum Tab: Hashable { case home, projects, library }

    var tab: Tab = .home
    /// The brand open in the Projects tab, if any.
    var projectsPath: [Brand] = []
    var menuOpen = false
    let brands = BrandsModel()
    private(set) var credits: CreditSummary?

    func reload(using backend: EmbelBackend?) async {
        await brands.reload(using: backend)
        guard let backend, let workspace = brands.workspace else { return }
        credits = await backend.creditSummary(for: workspace)
        #if DEBUG
        applyDebugStart()
        #endif
    }

    #if DEBUG
    @ObservationIgnored private var debugStartApplied = false

    /// Debug builds only: start on a given screen, for screenshots where nothing can tap.
    /// `-EmbelDebugScreen projects|library|menu|brand` as a launch argument.
    private func applyDebugStart() {
        guard !debugStartApplied else { return }
        debugStartApplied = true
        switch UserDefaults.standard.string(forKey: "EmbelDebugScreen") {
        case "projects": tab = .projects
        case "library": tab = .library
        case "menu": menuOpen = true
        case "brand": if let first = brands.brands.first { open(first) }
        default: break
        }
    }
    #endif

    /// Opens a brand in the Projects tab, from anywhere.
    func open(_ brand: Brand) {
        menuOpen = false
        tab = .projects
        projectsPath = [brand]
    }

    /// Goes to Home, where a brand starts.
    func newBrand() {
        menuOpen = false
        projectsPath = []
        tab = .home
    }
}
