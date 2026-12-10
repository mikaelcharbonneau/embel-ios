import Foundation
import ImageIO
import Observation

/// The Library: the workspace's files in one of its two views, read a page at a time.
@MainActor
@Observable
final class LibraryModel {
    enum Status: Equatable { case loading, loaded, failed }

    private(set) var status: Status = .loading
    private(set) var items: [LibraryItem] = []
    private(set) var loadingMore = false
    private(set) var loadMoreFailed = false
    private(set) var tab: LibraryTab = .inYourBrands
    /// Only this brand's files, or every brand's.
    private(set) var projectId: String?
    /// Only this file type ("png", "svg", …), or every type.
    private(set) var format: String?

    /// The file types the Library can be narrowed to (`assetFileTypeSchema`).
    static let formats = ["png", "jpeg", "webp", "svg", "pdf", "zip", "json", "other"]

    var filtered: Bool { projectId != nil || format != nil }
    @ObservationIgnored private var next: LibraryCursor?
    @ObservationIgnored private var generation = 0

    var hasMore: Bool { next != nil }

    /// Reads the first page of the current view. What is on screen stays until the new page arrives.
    func reload(using api: EmbelWebAPI?) async {
        guard let api else { return }
        generation += 1
        let mine = generation
        if items.isEmpty { status = .loading }
        do {
            let page = try await api.library(tab: tab, projectId: projectId, format: format, after: nil)
            guard mine == generation else { return }
            items = page.items
            next = page.nextCursor
            loadMoreFailed = false
            status = .loaded
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            items = []
            status = .failed
        }
    }

    /// Changes the view or the filters and reads the Library again from the start.
    func show(
        _ tab: LibraryTab? = nil, projectId: String?? = nil, format: String?? = nil, using api: EmbelWebAPI?
    ) async {
        let newTab = tab ?? self.tab
        let newProject = projectId ?? self.projectId
        let newFormat = format ?? self.format
        guard newTab != self.tab || newProject != self.projectId || newFormat != self.format else { return }
        self.tab = newTab
        self.projectId = newProject
        self.format = newFormat
        items = []
        next = nil
        await reload(using: api)
    }

    func loadMore(using api: EmbelWebAPI?) async {
        guard let api, let cursor = next, !loadingMore else { return }
        let mine = generation
        loadingMore = true
        loadMoreFailed = false
        defer { loadingMore = false }
        do {
            let page = try await api.library(tab: tab, projectId: projectId, format: format, after: cursor)
            guard mine == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            next = page.nextCursor
        } catch {
            guard mine == generation else { return }
            loadMoreFailed = true
        }
    }
}

/// Reads the Library's pictures: each file once, a few at a time, and keeps small copies for the
/// grid. Files are private, so nothing is written to disk here.
actor LibraryImages {
    static let shared = LibraryImages()

    private let thumbnails = NSCache<NSString, PlatformImage>()
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private static let limit = 4

    /// A copy of the picture no larger than `side` pixels on its long edge, or `nil` if it cannot be read.
    func thumbnail(for version: AssetVersion, side: CGFloat, api: EmbelWebAPI) async -> PlatformImage? {
        let key = "\(version.versionId)-\(Int(side))" as NSString
        if let image = thumbnails.object(forKey: key) { return image }
        await enter()
        defer { leave() }
        if let image = thumbnails.object(forKey: key) { return image }
        guard !Task.isCancelled else { return nil }
        let data: Data
        do {
            data = try await api.file(of: version)
        } catch {
            // The grid shows the file's placeholder; the web API has logged why it couldn't be read.
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else {
            Log.files.error("A Library picture could not be drawn (version \(version.versionId, privacy: .public))")
            return nil
        }
        let result = PlatformImage.decoded(image)
        thumbnails.setObject(result, forKey: key)
        return result
    }

    private func enter() async {
        if running < Self.limit {
            running += 1
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func leave() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }
}
