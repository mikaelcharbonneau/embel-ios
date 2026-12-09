import Foundation

/// Custom styles: a moodboard of pictures that Embel reads into a rule sheet (Logo, Type, Colour,
/// Layout, Imagery, each rule MUST, SHOULD or NEVER), a palette and one style prompt. The shapes
/// match `src/domain/custom-styles.ts` and `src/domain/custom-style-saving.ts` in the web app, and
/// the requests are the routes its Styles page uses (docs/custom-styles.md there), so a style made
/// in the app shows on the website and the other way round.
enum StyleLimits {
    static let minImagesToBuild = 3
    static let maxImages = 30
    static let nameMaxLength = 60
    static let noteMaxLength = 500
    static let ruleMaxLength = 200
    static let rulesPerHeadingMax = 8
    static let uploadMaxBytes = 10_485_760
    /// The board's coordinates and sizes, as the server accepts them.
    static let coordinateRange = -10_000...10_000
    static let widthRange = 48...2_000
}

enum StyleRuleHeading: String, Codable, CaseIterable, Hashable {
    case logo, type, colour, layout, imagery

    var title: String {
        switch self {
        case .logo: "Logo"
        case .type: "Type"
        case .colour: "Colour"
        case .layout: "Layout"
        case .imagery: "Imagery"
        }
    }
}

/// MUST = what makes the style; SHOULD = typical, can be dropped; NEVER = what breaks it.
enum StyleRuleLevel: String, Codable, Hashable {
    case must, should, never

    var label: String { rawValue.uppercased() }

    /// The next level when the label is pressed.
    var next: StyleRuleLevel {
        switch self {
        case .must: .should
        case .should: .never
        case .never: .must
        }
    }
}

struct StyleRule: Codable, Hashable, Identifiable {
    let id: String
    var heading: StyleRuleHeading
    var level: StyleRuleLevel
    var text: String
    /// True when the rule was guessed, such as a Logo rule read from photos with no logo in them.
    var inferred: Bool
}

struct StylePaletteColour: Codable, Hashable {
    let hex: String
    let name: String?

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hex, forKey: .hex)
        // The server wants the key even when there is no name.
        try container.encode(name, forKey: .name)
    }
}

enum StyleStatus: String, Codable, Hashable { case draft, saved }

/// One card on the Styles page.
struct CustomStyleSummary: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let description: String?
    let status: StyleStatus
    let palette: [StylePaletteColour]
    /// An Unsplash address, or the private same-origin route of a stored picture.
    let coverUrl: String?
    let updatedAt: String
}

struct CustomStyle: Decodable, Hashable {
    let id: String
    let name: String
    let description: String?
    let status: StyleStatus
    let palette: [StylePaletteColour]
    let rules: [StyleRule]
    let stylePrompt: String?
    let boardNote: String?
    let coverItemId: String?
    let revision: Int
}

/// One Unsplash photo from a search. The token is signed by Embel's server; adding a photo to a
/// board needs it, so a board can't be given an arbitrary address.
struct StockPhoto: Decodable, Hashable, Identifiable {
    let id: String
    let imageUrl: URL
    let thumbUrl: URL
    let width: Int
    let height: Int
    let colour: String?
    let alt: String?
    let photographerName: String
    let photographerUrl: URL
    let photoUrl: URL
    let token: String?

    /// What the photo shows, or who took it when Unsplash has no description.
    var label: String {
        let text = alt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let first = text.first else { return "Photo by \(photographerName)" }
        return first.uppercased() + text.dropFirst()
    }

    /// Unsplash asks for its referral parameters on every link back to it.
    static func withUtm(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = (components.queryItems ?? []).filter { $0.name != "utm_source" && $0.name != "utm_medium" }
        items.append(URLQueryItem(name: "utm_source", value: "embel"))
        items.append(URLQueryItem(name: "utm_medium", value: "referral"))
        components.queryItems = items
        return components.url ?? url
    }

    static let unsplashHome = withUtm(URL(string: "https://unsplash.com/")!)
}

struct StockSearchResult: Decodable {
    let photos: [StockPhoto]
    let page: Int
    let totalPages: Int
}

/// A picture on a board, as the server sends it.
struct StyleBoardItem: Decodable, Hashable, Identifiable {
    struct Source: Decodable, Hashable {
        /// "stock" (an Unsplash photo, not copied) or "file" (a stored Library picture or upload).
        let kind: String
        let photo: StockPhoto?
        let origin: String?
        let name: String?
        let width: Int?
        let height: Int?
    }

    let id: String
    let source: Source
    var x: Int
    var y: Int
    var w: Int
    var z: Int
    var note: String?
    let addedAt: String
    /// The Unsplash address, or the private route of a stored picture (read with the person's login).
    let previewUrl: String?

    var pictureWidth: Int { source.photo?.width ?? source.width ?? 1 }
    var pictureHeight: Int { source.photo?.height ?? source.height ?? 1 }
    var aspect: CGFloat { CGFloat(max(1, pictureHeight)) / CGFloat(max(1, pictureWidth)) }

    var label: String {
        if let photo = source.photo { return photo.label }
        return source.name ?? "Picture"
    }
}

/// A style with its board, as the Create a custom style screen opens it.
struct CustomStyleDetail: Decodable {
    let style: CustomStyle
    let board: [StyleBoardItem]
}

/// What one autosave changes. Fields left nil are not sent and stay as they are.
struct StyleChanges: Encodable {
    struct Fields: Encodable {
        var name: String?
        var status: StyleStatus?
        var palette: [StylePaletteColour]?
        var rules: [StyleRule]?
        /// Empty text clears it, as null does.
        var stylePrompt: String?
        var boardNote: String?
    }

    struct Item: Encodable {
        let id: String
        var x: Int?
        var y: Int?
        var w: Int?
        var z: Int?
        /// Empty text clears the note.
        var note: String?
    }

    /// The revision the screen last saw; nil saves over whatever is there (a rename from the card).
    var expectedRevision: Int?
    var style: Fields?
    var upsertItems: [Item]?
    var removeItemIds: [String]?

    var isEmpty: Bool { style == nil && (upsertItems ?? []).isEmpty && (removeItemIds ?? []).isEmpty }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // Always present: null means "no check".
        try container.encode(expectedRevision, forKey: .expectedRevision)
        try container.encodeIfPresent(style, forKey: .style)
        if let upsertItems, !upsertItems.isEmpty { try container.encode(upsertItems, forKey: .upsertItems) }
        if let removeItemIds, !removeItemIds.isEmpty { try container.encode(removeItemIds, forKey: .removeItemIds) }
    }

    private enum CodingKeys: String, CodingKey { case expectedRevision, style, upsertItems, removeItemIds }
}

/// Where a new picture lands on the board, in board points.
struct StylePlacement: Hashable {
    var x: Int
    var y: Int
    var w: Int
    var z: Int
}

// MARK: Requests

extension EmbelWebAPI {
    /// The workspace's styles, most recently changed first.
    func styles() async throws -> [CustomStyleSummary] {
        let answer: StylesAnswer = try await send("GET", "/api/styles", body: Optional<Empty>.none)
        return answer.styles
    }

    func style(id: String) async throws -> CustomStyleDetail {
        try await send("GET", "/api/styles/\(id.lowercased())", body: Optional<Empty>.none)
    }

    /// Starts a draft with an id made here; the same id again returns the same style.
    func createStyle(id: String) async throws -> CustomStyleDetail {
        try await send("POST", "/api/styles", body: IdBody(id: id))
    }

    /// One autosave. 409 `style_changed` when the style changed since `expectedRevision`.
    func saveStyle(id: String, changes: StyleChanges) async throws -> CustomStyleDetail {
        try await send("PATCH", "/api/styles/\(id.lowercased())", body: changes)
    }

    func deleteStyle(id: String) async throws {
        let _: DeletedAnswer = try await send("DELETE", "/api/styles/\(id.lowercased())", body: Optional<Empty>.none)
    }

    func duplicateStyle(id: String, copyId: String) async throws -> CustomStyleDetail {
        try await send("POST", "/api/styles/\(id.lowercased())/duplicate", body: IdBody(id: copyId))
    }

    func addStockItem(styleId: String, itemId: String, at place: StylePlacement, token: String) async throws -> CustomStyleDetail {
        let body = StockItemBody(id: itemId, x: place.x, y: place.y, w: place.w, z: place.z, token: token)
        return try await send("POST", "/api/styles/\(styleId.lowercased())/items/stock", body: body)
    }

    func addLibraryItem(styleId: String, itemId: String, at place: StylePlacement, assetVersionId: String) async throws -> CustomStyleDetail {
        let body = LibraryItemBody(
            id: itemId, x: place.x, y: place.y, w: place.w, z: place.z, assetVersionId: assetVersionId.lowercased()
        )
        return try await send("POST", "/api/styles/\(styleId.lowercased())/items/library", body: body)
    }

    /// Adds a picture from the device: PNG, JPEG or WebP, at most 10 MB.
    func addUploadItem(
        styleId: String, itemId: String, at place: StylePlacement, data: Data, mimeType: String, name: String
    ) async throws -> CustomStyleDetail {
        var components = URLComponents()
        components.path = "/api/styles/\(styleId.lowercased())/items/upload"
        components.queryItems = [
            URLQueryItem(name: "id", value: itemId),
            URLQueryItem(name: "x", value: String(place.x)),
            URLQueryItem(name: "y", value: String(place.y)),
            URLQueryItem(name: "w", value: String(place.w)),
            URLQueryItem(name: "z", value: String(place.z)),
        ]
        let encodedName = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "Picture"
        return try await sendBytes(
            "POST", components.string ?? components.path, data: data, contentType: mimeType,
            headers: ["X-Embel-File-Name": encodedName]
        )
    }

    /// Unsplash search through Embel's route, which keeps the access key on the server.
    func searchStock(query: String, orientation: String?, color: String?) async throws -> StockSearchResult {
        var items = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "perPage", value: "30")]
        if let orientation { items.append(URLQueryItem(name: "orientation", value: orientation)) }
        if let color { items.append(URLQueryItem(name: "color", value: color)) }
        var components = URLComponents()
        components.queryItems = items
        return try await send("GET", "/api/stock/unsplash?\(components.percentEncodedQuery ?? "")", body: Optional<Empty>.none)
    }

    /// A stored board picture, from its private route (`/api/styles/{id}/items/{item}/image`).
    func styleImage(path: String) async throws -> Data {
        try await bytes(path, accept: "image/webp")
    }
}

private struct StylesAnswer: Decodable { let styles: [CustomStyleSummary] }
private struct DeletedAnswer: Decodable { let deleted: Bool }
private struct IdBody: Encodable { let id: String }

private struct StockItemBody: Encodable {
    let id: String
    let x: Int
    let y: Int
    let w: Int
    let z: Int
    let token: String
}

private struct LibraryItemBody: Encodable {
    let id: String
    let x: Int
    let y: Int
    let w: Int
    let z: Int
    let assetVersionId: String
}
