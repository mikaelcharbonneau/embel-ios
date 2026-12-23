import Foundation

/// One page of the Library as the web app's `GET /api/assets` returns it (`assetLibraryPageSchema`).
/// Only what the app shows is read; the rest of each record is left alone.
struct LibraryPage: Decodable {
    let items: [LibraryItem]
    let nextCursor: LibraryCursor?
}

/// The Library's two views, as the web app names them.
enum LibraryTab: String, Codable, CaseIterable, Hashable {
    /// Files chosen, liked or saved.
    case inYourBrands = "my_selection"
    /// Every file Embel has made.
    case everythingMade = "all_generations"

    var title: String {
        switch self {
        case .inYourBrands: "In your brands"
        case .everythingMade: "Everything made"
        }
    }
}

/// Where the next page starts. It is sent back exactly as it came, nulls included, because the
/// server checks it against the filters it was made for.
struct LibraryCursor: Codable, Hashable {
    let createdAt: String
    let assetId: String
    let tab: LibraryTab
    let projectId: String?
    let format: String?

    enum CodingKeys: String, CodingKey { case createdAt, assetId, tab, projectId, format }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(assetId, forKey: .assetId)
        try container.encode(tab, forKey: .tab)
        // `encode`, not `encodeIfPresent`: an absent filter is written as null.
        try container.encode(projectId, forKey: .projectId)
        try container.encode(format, forKey: .format)
    }

    /// Whether the list, newest first, holds this file by the time it gets here. A cursor carries the
    /// date and id of the last file before it, and files made together share a date. The server writes
    /// every date in UTC, so they compare as they are.
    func reaches(_ item: LibraryItem) -> Bool {
        (createdAt, assetId.lowercased()) <= (item.asset.createdAt, item.asset.id.lowercased())
    }
}

/// A file in the Library with the brand it belongs to and the version to show.
struct LibraryItem: Decodable, Hashable, Identifiable {
    let asset: Asset
    let project: Project
    /// The chosen version, or the newest one; `nil` when the file has no version to show.
    let displayedVersion: AssetVersion?

    var id: String { asset.id }

    struct Asset: Decodable, Hashable {
        let id: String
        let kind: String
        let createdAt: String
        let liked: Bool
        let saved: Bool
        let usage: Usage

        struct Usage: Decodable, Hashable {
            let active: Bool
            let legacy: Bool
        }

        /// In use in its brand, as the web app's "Chosen" mark.
        var chosen: Bool { usage.active || usage.legacy }
    }

    struct Project: Decodable, Hashable {
        let id: String
        let title: String
    }
}

/// One stored version of a file. The hash is the file's SHA-256, checked after every read.
struct AssetVersion: Decodable, Hashable {
    let versionId: String
    let contentHash: String
    let createdAt: String
    let mimeType: String
    let format: String
    let fileState: String

    private static let raster: Set<String> = ["image/png", "image/jpeg", "image/webp"]

    private var mimeBase: String {
        (mimeType.split(separator: ";").first.map(String.init) ?? mimeType)
            .trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// The file exists to be read (`canReadAssetFile` in the web app).
    var canRead: Bool { fileState == "unverified" || fileState == "verified" }
    /// The file is a picture the app can draw (`canPreviewAsset`).
    var canPreview: Bool { canRead && Self.raster.contains(mimeBase) }
    /// What to ask the server for when reading the picture.
    var previewMime: String { mimeBase }

    var fileExtension: String {
        switch format {
        case "jpeg": "jpg"
        case "other": "bin"
        default: format
        }
    }

    var formatName: String { format == "other" ? "Other file" : format.uppercased() }
}

/// The signed address of a file to download, valid for a minute (`/api/assets/{id}/download`).
struct AssetDownload: Decodable {
    let url: URL
    let versionId: String
    let contentHash: String
}

/// How the Library names and groups files, the same rules as the web app's `asset-labels.ts`.
enum LibraryLabels {
    private static let labels = [
        "logo": "Logo", "logo_concept": "Logo concept", "logo_variant": "Logo variation",
        "logo_vector": "Vector logo", "logo_export": "Logo files", "logo_direction": "Direction board",
        "logo_identity_system": "Direction board", "identity": "Brand board", "identity_system": "Brand board",
        "brand_board": "Brand board", "palette": "Color palette", "typography": "Typography",
        "graphics": "Brand graphics", "social": "Social image", "social_image": "Social image",
        "social_profile": "Social profile image", "post_template": "Post template", "banner": "Banner",
    ]

    /// A plain name for a stored kind: "logo_identity_system" reads "Direction board".
    static func title(kind: String) -> String {
        let value = kind.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = value.lowercased()
        if let label = labels[key] { return label }
        // Older records may already hold a written title, such as "Primary mark".
        let identifier = !value.isEmpty && value.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_" || $0 == "-") }
        guard identifier else { return value.isEmpty ? "Saved file" : value }
        // Unknown identifiers still read as words: "logo_mockup" becomes "Logo mockup".
        let words = key.split(whereSeparator: { $0 == "_" || $0 == "-" }).joined(separator: " ")
        return words.isEmpty ? "Saved file" : words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The Library's sections inside a brand, in the order of the journey.
    enum Section: Int, CaseIterable {
        case logoConcepts, directionBoards, brandImages, logoFiles, other

        var title: String {
            switch self {
            case .logoConcepts: "Logo concepts"
            case .directionBoards: "Direction boards"
            case .brandImages: "Brand images"
            case .logoFiles: "Logo files"
            case .other: "Other files"
            }
        }

        /// Where in the journey this kind of file was made.
        var step: String? {
            switch self {
            case .logoConcepts, .logoFiles: "Identity · Logo"
            case .directionBoards: "Identity · Creative direction"
            case .brandImages: "Assets · Brand images"
            case .other: nil
            }
        }
    }

    static func section(kind: String) -> Section {
        switch title(kind: kind) {
        case "Logo concept", "Logo": .logoConcepts
        case "Direction board": .directionBoards
        case "Brand board", "Social image", "Social profile image", "Post template", "Banner": .brandImages
        case "Logo variation", "Vector logo", "Logo files": .logoFiles
        default: .other
        }
    }
}

/// A file as the Library shows it: its record, its name and where it sits.
struct LibraryEntry: Identifiable, Hashable {
    let item: LibraryItem
    var name: String
    let brandName: String
    let section: LibraryLabels.Section

    var id: String { item.id }
}

/// A brand's files, in the journey's sections.
struct LibraryBrand: Identifiable {
    let id: String
    let name: String
    let sections: [(section: LibraryLabels.Section, entries: [LibraryEntry])]

    /// Groups loaded rows by brand, keeping the list's own order (newest first). `numbered` names
    /// each file by its place among that brand's files of the same kind, oldest first ("Logo
    /// concept 3"); pass it only when every file is loaded, so the number is the real one.
    static func group(_ items: [LibraryItem], numbered: Bool, names: [String: String]) -> [LibraryBrand] {
        var order: [String] = []
        var byBrand: [String: [LibraryEntry]] = [:]
        for item in items {
            let key = item.project.id
            if byBrand[key] == nil { order.append(key) }
            byBrand[key, default: []].append(LibraryEntry(
                item: item,
                name: LibraryLabels.title(kind: item.asset.kind),
                brandName: names[key.lowercased()] ?? item.project.title,
                section: LibraryLabels.section(kind: item.asset.kind)
            ))
        }
        return order.map { key in
            var entries = byBrand[key] ?? []
            if numbered {
                for (name, group) in Dictionary(grouping: entries.indices, by: { entries[$0].name }) {
                    guard group.count > 1 || ["Logo concept", "Direction board"].contains(name) else { continue }
                    let oldestFirst = group.sorted { entries[$0].item.asset.createdAt < entries[$1].item.asset.createdAt }
                    for (place, index) in oldestFirst.enumerated() { entries[index].name = "\(name) \(place + 1)" }
                }
            }
            let sections = LibraryLabels.Section.allCases
                .map { section in (section: section, entries: entries.filter { $0.section == section }) }
                .filter { !$0.entries.isEmpty }
            return LibraryBrand(id: key, name: entries.first?.brandName ?? "", sections: sections)
        }
    }
}
