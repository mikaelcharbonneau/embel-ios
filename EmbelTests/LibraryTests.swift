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
}
