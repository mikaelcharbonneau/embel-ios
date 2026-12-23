import CryptoKit
import Foundation
import Testing
@testable import Embel

/// The rule for where a file opens. The tap and the screen itself are not covered here.
@MainActor
@Suite("Where a Library file opens")
struct LibraryFilePlaceTests {
    @Test("On iPad it follows the window, whatever the iPadOS version and however the iPad is held", arguments: [
        (PadChrome.Layout.wide, true),
        (.rail, false),
        (.drawer, false),
    ])
    func pad(layout: PadChrome.Layout, beside: Bool) {
        for (systemSplits, widerThanTall) in [(true, true), (true, false), (false, true), (false, false)] {
            #expect(LibraryView.opensBeside(
                pad: layout, systemSplits: systemSplits, wide: true, widerThanTall: widerThanTall
            ) == beside)
        }
    }

    @Test("On iPhone it is beside the list only where the system shows them both", arguments: [
        ("iPhone Duo open, held sideways", true, true, true, true),
        ("iPhone Duo open, held upright", true, true, false, false),
        ("iPhone Duo closed, held sideways", true, false, true, false),
        ("a large iPhone held sideways, before iOS 27.1", false, true, true, false),
        ("an iPhone held upright", true, false, false, false),
    ])
    func phone(held: String, systemSplits: Bool, wide: Bool, widerThanTall: Bool, beside: Bool) {
        #expect(LibraryView.opensBeside(
            pad: nil, systemSplits: systemSplits, wide: wide, widerThanTall: widerThanTall
        ) == beside, "\(held)")
    }
}

@Suite("The file open in the Library")
struct LibraryOpenFileTests {
    private let files: [LibraryEntry]

    init() throws {
        let items = try Fixture.libraryItems([Fixture.libraryItem(id: "a2"), Fixture.libraryItem(id: "a1")])
        files = LibraryBrand.group(items, numbered: true, names: [:]).flatMap(\.sections).flatMap(\.entries)
        try #require(files.count == 2)
    }

    @Test("Turning or folding moves the open file to its other place, and back")
    func turning() {
        var file = LibraryOpenFile()
        file.open(files[0], beside: true)
        #expect(file.besideList == files[0])
        #expect(file.pages.isEmpty)

        file.move(beside: false, hasList: true)
        #expect(file.besideList == nil)
        #expect(file.pages == [files[0]])

        file.move(beside: true, hasList: true)
        #expect(file.besideList == files[0])
        #expect(file.pages.isEmpty)
    }

    @Test("A file closed with Back stays closed, whichever file was open before it")
    func closed() {
        var file = LibraryOpenFile()
        file.open(files[0], beside: true)
        file.move(beside: false, hasList: true)
        // Back empties the page stack's path.
        file.pages = []
        file.open(files[1], beside: false)
        file.pages = []

        file.move(beside: true, hasList: true)
        #expect(file.besideList == nil)
        file.move(beside: false, hasList: true)
        #expect(file.pages.isEmpty)
    }

    @Test("With no list on screen, no file opens by itself and an open page stays")
    func noList() {
        var file = LibraryOpenFile()
        // Filters that match nothing hide the file beside the list, so it must not return as a page.
        file.open(files[0], beside: true)
        file.move(beside: false, hasList: false)
        #expect(file.pages.isEmpty)
        file.move(beside: true, hasList: true)
        #expect(file.besideList == nil)

        file.open(files[1], beside: false)
        file.move(beside: true, hasList: false)
        #expect(file.pages == [files[1]])
        #expect(file.besideList == nil)
    }

    @Test("A file that left the list closes beside it; other filters and an open page change nothing")
    func leftTheList() {
        let both = files.map(\.item), other = [files[1].item]
        var file = LibraryOpenFile()
        file.open(files[0], beside: true)
        file.listChanged(from: both, to: both)
        #expect(file.besideList == files[0])

        // Other filters empty the list before they fill it again.
        file.listChanged(from: both, to: [])
        file.listChanged(from: [], to: other)
        #expect(file.besideList == files[0])

        file.listChanged(from: both, to: other)
        #expect(file.besideList == nil)

        file.open(files[0], beside: false)
        file.listChanged(from: both, to: other)
        #expect(file.pages == [files[0]])
    }
}

@Suite("Library names and sections")
struct LibraryLabelTests {
    @Test("Stored kinds read as plain names", arguments: [
        ("logo_identity_system", "Direction board"),
        ("LOGO_CONCEPT", "Logo concept"),
        ("logo_mockup", "Logo mockup"),
        ("Primary mark", "Primary mark"),
        ("  ", "Saved file"),
    ])
    func title(kind: String, expected: String) {
        #expect(LibraryLabels.title(kind: kind) == expected)
    }

    @Test("Each kind sits in its section of the journey", arguments: [
        ("logo_concept", LibraryLabels.Section.logoConcepts),
        ("logo_direction", .directionBoards),
        ("banner", .brandImages),
        ("logo_vector", .logoFiles),
        ("something_new", .other),
    ])
    func section(kind: String, expected: LibraryLabels.Section) {
        #expect(LibraryLabels.section(kind: kind) == expected)
    }

    @Test("Files are grouped by brand and numbered oldest first, as on the website")
    func grouping() throws {
        let items = try Fixture.libraryItems([
            Fixture.libraryItem(id: "a3", createdAt: "2026-12-03T10:00:00+00:00"),
            Fixture.libraryItem(id: "b1", kind: "banner", project: "p2", title: "Margin", createdAt: "2026-12-02T12:00:00+00:00"),
            Fixture.libraryItem(id: "a2", createdAt: "2026-12-02T10:00:00+00:00"),
            Fixture.libraryItem(id: "a1", createdAt: "2026-12-01T10:00:00+00:00"),
        ])
        let brands = LibraryBrand.group(items, numbered: true, names: ["p1": "Harbor"])

        #expect(brands.map(\.id) == ["p1", "p2"])
        // The name given with Rename wins over the saved title.
        #expect(brands.map(\.name) == ["Harbor", "Margin"])
        let concepts = try #require(brands[0].sections.first)
        #expect(concepts.section == .logoConcepts)
        #expect(concepts.entries.map(\.name) == ["Logo concept 3", "Logo concept 2", "Logo concept 1"])
        // A single file of its kind keeps its plain name.
        #expect(brands[1].sections.first?.entries.map(\.name) == ["Banner"])
    }

    @Test("Without every file loaded, no numbers are shown: they would be wrong")
    func unnumbered() throws {
        let items = try Fixture.libraryItems([Fixture.libraryItem(id: "a2"), Fixture.libraryItem(id: "a1")])
        let brands = LibraryBrand.group(items, numbered: false, names: [:])
        #expect(brands.first?.sections.first?.entries.map(\.name) == ["Logo concept", "Logo concept"])
    }

    @Test("The cursor goes back exactly as it came, nulls included")
    func cursorKeepsNulls() throws {
        let text = #"{"createdAt":"2026-12-01T10:00:00+00:00","assetId":"a1","tab":"all_generations","projectId":null,"format":null}"#
        let cursor = try JSONDecoder().decode(LibraryCursor.self, from: Data(text.utf8))
        let encoded = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(cursor))
        #expect(encoded == .object([
            "createdAt": .string("2026-12-01T10:00:00+00:00"), "assetId": .string("a1"),
            "tab": .string("all_generations"), "projectId": .null, "format": .null,
        ]))
    }

    @Test("Only stored pictures can be previewed")
    func preview() {
        func version(mime: String, state: String = "verified", format: String = "png") -> AssetVersion {
            AssetVersion(versionId: "v1", contentHash: "", createdAt: "", mimeType: mime, format: format, fileState: state)
        }
        #expect(version(mime: "image/png").canPreview)
        #expect(version(mime: "IMAGE/WebP; charset=binary").canPreview)
        #expect(version(mime: "IMAGE/WebP; charset=binary").previewMime == "image/webp")
        #expect(!version(mime: "application/pdf").canPreview)
        #expect(!version(mime: "image/png", state: "missing").canPreview)
        #expect(version(mime: "image/jpeg", format: "jpeg").fileExtension == "jpg")
        #expect(version(mime: "application/octet-stream", format: "other").formatName == "Other file")
    }
}

/// A file is shown or shared only when its bytes match the hash its record carries.
@Suite("Reading a Library file")
struct LibraryFileTests {
    private static let bytes = Data("the picture".utf8)
    private static let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()

    private func version(mime: String, hash: String = LibraryFileTests.hash) -> AssetVersion {
        AssetVersion(
            versionId: "v1", contentHash: hash, createdAt: "2026-12-01T10:00:00+00:00",
            mimeType: mime, format: "png", fileState: "verified"
        )
    }

    @Test("A picture is read through the private preview route")
    func picture() async throws {
        let server = StubServer(.answer(status: 200, body: Self.bytes))
        let data = try await server.api().file(of: version(mime: "image/png"))
        #expect(data == Self.bytes)
        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.line == "GET /api/assets/v1/preview")
        #expect(sent.headers["Accept"] == "image/png")
    }

    @Test("Bytes that don't match the hash are never handed over")
    func wrongBytes() async {
        let server = StubServer(.answer(status: 200, body: Data("another picture".utf8)))
        await #expect(throws: WebAPIError.unexpectedAnswer) {
            _ = try await server.api().file(of: version(mime: "image/png"))
        }
    }

    @Test("Another file is downloaded from its signed address, without the person's login")
    func download() async throws {
        let server = StubServer(
            .json(#"{"url": "https://files.test/signed?token=abc", "versionId": "V1", "contentHash": "\#(Self.hash)"}"#),
            .answer(status: 200, body: Self.bytes)
        )
        let data = try await server.api().file(of: version(mime: "application/pdf"))
        #expect(data == Self.bytes)

        let sent = await server.sent
        #expect(sent.map(\.line) == ["GET /api/assets/v1/download", "GET /signed"])
        #expect(sent[1].url.host == "files.test")
        #expect(sent[1].headers["Authorization"] == nil)
        #expect(sent[1].headers["X-Embel-Account"] == nil)
    }

    @Test("A download address that isn't HTTPS, or is for another file, is not followed")
    func oddDownload() async {
        let insecure = #"{"url": "http://files.test/signed", "versionId": "v1", "contentHash": "\#(Self.hash)"}"#
        let other = #"{"url": "https://files.test/signed", "versionId": "v2", "contentHash": "\#(Self.hash)"}"#
        for answer in [insecure, other] {
            let server = StubServer(.json(answer))
            await #expect(throws: WebAPIError.unexpectedAnswer) {
                _ = try await server.api().file(of: version(mime: "application/pdf"))
            }
            let sent = await server.sent
            #expect(sent.count == 1)
        }
    }

    @Test("A signed address that has expired is a failure, not an empty file")
    func expiredAddress() async {
        let server = StubServer(
            .json(#"{"url": "https://files.test/signed", "versionId": "v1", "contentHash": "\#(Self.hash)"}"#),
            .answer(status: 403, body: Data())
        )
        await #expect(throws: WebAPIError.unexpectedAnswer) {
            _ = try await server.api().file(of: version(mime: "application/pdf"))
        }
    }
}

@Suite("Library list")
@MainActor
struct LibraryModelTests {
    @Test("The first page loads, and the next page adds only files not yet listed")
    func pages() async throws {
        let server = StubServer(
            .json(Fixture.libraryPage([Fixture.libraryItem(id: "a3"), Fixture.libraryItem(id: "a2")], nextAfter: "a2")),
            .json(Fixture.libraryPage([Fixture.libraryItem(id: "a2"), Fixture.libraryItem(id: "a1")]))
        )
        let api = server.api()
        let model = LibraryModel()

        await model.reload(using: api)
        #expect(model.status == .loaded)
        #expect(model.items.map(\.id) == ["a3", "a2"])
        #expect(model.hasMore)

        await model.loadMore(using: api)
        #expect(model.items.map(\.id) == ["a3", "a2", "a1"])
        #expect(!model.hasMore)
        #expect(!model.loadMoreFailed)

        let sent = await server.sent
        #expect(sent.map(\.path) == ["/api/assets", "/api/assets"])
        let first = URLComponents(url: sent[0].url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        #expect(first.first { $0.name == "tab" }?.value == "my_selection")
        #expect(first.first { $0.name == "cursor" } == nil)
        // The cursor travels as JSON, with its time zone's "+" kept.
        #expect(!sent[1].query.contains("+"))
        let second = URLComponents(url: sent[1].url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        let cursorText = try #require(second.first { $0.name == "cursor" }?.value)
        let cursor = try JSONDecoder().decode(LibraryCursor.self, from: Data(cursorText.utf8))
        #expect(cursor.assetId == "a2")
        #expect(cursor.createdAt == "2026-12-01T10:00:00+00:00")
    }

    @Test("A first page that can't be read shows the failure, and a next page that can't keeps the list")
    func failures() async {
        let failing = StubServer(.noConnection)
        let model = LibraryModel()
        await model.reload(using: failing.api())
        #expect(model.status == .failed)
        #expect(model.items.isEmpty)

        let server = StubServer(
            .json(Fixture.libraryPage([Fixture.libraryItem(id: "a3")], nextAfter: "a3")), .refused(500)
        )
        let api = server.api()
        await model.reload(using: api)
        await model.loadMore(using: api)
        #expect(model.status == .loaded)
        #expect(model.items.map(\.id) == ["a3"])
        #expect(model.loadMoreFailed)
        #expect(model.hasMore)
    }

    @Test("Changing the view reads the Library again with the new filters")
    func filters() async {
        let server = StubServer(
            .json(Fixture.libraryPage([Fixture.libraryItem(id: "a3")])),
            .json(Fixture.libraryPage([Fixture.libraryItem(id: "z9")]))
        )
        let api = server.api()
        let model = LibraryModel()
        await model.reload(using: api)
        await model.show(.everythingMade, projectId: .some("P1"), format: .some("png"), using: api)

        #expect(model.items.map(\.id) == ["z9"])
        #expect(model.filtered)
        let sent = await server.sent
        let items = URLComponents(url: sent[1].url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        #expect(items.first { $0.name == "tab" }?.value == "all_generations")
        #expect(items.first { $0.name == "projectId" }?.value == "p1")
        #expect(items.first { $0.name == "format" }?.value == "png")

        // Asking for the view already shown reads nothing.
        await model.show(.everythingMade, using: api)
        let after = await server.sent
        #expect(after.count == 2)
    }

    // MARK: Reading the list again

    private func page(_ ids: String..., nextAfter: String? = nil) -> String {
        Fixture.libraryPage(ids.map { Fixture.libraryItem(id: $0) }, nextAfter: nextAfter)
    }

    /// The file each request went on from ("-" for the start), and how many files it asked for.
    private func asked(_ server: StubServer) async throws -> [String] {
        try await server.sent.map { request in
            let query = URLComponents(url: request.url, resolvingAgainstBaseURL: true)?.queryItems ?? []
            let cursor = try query.first { $0.name == "cursor" }?.value.map {
                try JSONDecoder().decode(LibraryCursor.self, from: Data($0.utf8)).assetId
            }
            return "\(cursor ?? "-") \(query.first { $0.name == "limit" }?.value ?? "40")"
        }
    }

    @Test("Coming back reads the list as far as it was read before, new files first")
    func readsAgainAsFar() async throws {
        let server = StubServer(
            .json(page("a4", "a3", nextAfter: "a3")), .json(page("a2", "a1", nextAfter: "a1")),
            // A file was made meanwhile, which leaves the oldest one listed on the third page.
            .json(page("a5", "a4", nextAfter: "a4")), .json(page("a3", "a2", nextAfter: "a2")),
            .json(page("a1", "a0", nextAfter: "a0"))
        )
        let api = server.api()
        let model = LibraryModel()
        await model.reload(using: api)
        await model.loadMore(using: api)
        #expect(model.items.map(\.id) == ["a4", "a3", "a2", "a1"])

        await model.reload(using: api)
        #expect(model.items.map(\.id) == ["a5", "a4", "a3", "a2", "a1", "a0"])
        #expect(model.status == .loaded)
        #expect(model.hasMore)
        // A list that is read again is asked for in the largest pages.
        #expect(try await asked(server) == ["- 40", "a3 40", "- 100", "a4 100", "a2 100"])
    }

    @Test("New files show as soon as they arrive, before the rest of a long list is read again")
    func newFilesFirst() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let first: Void = model.reload(using: api)
        await server.answer(0, page("a2", nextAfter: "a2"))
        await first
        async let more: Void = model.loadMore(using: api)
        await server.answer(1, page("a1"))
        await more

        async let again: Void = model.reload(using: api)
        await server.answer(2, page("a3", "a2", nextAfter: "a2"))
        await server.arrived(4)
        #expect(model.items.map(\.id) == ["a3", "a2", "a1"])
        // The oldest one was deleted meanwhile, which the last page tells.
        await server.answer(3, page())
        await again
        #expect(model.items.map(\.id) == ["a3", "a2"])
    }

    @Test("Files that don't join up with the list, such as another workspace's, wait until all is read")
    func strangersWait() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let first: Void = model.reload(using: api)
        await server.answer(0, page("a2", "a1"))
        await first

        async let again: Void = model.reload(using: api)
        await server.answer(1, page("b9", nextAfter: "b9"))
        await server.arrived(3)
        #expect(model.items.map(\.id) == ["a2", "a1"])
        await server.answer(2, page("b8"))
        await again
        #expect(model.items.map(\.id) == ["b9", "b8"])
    }

    @Test("Files have numbers only when every file of their brand is listed")
    func numbers() async {
        let server = StubServer(
            .json(page("a1")),
            .json(page("a3", nextAfter: "a3")), .json(page("a2", "a1")),
            .json(page("a2")), .json(page("a3", "a2", "a1"))
        )
        let api = server.api()
        let model = LibraryModel()
        // "In your brands" lists the chosen, liked and saved files only.
        await model.reload(using: api)
        #expect(!model.numbered)

        await model.show(.everythingMade, using: api)
        #expect(!model.numbered)
        await model.loadMore(using: api)
        #expect(model.numbered)

        await model.show(format: .some("png"), using: api)
        #expect(!model.numbered)
        await model.show(projectId: .some("p1"), format: .some(nil), using: api)
        #expect(model.numbered)
    }

    @Test("A page that is refused while a brand's files are read again leaves the filter alone")
    func laterPageRefused() async {
        // The server refuses to go on from a file that was deleted between two pages.
        let server = StubServer(
            .json(page("a2", nextAfter: "a2")), .json(page("a1")),
            .json(page("a3", nextAfter: "a3")), .refused(404, code: "not_found")
        )
        let api = server.api()
        let model = LibraryModel()
        await model.show(projectId: .some("p1"), using: api)
        await model.loadMore(using: api)
        await model.reload(using: api)
        #expect(model.projectId == "p1")
        #expect(model.items.map(\.id) == ["a2", "a1"])
        #expect(model.refreshFailed)
    }

    @Test("A brand that is gone from the workspace takes its filter with it")
    func filterByGoneBrand() async {
        let server = StubServer(
            .json(page("a1")), .refused(404, code: "not_found"), .json(page("a3", "a2")), .refused(404, code: "not_found")
        )
        let api = server.api()
        let model = LibraryModel()
        await model.show(projectId: .some("p1"), using: api)
        #expect(model.items.map(\.id) == ["a1"])

        await model.reload(using: api)
        #expect(model.projectId == nil)
        #expect(model.items.map(\.id) == ["a3", "a2"])
        #expect(!model.refreshFailed)

        // Without a filter the same answer is a failure like any other.
        await model.reload(using: api)
        #expect(model.refreshFailed)
    }

    @Test("Files made at the same moment are all read again, whichever of them ends a page")
    func readsAgainThroughOneMoment() throws {
        let items = try Fixture.libraryItems([
            Fixture.libraryItem(id: "b2", createdAt: "2026-12-01T10:00:00.12+00:00"),
            Fixture.libraryItem(id: "b1", createdAt: "2026-12-01T10:00:00.12+00:00"),
            Fixture.libraryItem(id: "z9", createdAt: "2026-12-01T10:00:00+00:00"),
        ])
        func cursor(_ item: LibraryItem) -> LibraryCursor {
            LibraryCursor(createdAt: item.asset.createdAt, assetId: item.id, tab: .inYourBrands, projectId: nil, format: nil)
        }
        #expect(!cursor(items[0]).reaches(items[1]))
        #expect(cursor(items[1]).reaches(items[1]))
        #expect(!cursor(items[1]).reaches(items[2]))
        #expect(cursor(items[2]).reaches(items[0]))
    }

    @Test("Files on screen stay when they can't be read again, and the Library says so until they can")
    func keepsFilesOnFailure() async {
        let server = StubServer(
            .json(page("a4", "a3", nextAfter: "a3")), .json(page("a2", nextAfter: "a2")),
            // The first half arrives, the second doesn't.
            .json(page("a5", "a4", nextAfter: "a4")), .noConnection,
            .refused(500),
            // Leaving while it is read again leaves the list as old as it was.
            .cancelled,
            .json(page("a5", "a4", nextAfter: "a4")), .json(page("a3", "a2"))
        )
        let api = server.api()
        let model = LibraryModel()
        await model.reload(using: api)
        await model.loadMore(using: api)
        for _ in 0..<3 {
            await model.reload(using: api)
            #expect(model.items.map(\.id) == ["a5", "a4", "a3", "a2"])
            #expect(model.status == .loaded)
            #expect(model.refreshFailed)
            #expect(model.hasMore)
        }
        await model.reload(using: api)
        #expect(model.items.map(\.id) == ["a5", "a4", "a3", "a2"])
        #expect(!model.refreshFailed)
    }

    @Test("Leaving while the list is read, or while its next page is, is no failure")
    func leaving() async {
        let server = StubServer(.cancelled, .json(page("a3", nextAfter: "a3")), .cancelled, .cancelled, .json(page("a2")))
        let api = server.api()
        let model = LibraryModel()
        await model.reload(using: api)
        #expect(model.status == .loading)

        await model.reload(using: api)
        await model.reload(using: api)
        #expect(model.items.map(\.id) == ["a3"])
        #expect(model.status == .loaded)
        #expect(!model.refreshFailed)

        await model.loadMore(using: api)
        #expect(!model.loadMoreFailed)
        await model.loadMore(using: api)
        #expect(model.items.map(\.id) == ["a3", "a2"])
    }

    @Test("An empty library goes on saying so while it is read again")
    func emptyAgain() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let first: Void = model.reload(using: api)
        await server.arrived(1)
        #expect(model.status == .loading)
        await server.answer(0, page())
        await first
        #expect(model.status == .loaded)

        async let again: Void = model.reload(using: api)
        await server.arrived(2)
        #expect(model.status == .loaded)
        await server.answer(1, page("a1"))
        await again
        #expect(model.items.map(\.id) == ["a1"])
    }

    @Test("Other filters start with nothing, not with the last filters' files or an empty library")
    func otherFilters() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let first: Void = model.reload(using: api)
        await server.answer(0, page("a1", nextAfter: "a1"))
        await first
        async let more: Void = model.loadMore(using: api)
        await server.arrived(2)

        async let other: Void = model.show(format: .some("png"), using: api)
        await server.arrived(3)
        #expect(model.items.isEmpty)
        #expect(model.status == .loading)
        // The page asked for with the last filters arrives late.
        await server.answer(1, page("a0"))
        await more
        #expect(model.items.isEmpty)
        await server.answer(2, page("p1"))
        await other
        #expect(model.items.map(\.id) == ["p1"])
    }

    @Test("The newest reading counts, whichever answer comes last")
    func newestReading() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let older: Void = model.reload(using: api)
        await server.arrived(1)
        async let newer: Void = model.reload(using: api)
        await server.answer(1, page("a2", "a1"))
        await newer
        await server.answer(0, page("a1"))
        await older
        #expect(model.items.map(\.id) == ["a2", "a1"])
    }

    @Test("A next page that arrives while the list is read again is part of what is read again")
    func pageDuringReading() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let first: Void = model.reload(using: api)
        await server.answer(0, page("a4", nextAfter: "a4"))
        await first

        async let more: Void = model.loadMore(using: api)
        await server.arrived(2)
        async let again: Void = model.reload(using: api)
        await server.arrived(3)
        await server.answer(1, page("a3", "a2"))
        await more
        #expect(model.items.map(\.id) == ["a4", "a3", "a2"])
        await server.answer(2, page("a5", "a4", nextAfter: "a4"))
        await server.answer(3, page("a3", "a2"))
        await again
        #expect(model.items.map(\.id) == ["a5", "a4", "a3", "a2"])
        #expect(!model.hasMore)
    }

    @Test("A next page asked for before the list was read again is left out, and can be asked for at once")
    func pageAfterReading() async {
        let server = HeldServer()
        let api = server.api()
        let model = LibraryModel()
        async let first: Void = model.reload(using: api)
        await server.answer(0, page("a3", nextAfter: "a3"))
        await first

        async let late: Void = model.loadMore(using: api)
        await server.arrived(2)
        async let again: Void = model.reload(using: api)
        await server.answer(2, page("a4", "a3", nextAfter: "a3"))
        await again
        #expect(!model.loadingMore)

        async let next: Void = model.loadMore(using: api)
        await server.arrived(4)
        await server.answer(1, page("a1"))
        await late
        #expect(model.items.map(\.id) == ["a4", "a3"])
        #expect(model.loadingMore)
        await server.answer(3, page("a2", "a1"))
        await next
        #expect(model.items.map(\.id) == ["a4", "a3", "a2", "a1"])
    }

    @Test("Reading again ends, however many new files the server has")
    func readingEnds() async {
        // Every page is new files only, so the one file listed before is never reached.
        let pages = (0..<10).map { StubServer.Reply.json(page("n\(9 - $0)", nextAfter: "n\(9 - $0)")) }
        let server = StubServer(replies: [.json(page("a1", nextAfter: "a1"))] + pages)
        let api = server.api()
        let model = LibraryModel()
        await model.reload(using: api)
        await model.reload(using: api)
        #expect(model.items.count == 10)
        #expect(model.items.first?.id == "n9")
        #expect(model.hasMore)
        let sent = await server.sent
        #expect(sent.count == 11)
    }
}
