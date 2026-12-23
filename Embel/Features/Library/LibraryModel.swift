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
    /// The files on screen couldn't be read again, so newer ones may be missing.
    private(set) var refreshFailed = false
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
    /// Whether every file of the brands on screen is listed, so that each can be named by its number
    /// ("Logo concept 3"), as on the website. "In your brands" leaves files out, as a file type does.
    var numbered: Bool { tab == .everythingMade && !hasMore && format == nil }
    private var next: LibraryCursor?
    @ObservationIgnored private var generation = 0
    /// Counts the changes of the list, so a page asked for before one isn't added after it.
    @ObservationIgnored private var changes = 0

    /// The most files the server sends at a time (`ASSET_LIBRARY_MAX_PAGE_SIZE` in the web app).
    private static let largestPage = 100

    var hasMore: Bool { next != nil }

    /// Reads the current view again from its start, through the oldest file already listed, so the
    /// place in a long list is kept (`readAssetLibraryWindow` in the web app). New files show as soon
    /// as they arrive; the rest of the list stays until all of it was read, and when it can't be.
    func reload(using api: EmbelWebAPI?) async {
        guard let api else { return }
        generation += 1
        let mine = generation
        if status == .failed { status = .loading }
        let limit = items.isEmpty ? nil : Self.largestPage
        var cursor: LibraryCursor?
        do {
            var files: [LibraryItem] = []
            // New files push the old ones onto later pages. Ten pages more than before is room for
            // them, and an end to the reading whatever the server answers.
            for _ in 0..<(items.count / Self.largestPage + 10) {
                let page = try await api.library(
                    tab: tab, projectId: projectId, format: format, after: cursor, limit: limit
                )
                guard mine == generation else { return }
                if cursor == nil, Self.meets(page.items, items) { items = Self.joined(page.items, items) }
                files = Self.joined(files, page.items)
                cursor = page.nextCursor
                guard let cursor, let oldest = items.last, !cursor.reaches(oldest) else { break }
            }
            list(files, next: cursor)
            status = .loaded
            refreshFailed = false
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            if projectId != nil, cursor == nil, error as? WebAPIError == .refused("not_found") {
                // The brand isn't in this workspace anymore: every brand's files instead.
                await show(projectId: .some(nil), using: api)
            } else if items.isEmpty {
                status = .failed
            } else {
                refreshFailed = true
            }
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
        list([], next: nil)
        status = .loading
        await reload(using: api)
    }

    func loadMore(using api: EmbelWebAPI?) async {
        guard let api, let cursor = next, !loadingMore else { return }
        let mine = changes
        loadingMore = true
        loadMoreFailed = false
        do {
            let page = try await api.library(tab: tab, projectId: projectId, format: format, after: cursor)
            // The list was read again meanwhile: this page may not be the one that follows it now.
            guard mine == changes else { return }
            list(Self.joined(items, page.items), next: page.nextCursor)
        } catch {
            guard mine == changes else { return }
            loadingMore = false
            // Scrolling away from the end stops the reading. That is no failure.
            loadMoreFailed = !(error is CancellationError)
        }
    }

    private func list(_ files: [LibraryItem], next: LibraryCursor?) {
        items = files
        self.next = next
        loadingMore = false
        loadMoreFailed = false
        changes += 1
    }

    /// Whether a page holds a file of the list, so that nothing is missing between the two.
    private static func meets(_ page: [LibraryItem], _ files: [LibraryItem]) -> Bool {
        let known = Set(files.map(\.id))
        return page.contains { known.contains($0.id) }
    }

    /// The files with a page's added, each listed once.
    private static func joined(_ files: [LibraryItem], _ page: [LibraryItem]) -> [LibraryItem] {
        let known = Set(files.map(\.id))
        return files + page.filter { !known.contains($0.id) }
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
