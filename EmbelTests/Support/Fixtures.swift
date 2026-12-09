import Foundation
@testable import Embel

/// Answers as the web app writes them, short enough to read in a test.
enum Fixture {
    // MARK: Conversation

    /// `{"conversation": …}` (`/api/app/brands/{id}/conversation` and the routes that return it).
    static func conversation(
        revision: Int = 3, stage: String? = "competitors", items: [String] = [],
        choiceTurnId: String? = nil, open: String? = nil
    ) -> String {
        """
        {"conversation": {
          "projectId": "p1", "title": "Kestrel", "revision": \(revision), "stage": \(quoted(stage)),
          "items": [\(items.joined(separator: ","))],
          "choiceTurnId": \(quoted(choiceTurnId)), "open": \(open ?? "null")
        }}
        """
    }

    static func userMessage(id: String, text: String) -> String {
        #"{"kind": "user", "id": "\#(id)", "text": "\#(text)"}"#
    }

    static func turn(id: String, status: String = "answered", feedback: String? = nil, reply: String? = nil) -> String {
        """
        {"kind": "turn", "id": "\(id)", "stage": "competitors", "status": "\(status)",
         "reply": \(reply ?? "null"), "feedback": \(quoted(feedback))}
        """
    }

    static func open(turnId: String, next: String, inputRevision: Int = 3) -> String {
        """
        {"turnId": "\(turnId)", "kind": "strategy.competitors", "inputRevision": \(inputRevision),
         "idempotencyKey": "key-\(turnId)", "next": "\(next)"}
        """
    }

    // MARK: Projects

    /// `{"project": …}` as `GET /api/projects/{id}` returns it. `context` is the brand's saved context.
    static func savedProject(revision: Int, context: String) -> String {
        #"{"project": {"id": "p1", "owner_id": "w1", "current_revision": \#(revision), "context": \#(context)}}"#
    }

    /// `{"revision": …}` as `PATCH /api/projects/{id}` returns it.
    static func savedRevision(_ revision: Int, context: String) -> String {
        #"{"revision": {"project_id": "p1", "owner_id": "w1", "revision": \#(revision), "context": \#(context)}}"#
    }

    static func lifecycleFields(
        id: String = "p1", owner: String = "w1", revision: Int = 4, lifecycleVersion: Int, state: String
    ) -> String {
        """
        {"id": "\(id)", "owner_id": "\(owner)", "title": "Kestrel", "current_revision": \(revision),
         "lifecycle_version": \(lifecycleVersion), "deletion_state": "\(state)",
         "created_at": "2026-12-01T10:00:00+00:00"}
        """
    }

    /// `{"project": …}` as `/api/projects/{id}/deletion` returns it.
    static func lifecycle(revision: Int = 4, lifecycleVersion: Int, state: String) -> String {
        #"{"project": \#(lifecycleFields(revision: revision, lifecycleVersion: lifecycleVersion, state: state))}"#
    }

    // MARK: Library

    static func libraryItem(
        id: String, kind: String = "logo_concept", project: String = "p1", title: String = "Kestrel",
        createdAt: String = "2026-12-01T10:00:00+00:00"
    ) -> String {
        """
        {"asset": {"id": "\(id)", "kind": "\(kind)", "createdAt": "\(createdAt)", "liked": false, "saved": false,
                   "usage": {"active": false, "legacy": false}},
         "project": {"id": "\(project)", "title": "\(title)"}, "displayedVersion": null}
        """
    }

    static func libraryPage(_ items: [String], nextAfter assetId: String? = nil) -> String {
        let cursor = assetId.map {
            #"{"createdAt": "2026-12-01T10:00:00+00:00", "assetId": "\#($0)", "tab": "my_selection", "projectId": null, "format": null}"#
        }
        return #"{"items": [\#(items.joined(separator: ","))], "nextCursor": \#(cursor ?? "null")}"#
    }

    static func libraryItems(_ texts: [String]) throws -> [LibraryItem] {
        try JSONDecoder().decode([LibraryItem].self, from: Data("[\(texts.joined(separator: ","))]".utf8))
    }

    // MARK: Billing

    static let billing = #"{"billing": {"planId": "pro", "balance": 150, "periodEnd": "2026-12-31T00:00:00Z", "store": "apple"}}"#

    private static func quoted(_ text: String?) -> String {
        text.map { "\"\($0)\"" } ?? "null"
    }
}
