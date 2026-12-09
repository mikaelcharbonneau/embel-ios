import Foundation

/// A brand (a "project" in the database and on the web app's Projects page).
struct Brand: Identifiable, Hashable {
    let id: String
    /// The name people see: the name given with Rename, else the chosen brand name, else the
    /// saved project title. The same rule as the web app's project list.
    var name: String
    /// What the person said they are building (the saved brief), so unnamed brands can be told
    /// apart. `nil` when it could not be read.
    var idea: String?
    let createdAt: Date?
    /// Where this brand sits in the list, for reading the page after it.
    let cursor: BrandCursor
    /// The saved revision and lifecycle version the list read, which tie a delete to exactly this brand.
    var revision: Int = 1
    var lifecycleVersion: Int = 0
}

/// The position of a brand in the newest-first list: the stored `created_at` text and the id.
struct BrandCursor: Hashable {
    let createdAt: String
    let id: String
}

struct BrandPage {
    let brands: [Brand]
    /// `nil` when there are no more brands to read.
    let next: BrandCursor?
}

/// A workspace the signed-in person belongs to (`public.list_my_workspaces`).
struct Workspace: Identifiable, Hashable, Decodable {
    let id: String
    let name: String
    let role: String
}

/// What a workspace has left to spend this month.
struct CreditSummary: Decodable, Hashable {
    let planId: String
    let balance: Int

    /// The plan's name as the web app shows it.
    var planName: String { planId.prefix(1).uppercased() + planId.dropFirst() }
}

enum Timestamps {
    /// Reads a Postgres `timestamptz` as PostgREST writes it, with or without fractional seconds.
    static func date(from text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let whole = ISO8601DateFormatter()
        whole.formatOptions = [.withInternetDateTime]
        return whole.date(from: text)
    }

    /// The same instant written so it is safe inside a request address: a "+" there is read as a
    /// space, so "+00:00" becomes "Z". PostgREST answers in UTC.
    static func filterValue(_ text: String) -> String {
        text.hasSuffix("+00:00") ? String(text.dropLast(6)) + "Z" : text
    }
}
