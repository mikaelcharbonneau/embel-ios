import Foundation

// Renaming, deleting and restoring brands, the way the web app's Projects page does it
// (`project-rename-dialog.tsx`, `project-deletion-client.ts` in the web app's repository).

/// Where a brand is in its life: in use, or in Deleted projects. A deletion first stops the
/// brand's AI work (`stopping`, `awaiting_resolution`), but the brand counts as deleted at once.
enum DeletionState: String, Decodable, Sendable {
    case active
    case stopping
    case awaitingResolution = "awaiting_resolution"
    case deleted
}

/// What the server says about a brand's deletion (`/api/projects/{id}/deletion`). The revision and
/// the lifecycle version tie a change to exactly the brand the person saw.
struct ProjectLifecycle: Decodable, Sendable, Equatable {
    let id: String
    let ownerId: String
    let title: String
    let currentRevision: Int
    let lifecycleVersion: Int
    let deletionState: DeletionState
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, title
        case ownerId = "owner_id"
        case currentRevision = "current_revision"
        case lifecycleVersion = "lifecycle_version"
        case deletionState = "deletion_state"
        case createdAt = "created_at"
    }
}

/// A brand in Deleted projects.
struct DeletedProject: Identifiable, Hashable, Sendable {
    let id: String
    /// The name its card showed before it was deleted (the same rule as the active list).
    let name: String
    let revision: Int
    let lifecycleVersion: Int
    let state: DeletionState
    let createdAt: Date?
    let cursor: BrandCursor
}

struct DeletedProjectPage: Sendable {
    let projects: [DeletedProject]
    let next: BrandCursor?
}

/// Any JSON value, read and written back unchanged. A rename saves the brand's whole saved
/// context with one field changed, so everything the app doesn't know about must survive.
enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        // Each `try?` asks "is it this kind of value?"; one that is none of them fails on the last line.
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try container.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let fields) = self { return fields[key] }
        return nil
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

/// A brand's latest saved state, as a rename needs it.
struct SavedProject: Decodable, Sendable {
    let id: String
    let ownerId: String
    let currentRevision: Int
    let context: JSONValue

    enum CodingKeys: String, CodingKey {
        case id, context
        case ownerId = "owner_id"
        case currentRevision = "current_revision"
    }

    /// The name given with Rename, if any.
    var displayName: String? { context["displayName"]?.string }
}

/// Why a rename, delete or restore didn't go through, and what the person can do about it.
struct ProjectChangeFailure: Error, Equatable, Identifiable {
    enum Recovery: Equatable {
        /// Nothing was changed: the same request can be sent again safely.
        case retry
        /// The brand changed elsewhere: the list must be read again first.
        case refresh
        /// The answer was lost: the brand must be checked before anything else.
        case checkStatus
        /// Nothing to do here (signed out).
        case none
    }

    let message: String
    let recovery: Recovery
    var id: String { message }
}

// Request and answer bodies.

struct ProjectRenameBody: Encodable {
    let expectedRevision: Int
    let context: JSONValue
}

struct ProjectDeletionBody: Encodable {
    let expectedRevision: Int
    let expectedLifecycleVersion: Int
    /// Sent with a deletion only: it also asks the server to stop the brand's AI work.
    let stopActiveWork: Bool?
}

struct ProjectAnswer: Decodable { let project: SavedProject }
struct ProjectLifecycleAnswer: Decodable { let project: ProjectLifecycle }

struct ProjectRevisionAnswer: Decodable {
    struct Revision: Decodable {
        let projectId: String
        let ownerId: String
        let revision: Int
        let context: JSONValue

        enum CodingKeys: String, CodingKey {
            case revision, context
            case projectId = "project_id"
            case ownerId = "owner_id"
        }
    }

    let revision: Revision
}

struct ProjectPageAnswer: Decodable {
    struct Cursor: Decodable {
        let createdAt: String
        let id: String
    }

    let ownerId: String
    let items: [ProjectLifecycle]
    let nextCursor: Cursor?
}
