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
    private(set) var brands: [Brand] = []
    private(set) var loadingMore = false
    private(set) var loadMoreFailed = false
    @ObservationIgnored private var next: BrandCursor?
    @ObservationIgnored private var generation = 0

    var hasMore: Bool { next != nil }

    /// Reads the first page again. The list on screen is kept until the new one arrives.
    func reload(using backend: EmbelBackend?) async {
        guard let backend else { return }
        generation += 1
        let mine = generation
        if brands.isEmpty { status = .loading }
        do {
            let workspace = try await backend.currentWorkspace()
            let page = try await backend.brands(in: workspace, after: nil)
            guard mine == generation else { return }
            self.workspace = workspace
            brands = page.brands
            next = page.next
            loadMoreFailed = false
            status = .loaded
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            if brands.isEmpty { status = .failed }
        }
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
}
