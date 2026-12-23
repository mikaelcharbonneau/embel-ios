import Foundation
import Observation

/// What the tabs and the Menu share: the workspace's brands and its credits, each read once and
/// refreshed together.
@MainActor
@Observable
final class ShellModel {
    enum Tab: Hashable { case home, projects, library, styles, settings }

    var tab: Tab = .home
    /// The brand open in the Projects tab, if any.
    var projectsPath: [Brand] = []
    var menuOpen = false
    /// Settings is asked for: on iPhone it opens inside the Menu, on iPad as the sidebar's section.
    var settingsOpen = false
    /// Plans is asked for: on iPhone it opens inside the Menu, on iPad as a sheet.
    var plansOpen = false
    /// The Settings category to show: Account, Workspace or Usage.
    var settingsCategory: SettingsView.Category = .account
    /// Counts New brand requests, so Home can leave a brand it started and show its prompt again.
    private(set) var newBrandRequests = 0
    /// Counts Reload requests (the Mac's View menu), so the section on screen reads its own list again.
    private(set) var reloadRequests = 0
    /// Counts choices of Library while it is on screen, so a file's page gives way to the list.
    private(set) var libraryListRequests = 0
    let brands = BrandsModel()
    private(set) var credits: CreditSummary?

    func reload(using backend: EmbelBackend?) async {
        #if DEBUG
        if Self.debugSample {
            brands.loadSample()
            credits = CreditSummary(planId: "pro", balance: 120)
            applyDebugStart()
            return
        }
        #endif
        await brands.reload(using: backend)
        guard let backend, let workspace = brands.workspace else { return }
        credits = await backend.creditSummary(for: workspace)
        #if DEBUG
        applyDebugStart()
        #endif
    }

    #if DEBUG
    /// Debug builds only: `-EmbelDebugSample YES` shows the signed-in app with made-up brands and
    /// no account, for looking at layouts. Nothing in it can be saved or sent.
    static var debugSample: Bool { UserDefaults.standard.bool(forKey: "EmbelDebugSample") }

    /// The made-up workspace's id: a UUID like real ones, so a StoreKit test purchase can carry it.
    static let sampleWorkspaceId = "00000000-0000-4000-8000-000000000001"

    @ObservationIgnored private var debugStartApplied = false

    /// Debug builds only: start on a given screen, for screenshots where nothing can tap.
    /// `-EmbelDebugScreen projects|library|styles|settings|workspace|usage|plans|menu|brand|panel` as a launch argument (on iPad, `menu`
    /// opens the sidebar drawer and `panel` a brand with "the brand so far" showing).
    private func applyDebugStart() {
        guard !debugStartApplied else { return }
        debugStartApplied = true
        switch UserDefaults.standard.string(forKey: "EmbelDebugScreen") {
        case "projects": tab = .projects
        case "library": tab = .library
        case "styles": tab = .styles
        case "menu": menuOpen = true
        case "plans": openPlans()
        case "settings", "workspace", "usage":
            openSettings(UserDefaults.standard.string(forKey: "EmbelDebugScreen") == "workspace" ? .workspace
                : UserDefaults.standard.string(forKey: "EmbelDebugScreen") == "usage" ? .usage : .account)
        case "brand", "panel": if let first = brands.brands.first { open(first) }
        default: break
        }
    }
    #endif

    /// Opens a brand in the Projects tab, from anywhere.
    func open(_ brand: Brand) {
        menuOpen = false
        settingsOpen = false
        tab = .projects
        projectsPath = [brand]
    }

    /// Opens Settings at a category, from anywhere.
    func openSettings(_ category: SettingsView.Category = .account) {
        settingsCategory = category
        settingsOpen = true
    }

    /// Opens Plans, from anywhere.
    func openPlans() {
        plansOpen = true
    }

    /// Goes to a section, from anywhere. Choosing Projects from inside a brand returns to the list.
    func show(_ section: Tab) {
        menuOpen = false
        settingsOpen = false
        if section == .projects { projectsPath = [] }
        tab = section
    }

    /// Returns from a file's page to the Library's list.
    func showLibraryList() {
        libraryListRequests += 1
    }

    /// Reads the brands and credits again, and asks the section on screen to read its own list again.
    func reloadEverything(using backend: EmbelBackend?) async {
        reloadRequests += 1
        await reload(using: backend)
    }

    /// Goes to Home, where a brand starts.
    func newBrand() {
        menuOpen = false
        settingsOpen = false
        projectsPath = []
        tab = .home
        newBrandRequests += 1
    }
}
