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
    /// Counts requests for Home's prompt, so Home can leave a brand it started and show it again.
    private(set) var newBrandRequests = 0
    /// Counts Reload requests (the Mac's View menu), so the section on screen reads its own list again.
    private(set) var reloadRequests = 0
    /// Counts choices of Library while it is on screen, so a file's page gives way to the list.
    private(set) var libraryListRequests = 0
    let brands = BrandsModel()
    private(set) var credits: CreditSummary?
    /// Counts moves to another workspace. The Library and Styles start over with each one, so nothing
    /// of the last workspace stays on screen: its files, a filter by one of its brands, an open file.
    var workspaceChanges: Int { brands.workspaceChanges }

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
        let credits = await backend.creditSummary(for: workspace)
        // The person may have moved to another workspace meanwhile.
        if brands.workspace?.id == workspace.id { self.credits = credits }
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

    /// The person moved to another workspace in Settings: its name shows at once, and its brands and
    /// credits once they are read. The brand that is open in Projects and the one started from Home
    /// close, as the website leaves a brand's page then.
    func moved(from left: String?, to workspace: Workspace?) {
        // An answer can take long enough for a visit to have followed by itself. What the person opened
        // since then is in the new workspace, and stays. (Which one that is, only leaving doesn't say.)
        let shown = brands.workspace?.id.lowercased()
        let followed = if let workspace { workspace.id.lowercased() == shown } else { shown != nil && shown != left?.lowercased() }
        if followed { return }
        brands.move(to: workspace)
        credits = nil
        projectsPath = []
        newBrandRequests += 1
    }

    /// The person may have switched on the website or on another device while the app was open.
    func followWorkspace(using backend: EmbelBackend?) async {
        guard let backend, brands.status != .loading, let id = try? await backend.currentWorkspaceId() else { return }
        await follow(id, using: backend)
    }

    /// Reads everything again when the person is in another workspace than the one on screen, or when it
    /// couldn't be read before.
    func follow(_ workspaceId: String, using backend: EmbelBackend?) async {
        guard brands.status == .failed || brands.workspace.map({ $0.id.lowercased() != workspaceId.lowercased() }) == true
        else { return }
        // Its own task: leaving the section meanwhile would leave the brands half read.
        await Task { await reload(using: backend) }.value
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
