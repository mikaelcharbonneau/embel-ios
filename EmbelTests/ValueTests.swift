import CryptoKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Embel

@Suite("Saved brand context")
struct JSONValueTests {
    @Test("Every kind of JSON value is read as what it is")
    func kinds() throws {
        let text = #"{"a": null, "b": true, "c": 1, "d": 1.5, "e": "x", "f": [1, "y", null], "g": {"h": false}}"#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value == .object([
            "a": .null, "b": .bool(true), "c": .int(1), "d": .double(1.5), "e": .string("x"),
            "f": .array([.int(1), .string("y"), .null]), "g": .object(["h": .bool(false)]),
        ]))
    }

    @Test("What is read is written back unchanged, so a rename loses nothing")
    func roundTrip() throws {
        // Two pound signs: the color "#112233" would end a string delimited by one.
        let text = ##"{"selectedName": "Kestrel", "palette": [{"hex": "#112233", "weight": 0.25}], "flags": {"vector": false, "count": 0}, "note": null, "empty": [], "nested": [[1, 2], []]}"##
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let again = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        #expect(again == value)
        #expect(value["selectedName"]?.string == "Kestrel")
        #expect(value["note"] == .null)
        #expect(value["missing"] == nil)
        #expect(value["flags"]?["count"] == .int(0))
        #expect(JSONValue.string("x")["anything"] == nil)
    }
}

@Suite("Times and names from the database")
struct DatabaseValueTests {
    private static func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
    }

    @Test("Timestamps are read as PostgREST writes them", arguments: [
        "2026-12-08T04:21:05+00:00",
        "2026-12-08T04:21:05Z",
        "2026-12-08T04:21:05.446582+00:00",
        "2026-12-08T04:21:05.4+00:00",
        "2026-12-07T23:21:05.446-05:00",
    ])
    func timestamp(_ text: String) throws {
        let date = try #require(Timestamps.date(from: text))
        let expected = try #require(Self.utc(2026, 12, 8, 4, 21, 5))
        #expect(abs(date.timeIntervalSince(expected)) < 1)
    }

    @Test("Text that isn't a time is no date, not a wrong one")
    func notATime() {
        #expect(Timestamps.date(from: "") == nil)
        #expect(Timestamps.date(from: "yesterday") == nil)
    }

    @Test("A time inside a request address has no plus sign")
    func filterValue() {
        #expect(Timestamps.filterValue("2026-12-08T04:21:05.446582+00:00") == "2026-12-08T04:21:05.446582Z")
        #expect(Timestamps.filterValue("2026-12-08T04:21:05Z") == "2026-12-08T04:21:05Z")
    }

    @Test("A brand shows the name given with Rename, else its chosen name; blank text is no name")
    func revisionDetail() {
        let renamed = RevisionDetail(displayName: " Harbor ", selectedName: "Kestrel", description: " A cafe. ")
        #expect(renamed.name == "Harbor")
        #expect(renamed.idea == "A cafe.")
        let chosen = RevisionDetail(displayName: "   ", selectedName: "Kestrel", description: nil)
        #expect(chosen.name == "Kestrel")
        #expect(chosen.idea == nil)
        let unnamed = RevisionDetail(displayName: nil, selectedName: "", description: "  ")
        #expect(unnamed.name == nil)
        #expect(unnamed.idea == nil)
    }

    @Test("The credit summary names the plan as the website does")
    func creditSummary() throws {
        let summary = try JSONDecoder().decode(CreditSummary.self, from: Data(#"{"planId": "studio", "balance": 480}"#.utf8))
        #expect(summary.planName == "Studio")
        #expect(summary.balance == 480)
    }
}

@Suite("Build configuration")
struct AppConfigurationTests {
    private func configuration(_ values: [String: String]) -> AppConfiguration? {
        AppConfiguration { values[$0] }
    }

    private let complete = [
        "EmbelSupabaseHost": " abcdefgh.supabase.co ", "EmbelSupabasePublishableKey": "sb_publishable_x",
        "EmbelWebHost": "www.embel.xyz", "EmbelAppleSignIn": "yes",
    ]

    @Test("A complete build knows where Embel is")
    func readsACompleteBuild() throws {
        let read = try #require(configuration(complete))
        #expect(read.supabaseURL.absoluteString == "https://abcdefgh.supabase.co")
        #expect(read.webURL.absoluteString == "https://www.embel.xyz")
        #expect(read.publishableKey == "sb_publishable_x")
        #expect(read.appleSignIn)
    }

    @Test("A build without its values, or with the example's, says it is not connected", arguments: [
        ["EmbelSupabaseHost": ""],
        ["EmbelSupabasePublishableKey": " "],
        ["EmbelWebHost": ""],
        ["EmbelSupabaseHost": "your-project-ref.supabase.co"],
        ["EmbelSupabaseHost": "https://abcdefgh.supabase.co"],
        ["EmbelWebHost": "www.embel.xyz/app"],
    ])
    func incomplete(_ change: [String: String]) {
        #expect(configuration(complete.merging(change) { _, new in new }) == nil)
    }

    @Test("Sign in with Apple is offered only when the build says so")
    func appleSignIn() {
        #expect(configuration(complete.merging(["EmbelAppleSignIn": ""]) { _, new in new })?.appleSignIn == false)
    }

    @Test("The sign-in services are the ones switched on; an answer that can't be read offers none")
    func providers() {
        let settings = Data(#"{"external": {"google": true, "apple": false, "email": true}, "disable_signup": false}"#.utf8)
        #expect(EmbelBackend.providers(inSettings: settings) == ["google", "email"])
        #expect(EmbelBackend.providers(inSettings: Data("<html>".utf8)).isEmpty)
    }
}

@Suite("Attached pictures")
struct AttachmentTests {
    private func entry() throws -> LibraryEntry {
        let item = try #require(try Fixture.libraryItems([Fixture.libraryItem(id: "a1")]).first)
        return LibraryEntry(item: item, name: "Logo concept 3", brandName: "Kestrel", section: .logoConcepts)
    }

    /// A small black PNG, drawn without UIKit so the test also runs on Mac.
    private func png(side: Int = 8) -> Data {
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    @Test("Files are named for people, without characters a file name can't hold")
    func fileName() {
        #expect(AttachedPicture.fileName(brand: "Kestrel", name: "Logo concept 3", mimeType: "image/png") == "Kestrel Logo concept 3.png")
        #expect(AttachedPicture.fileName(brand: "A/B: C", name: "Banner", mimeType: "image/jpeg") == "A B C Banner.jpg")
        #expect(AttachedPicture.fileName(brand: "  ", name: "", mimeType: "image/png") == "Library image.png")
    }

    @Test("Two pictures in one box never share a name")
    func uniqueName() {
        #expect(AttachedPicture.uniqueName("a.png", taken: []) == "a.png")
        #expect(AttachedPicture.uniqueName("a.png", taken: ["a.png"]) == "a 2.png")
        #expect(AttachedPicture.uniqueName("a.png", taken: ["a.png", "a 2.png"]) == "a 3.png")
    }

    @Test("A brand holds five files in all")
    func room() {
        #expect(AttachmentLimits.room(alreadyHeld: 0) == 5)
        #expect(AttachmentLimits.room(alreadyHeld: 4) == 1)
        #expect(AttachmentLimits.room(alreadyHeld: 9) == 0)
    }

    @Test("A PNG within the limit is passed on untouched, with its hash")
    func passesThrough() throws {
        let data = png()
        let picture = try AttachedPicture.make(from: entry(), data: data, mimeType: "image/png", taken: ["Kestrel Logo concept 3.png"])
        #expect(picture.data == data)
        #expect(picture.mimeType == "image/png")
        #expect(picture.name == "Kestrel Logo concept 3 2.png")
        #expect(picture.assetId == "a1")
        #expect(picture.contentHash == SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
    }

    @Test("A picture in a format the upload doesn't take is redrawn as PNG")
    func redrawn() throws {
        let picture = try AttachedPicture.make(from: entry(), data: png(), mimeType: "image/webp")
        #expect(picture.mimeType == "image/png")
        #expect(picture.name.hasSuffix(".png"))
        #expect(Pictures.size(of: picture.data) != nil)
        #expect(picture.contentHash == SHA256.hash(data: picture.data).map { String(format: "%02x", $0) }.joined())
    }

    @Test("Bytes that are no picture are refused, not uploaded")
    func notAPicture() throws {
        #expect(throws: AttachmentError.self) {
            _ = try AttachedPicture.make(from: entry(), data: Data("not a picture".utf8), mimeType: "image/webp")
        }
        #expect(throws: AttachmentError.self) {
            _ = try AttachedPicture.make(from: entry(), data: Data(), mimeType: "image/png")
        }
    }
}

@Suite("Custom styles")
struct CustomStyleTests {
    private func json(_ value: some Encodable) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    @Test("An autosave always says which revision it saw, and sends only what changed")
    func changes() throws {
        var changes = StyleChanges()
        #expect(changes.isEmpty)
        let nothing = try json(changes)
        #expect(nothing == .object(["expectedRevision": .null]))

        changes.expectedRevision = 7
        changes.style = StyleChanges.Fields(name: "Quiet Hours")
        changes.upsertItems = []
        changes.removeItemIds = ["i1"]
        #expect(!changes.isEmpty)
        let sent = try json(changes)
        #expect(sent == .object([
            "expectedRevision": .int(7), "style": .object(["name": .string("Quiet Hours")]),
            "removeItemIds": .array([.string("i1")]),
        ]))
    }

    @Test("A moved picture sends its place and nothing else")
    func movedItem() throws {
        var changes = StyleChanges(expectedRevision: 2)
        changes.upsertItems = [StyleChanges.Item(id: "i1", x: 10, y: -20)]
        let sent = try json(changes)
        #expect(sent == .object([
            "expectedRevision": .int(2),
            "upsertItems": .array([.object(["id": .string("i1"), "x": .int(10), "y": .int(-20)])]),
        ]))
    }

    @Test("A palette colour without a name still sends the key")
    func paletteColour() throws {
        let sent = try json(StylePaletteColour(hex: "#112233", name: nil))
        #expect(sent == .object(["hex": .string("#112233"), "name": .null]))
    }

    @Test("Pressing a rule's label goes round MUST, SHOULD, NEVER")
    func levels() {
        #expect(StyleRuleLevel.must.next == .should)
        #expect(StyleRuleLevel.should.next == .never)
        #expect(StyleRuleLevel.never.next == .must)
        #expect(StyleRuleLevel.never.label == "NEVER")
    }

    @Test("Links to Unsplash carry its referral parameters once")
    func unsplashLinks() throws {
        let url = try #require(URL(string: "https://unsplash.com/photos/abc?utm_source=other&ref=1"))
        let items = URLComponents(url: StockPhoto.withUtm(url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.filter { $0.name == "utm_source" }.map(\.value) == ["embel"])
        #expect(items.filter { $0.name == "utm_medium" }.map(\.value) == ["referral"])
        #expect(items.contains { $0.name == "ref" && $0.value == "1" })
    }

    @Test("A photo without a description is credited to its photographer")
    func photoLabel() throws {
        func photo(alt: String) throws -> StockPhoto {
            let text = """
            {"id": "ph1", "imageUrl": "https://images.unsplash.com/a", "thumbUrl": "https://images.unsplash.com/t",
             "width": 4000, "height": 3000, "colour": null, "alt": \(alt), "photographerName": "Ada Lin",
             "photographerUrl": "https://unsplash.com/@ada", "photoUrl": "https://unsplash.com/photos/ph1", "token": "signed"}
            """
            return try JSONDecoder().decode(StockPhoto.self, from: Data(text.utf8))
        }
        let described = try photo(alt: #""a quiet harbour""#)
        #expect(described.label == "A quiet harbour")
        let blank = try photo(alt: #""  ""#)
        #expect(blank.label == "Photo by Ada Lin")
        let undescribed = try photo(alt: "null")
        #expect(undescribed.label == "Photo by Ada Lin")
    }
}

@Suite("App Attest")
struct AppAttestTests {
    @Test("What the app signs is exactly what the server rebuilds: method, path and the body's hash")
    func clientData() {
        let body = Data(#"{"kind":"strategy.competitors"}"#.utf8)
        let hash = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        let signed = AppAttestor.clientData(method: "post", path: "/api/projects/p1/generations", body: body)
        #expect(String(decoding: signed, as: UTF8.self) == "embel-app-attest-v1\nPOST\n/api/projects/p1/generations\n\(hash)")
    }

    @Test("A request without a body signs the hash of nothing")
    func emptyBody() {
        let signed = AppAttestor.clientData(method: "GET", path: "/api/x", body: Data())
        #expect(String(decoding: signed, as: UTF8.self).hasSuffix("\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"))
    }
}
