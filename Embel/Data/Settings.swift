import Foundation

/// Settings and workspaces: the shapes and routes the web app's Settings page uses
/// (`src/domain/account-profile.ts`, `workspaces.ts`, `workspace-members.ts`, `workspace-transfer.ts`,
/// `billing.ts`, `recorded-usage.ts`), so the two show the same thing.

// MARK: Profile

struct AccountProfile: Decodable, Hashable {
    struct Values: Codable, Hashable {
        var fullName: String
        var timeZone: String
        var dateFormat: String
    }

    let email: String?
    let revision: Int
    let values: Values

    /// The time zones the profile offers, as on the web.
    static let timeZones = [
        "America/Toronto", "America/Vancouver", "America/New_York", "America/Chicago", "America/Denver",
        "America/Los_Angeles", "America/Sao_Paulo", "Europe/London", "Europe/Paris", "Europe/Berlin",
        "Africa/Johannesburg", "Asia/Dubai", "Asia/Kolkata", "Asia/Singapore", "Asia/Tokyo", "Australia/Sydney",
        "Pacific/Auckland", "UTC",
    ]
}

// MARK: Workspaces

struct WorkspaceSummary: Decodable, Hashable, Identifiable {
    let id: String
    let name: String
    let role: String
    /// The person's first workspace: it receives the Free plan's monthly credits and can only be
    /// deleted together with the account.
    let first: Bool
    let memberCount: Int

    var isOwner: Bool { role == "owner" }
}

struct WorkspaceList: Decodable {
    let workspaceId: String
    let workspaces: [WorkspaceSummary]

    var current: WorkspaceSummary? { workspaces.first { $0.id.lowercased() == workspaceId.lowercased() } }
}

struct WorkspaceMember: Decodable, Hashable, Identifiable {
    let userId: String
    let name: String?
    let email: String?
    let role: String
    let joinedAt: String

    var id: String { userId }
    var label: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? (email ?? "A member") : trimmed
    }
}

struct EmailInvitation: Decodable, Hashable, Identifiable {
    let id: String
    let email: String
    let createdAt: String
    let expiresAt: String
    let expired: Bool
}

struct InviteLink: Decodable, Hashable {
    let id: String
    let createdAt: String
    let expiresAt: String
    let expired: Bool
}

struct WorkspaceMembers: Decodable {
    struct Info: Decodable { let id: String; let name: String; let role: String }
    struct Plan: Decodable { let id: String; let name: String }
    struct Seats: Decodable { let members: Int; let pending: Int; let limit: Int }

    let workspace: Info
    let plan: Plan
    let seats: Seats
    let members: [WorkspaceMember]
    /// Only the owner sees pending invitations and the link.
    let invitations: [EmailInvitation]?
    let link: InviteLink?
}

struct InviteByEmailAnswer: Decodable {
    let invitation: EmailInvitation
    /// "sent", "unavailable" (no email service: share `url` by hand) or "failed".
    let delivery: String
    let url: URL?
}

struct InviteLinkAnswer: Decodable {
    let link: InviteLink
    let url: URL
}

struct TransferCandidate: Decodable, Hashable, Identifiable {
    let userId: String
    let email: String?
    let name: String?

    var id: String { userId }
    var label: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        return email?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "A member"
    }
}

// MARK: Plan and usage

struct BillingSummary: Decodable {
    struct Subscription: Decodable, Equatable {
        let planId: String
        let status: String
        let cancelAtPeriodEnd: Bool
        let currentPeriodEnd: String
        /// The plan this subscription changes to at its next renewal, when a switch is scheduled.
        let pendingPlanId: String?
        /// For a plan paid through Apple: the subscription's first transaction and its product.
        let appleOriginalTransactionId: String?
        let appleProductId: String?
    }

    /// A plan on sale, with this workspace's numbers.
    struct PlanInfo: Decodable, Hashable {
        let id: String
        let name: String
        let monthlyCredits: Int
        let maxMembers: Int?
    }

    struct BillingWorkspace: Decodable {
        let memberCount: Int
        let maxMembers: Int
        let freeAllowance: Bool
        let monthlyCredits: Int
    }

    let planId: String
    let balance: Int
    let periodEnd: String
    let subscription: Subscription?
    let workspace: BillingWorkspace?
    let plans: [PlanInfo]?
    /// Who takes the payment: "stripe" (the website), "apple" (In-App Purchase), or nil without a paid plan.
    let store: String?

    var currentPlanId: String { subscription?.planId ?? planId }
    var planName: String { Self.name(of: currentPlanId) }

    static func name(of planId: String) -> String {
        switch planId {
        case "free": "Free"
        case "pro": "Pro"
        case "studio": "Studio"
        default: planId.prefix(1).uppercased() + planId.dropFirst()
        }
    }
}

struct RecordedUsage: Decodable {
    struct Entry: Decodable, Identifiable, Hashable {
        struct Tokens: Decodable, Hashable {
            let inputTokens: Int
            let outputTokens: Int
            let totalTokens: Int?
        }

        let id: String
        let operation: String
        let completedAt: String
        let tokens: Tokens?

        /// The step, as the web app's Usage tab names it.
        var title: String {
            switch operation {
            case "strategy.reformulate": "Strategy · Brief"
            case "strategy.competitors": "Strategy · Competitors"
            case "strategy.audience": "Strategy · Audience"
            case "strategy.positioning": "Strategy · Positioning"
            case "strategy.personality": "Voice · Personality"
            case "naming.generate": "Voice · Name"
            case "strategy.slogan": "Voice · Slogan"
            default: operation
            }
        }
    }

    let entries: [Entry]
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: Requests

extension EmbelWebAPI {
    func profile() async throws -> AccountProfile {
        let answer: ProfileAnswer = try await send("GET", "/api/account/profile", body: Optional<Empty>.none)
        return answer.profile
    }

    /// Saves the profile; 409 when it changed elsewhere since `expectedRevision`.
    func saveProfile(_ values: AccountProfile.Values, expectedRevision: Int) async throws -> AccountProfile {
        let answer: ProfileAnswer = try await send(
            "PATCH", "/api/account/profile", body: SaveProfileBody(expectedRevision: expectedRevision, values: values)
        )
        return answer.profile
    }

    /// A zip of everything the account holds, as the website's Download my data gives it.
    func exportData() async throws -> Data {
        try await sendForBytes("POST", "/api/account/export", body: EmptyObject(), accept: "application/zip", timeout: 120)
    }

    func workspaces() async throws -> WorkspaceList {
        try await send("GET", "/api/workspaces", body: Optional<Empty>.none)
    }

    func createWorkspace(name: String) async throws -> WorkspaceList {
        try await send("POST", "/api/workspaces", body: NameBody(name: name))
    }

    func renameWorkspace(id: String, name: String) async throws -> WorkspaceList {
        try await send("PATCH", "/api/workspaces/\(id.lowercased())", body: NameBody(name: name))
    }

    func deleteWorkspace(id: String) async throws -> WorkspaceList {
        try await send("DELETE", "/api/workspaces/\(id.lowercased())", body: EmptyObject(), timeout: 120)
    }

    /// Remembers the workspace the person switched to, for the app and the website alike.
    func switchWorkspace(id: String) async throws -> WorkspaceList {
        try await send("PUT", "/api/workspaces/current", body: SwitchBody(workspaceId: id.lowercased()))
    }

    func members(of workspaceId: String) async throws -> WorkspaceMembers {
        try await send("GET", "/api/workspaces/\(workspaceId.lowercased())/members", body: Optional<Empty>.none)
    }

    /// Removes a member, or leaves the workspace when `userId` is the person's own.
    func removeMember(workspaceId: String, userId: String) async throws {
        let _: RemovedAnswer = try await send(
            "DELETE", "/api/workspaces/\(workspaceId.lowercased())/members/\(userId.lowercased())", body: Optional<Empty>.none
        )
    }

    func invite(email: String, to workspaceId: String) async throws -> InviteByEmailAnswer {
        try await send(
            "POST", "/api/workspaces/\(workspaceId.lowercased())/invitations", body: EmailBody(email: email), signed: true
        )
    }

    /// Makes a new invite link (the old one stops working).
    func inviteLink(for workspaceId: String) async throws -> InviteLinkAnswer {
        try await send("POST", "/api/workspaces/\(workspaceId.lowercased())/invitations/link", body: EmptyObject(), signed: true)
    }

    func revokeInvitation(_ invitationId: String, in workspaceId: String) async throws {
        let _: RevokedAnswer = try await send(
            "DELETE", "/api/workspaces/\(workspaceId.lowercased())/invitations/\(invitationId.lowercased())",
            body: Optional<Empty>.none
        )
    }

    func transferCandidates(for workspaceId: String) async throws -> [TransferCandidate] {
        let answer: CandidatesAnswer = try await send(
            "GET", "/api/workspaces/\(workspaceId.lowercased())/transfer", body: Optional<Empty>.none
        )
        return answer.members
    }

    func transfer(workspaceId: String, to newOwnerId: String) async throws {
        let _: TransferAnswer = try await send(
            "POST", "/api/workspaces/\(workspaceId.lowercased())/transfer", body: TransferBody(newOwnerId: newOwnerId.lowercased())
        )
    }

    /// A workspace's plan and credits. It is always named: the person may have switched to another one
    /// on the website, and the server would answer for that.
    func billing(of workspaceId: String) async throws -> BillingSummary {
        let answer: BillingAnswer = try await send(
            "GET", "/api/billing", body: Optional<Empty>.none, workspaceId: workspaceId
        )
        return answer.billing
    }

    func usage() async throws -> RecordedUsage {
        try await send("GET", "/api/usage", body: Optional<Empty>.none)
    }
}

private struct ProfileAnswer: Decodable { let profile: AccountProfile }
private struct SaveProfileBody: Encodable { let expectedRevision: Int; let values: AccountProfile.Values }
private struct EmptyObject: Encodable {}
private struct NameBody: Encodable { let name: String }
private struct SwitchBody: Encodable { let workspaceId: String }
private struct EmailBody: Encodable { let email: String }
private struct TransferBody: Encodable { let newOwnerId: String }
private struct RemovedAnswer: Decodable { let removed: String }
private struct RevokedAnswer: Decodable { let revoked: String }
private struct CandidatesAnswer: Decodable { let members: [TransferCandidate] }
private struct TransferAnswer: Decodable { let ownerId: String }
private struct BillingAnswer: Decodable { let billing: BillingSummary }
