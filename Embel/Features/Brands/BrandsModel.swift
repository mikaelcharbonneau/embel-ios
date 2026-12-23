import Foundation
import Observation

/// The signed-in person's brands in their current workspace.
@MainActor
@Observable
final class BrandsModel {
    enum Status: Equatable {
        case loading
        case loaded
        case failed
    }

    private(set) var status: Status = .loading
    private(set) var workspace: Workspace?
    /// Counts the changes from one workspace to another. The first one is no change.
    private(set) var workspaceChanges = 0
    private(set) var brands: [Brand] = []
    private(set) var loadingMore = false
    private(set) var loadMoreFailed = false
    @ObservationIgnored private var next: BrandCursor?
    @ObservationIgnored private var generation = 0

    var hasMore: Bool { next != nil }

    #if DEBUG
    /// Debug builds only: made-up brands, for looking at layouts without an account.
    func loadSample() {
        let names: [(String, String)] = [
            ("Harbor Coffee", "A neighborhood coffee shop serving carefully sourced coffee and simple seasonal food."),
            ("Fern & Field", "An independent skincare studio offering thoughtful personal treatments."),
            ("Margin", "An independent magazine about the people shaping everyday culture."),
            ("Lantern Books", "A small bookshop with a reading room and evening events."),
            ("Tidewater Cycles", "A bicycle repair shop and cafe by the river path."),
            ("Northlight Studio", "A two-person architecture practice for small homes."),
            ("Pilot Bakery", "A sourdough bakery that sells out by noon."),
        ]
        workspace = Workspace(id: ShellModel.sampleWorkspaceId, name: "Sample Studio", role: "owner")
        brands = names.enumerated().map { index, item in
            Brand(
                id: "sample-\(index)", name: item.0, idea: item.1,
                createdAt: Date(timeIntervalSince1970: 1_796_000_000 - Double(index) * 86_400),
                cursor: BrandCursor(createdAt: "", id: "sample-\(index)")
            )
        }
        status = .loaded
    }
    #endif

    /// Reads the first page again. The list on screen is kept until the new one arrives.
    func reload(using backend: EmbelBackend?) async {
        guard let backend else { return }
        generation += 1
        let mine = generation
        if status == .failed { status = .loading }
        do {
            let workspace = try await backend.currentWorkspace()
            let page = try await backend.brands(in: workspace, after: nil)
            guard mine == generation else { return }
            show(page, in: workspace)
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            if brands.isEmpty { status = .failed }
        }
    }

    /// The workspace is another one when the person switched on the website or on another device.
    func show(_ page: BrandPage, in workspace: Workspace) {
        if let last = self.workspace, last.id.lowercased() != workspace.id.lowercased() { workspaceChanges += 1 }
        self.workspace = workspace
        brands = page.brands
        next = page.next
        loadMoreFailed = false
        status = .loaded
        // A next page that was asked for before belongs after the last list, not after this one.
        generation += 1
    }

    /// The person moved to another workspace: nothing of the last one stays, nor arrives late. `workspace`
    /// is nil when the server chose the next one, which the next reading tells.
    func move(to workspace: Workspace?) {
        generation += 1
        workspaceChanges += 1
        self.workspace = workspace
        brands = []
        next = nil
        loadMoreFailed = false
        status = .loading
    }

    func loadMore(using backend: EmbelBackend?) async {
        guard let backend, let workspace, let cursor = next, !loadingMore else { return }
        let mine = generation
        loadingMore = true
        loadMoreFailed = false
        defer { loadingMore = false }
        do {
            let page = try await backend.brands(in: workspace, after: cursor)
            guard mine == generation else { return }
            let known = Set(brands.map(\.id))
            brands.append(contentsOf: page.brands.filter { !known.contains($0.id) })
            next = page.next
        } catch {
            guard mine == generation else { return }
            loadMoreFailed = true
        }
    }

    /// Shows a name saved with Rename at once, everywhere the brand is listed.
    func renamed(_ id: String, to name: String, revision: Int) {
        guard let index = brands.firstIndex(where: { $0.id == id }) else { return }
        brands[index].name = name
        brands[index].revision = max(brands[index].revision, revision)
    }

    /// Takes a brand that moved to Deleted projects off the list.
    func removed(_ id: String) {
        brands.removeAll { $0.id == id }
    }
}
