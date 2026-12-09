import Foundation
import Testing
@testable import Embel

/// Renaming a brand saves its whole context with one field changed, and a lost answer is settled by
/// reading the brand, so a name that was saved is never reported as a failure.
@Suite("Renaming a project")
struct RenameProjectTests {
    private static let context = #"{"description": "A cafe by the harbour", "selectedName": "Kestrel", "extra": {"n": 1, "list": [true, null, 1.5]}}"#
    private static let renamed = #"{"description": "A cafe by the harbour", "selectedName": "Kestrel", "extra": {"n": 1, "list": [true, null, 1.5]}, "displayName": "Harbor"}"#

    @Test("The new name is saved on top of everything the brand already holds")
    func savesTheWholeContext() async throws {
        let server = StubServer(
            .json(Fixture.savedProject(revision: 4, context: Self.context)),
            .json(Fixture.savedRevision(5, context: Self.renamed))
        )
        let revision = try await server.api().renameProject(id: "p1", to: "Harbor")
        #expect(revision == 5)

        let sent = await server.sent
        #expect(sent.map(\.line) == ["GET /api/projects/p1", "PATCH /api/projects/p1"])
        let body = try sent[1].json()
        #expect(body["expectedRevision"] == .int(4))
        // Fields the app knows nothing about come back unchanged.
        let expected = try JSONDecoder().decode(JSONValue.self, from: Data(Self.renamed.utf8))
        #expect(body["context"] == expected)
    }

    @Test("A brand already saved under this name is left alone")
    func alreadyNamed() async throws {
        let server = StubServer(.json(Fixture.savedProject(revision: 5, context: Self.renamed)))
        let revision = try await server.api().renameProject(id: "p1", to: "Harbor")
        #expect(revision == 5)
        let sent = await server.sent
        #expect(sent.count == 1)
    }

    @Test("When the answer is lost but the name was saved, the rename succeeded")
    func lostAnswerButSaved() async throws {
        let server = StubServer(
            .json(Fixture.savedProject(revision: 4, context: Self.context)),
            .noConnection,
            .json(Fixture.savedProject(revision: 5, context: Self.renamed))
        )
        let revision = try await server.api().renameProject(id: "p1", to: "Harbor")
        #expect(revision == 5)
    }

    @Test("When the answer is lost and the name was not saved, the person can try again")
    func lostAnswerNotSaved() async {
        let server = StubServer(
            .json(Fixture.savedProject(revision: 4, context: Self.context)),
            .noConnection,
            .json(Fixture.savedProject(revision: 4, context: Self.context))
        )
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().renameProject(id: "p1", to: "Harbor")
        }
        #expect(failure?.recovery == .retry)
        #expect(failure?.message == "The name couldn’t be saved. Check your connection and try again.")
    }

    @Test("When the brand changed meanwhile, the message says so")
    func changedMeanwhile() async {
        let server = StubServer(
            .json(Fixture.savedProject(revision: 4, context: Self.context)),
            .refused(409, code: "conflict"),
            // Someone else's change took revision 5; the new name is not in it.
            .json(Fixture.savedProject(revision: 5, context: Self.context))
        )
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().renameProject(id: "p1", to: "Harbor")
        }
        #expect(failure?.recovery == .retry)
        #expect(failure?.message == "This project changed while you were renaming it. Try again to save the new name.")
    }

    @Test("A refusal that says why is not followed by another read")
    func refusedOutright() async {
        let server = StubServer(
            .json(Fixture.savedProject(revision: 4, context: Self.context)),
            .refused(400, code: "invalid_request")
        )
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().renameProject(id: "p1", to: "Harbor")
        }
        #expect(failure?.recovery == .retry)
        let sent = await server.sent
        #expect(sent.count == 2)
    }

    @Test("A brand that is gone asks for the list to be read again")
    func notFound() async {
        let server = StubServer(.refused(404, code: "not_found"))
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().renameProject(id: "p1", to: "Harbor")
        }
        #expect(failure?.recovery == .refresh)
        #expect(failure?.message == "This project is no longer available to this account.")
    }

    @Test("Signed out: nothing to retry")
    func signedOut() async {
        let server = StubServer(.refused(401))
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().renameProject(id: "p1", to: "Harbor")
        }
        #expect(failure?.recovery == ProjectChangeFailure.Recovery.none)
        #expect(failure?.message == WebAPIError.signedOut.message)
    }

    @Test("An answer about another brand is not taken as this one")
    func anotherBrandsAnswer() async {
        let other = #"{"project": {"id": "p2", "owner_id": "w1", "current_revision": 4, "context": {}}}"#
        let server = StubServer(.json(other))
        await #expect(throws: WebAPIError.unexpectedAnswer) {
            _ = try await server.api().savedProject(id: "p1")
        }
    }
}

/// Deleting and restoring are tied to the revision and lifecycle version the person saw, and a lost
/// answer is settled by reading the brand, never by sending the change again.
@Suite("Deleting and restoring a project")
struct ProjectDeletionTests {
    @Test("Deleting asks the server to stop the brand's work")
    func delete() async throws {
        let server = StubServer(.json(Fixture.lifecycle(lifecycleVersion: 3, state: "stopping")))
        let saved = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        #expect(saved.deletionState == .stopping)
        #expect(saved.lifecycleVersion == 3)

        let sent = await server.sent
        #expect(sent.map(\.line) == ["POST /api/projects/p1/deletion"])
        let body = try sent[0].json()
        #expect(body == .object([
            "expectedRevision": .int(4), "expectedLifecycleVersion": .int(2), "stopActiveWork": .bool(true),
        ]))
    }

    @Test("Restoring never mentions the brand's work")
    func restore() async throws {
        let server = StubServer(.json(Fixture.lifecycle(lifecycleVersion: 3, state: "active")))
        let saved = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: false)
        #expect(saved.deletionState == .active)

        let sent = await server.sent
        #expect(sent.map(\.line) == ["DELETE /api/projects/p1/deletion"])
        let body = try sent[0].json()
        #expect(body == .object(["expectedRevision": .int(4), "expectedLifecycleVersion": .int(2)]))
    }

    @Test("A lost answer is settled by reading the brand: the deletion went through")
    func lostAnswerWentThrough() async throws {
        let server = StubServer(.noConnection, .json(Fixture.lifecycle(lifecycleVersion: 3, state: "deleted")))
        let saved = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        #expect(saved.deletionState == .deleted)
        let lines = await server.lines
        // Read, never sent a second time.
        #expect(lines == ["POST /api/projects/p1/deletion", "GET /api/projects/p1/deletion"])
    }

    @Test("A lost answer, and nothing changed: safe to try again")
    func lostAnswerNothingChanged() async {
        let server = StubServer(.noConnection, .json(Fixture.lifecycle(lifecycleVersion: 2, state: "active")))
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        }
        #expect(failure?.recovery == .retry)
        #expect(failure?.message == "The deletion has not been confirmed. You can try again safely.")
    }

    @Test("A lost answer, and the brand changed elsewhere: read the list again first")
    func lostAnswerChangedElsewhere() async {
        let server = StubServer(.noConnection, .json(Fixture.lifecycle(revision: 5, lifecycleVersion: 2, state: "active")))
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        }
        #expect(failure?.recovery == .refresh)
    }

    @Test("A lost answer that can't be settled asks to check the brand, not to send again")
    func lostAnswerUnknown() async {
        let server = StubServer(.noConnection, .noConnection)
        let deleting = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        }
        #expect(deleting?.recovery == .checkStatus)
        #expect(deleting?.message == "Moving this project to Deleted projects could not be confirmed. Check its status before trying again.")

        let second = StubServer(.noConnection, .noConnection)
        let restoring = await thrown(ProjectChangeFailure.self) {
            _ = try await second.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: false)
        }
        #expect(restoring?.recovery == .checkStatus)
        #expect(restoring?.message == "Restoring this project could not be confirmed. Check its status before trying again.")
    }

    @Test("An answer that doesn't describe the change asked for is checked, not trusted")
    func answerDoesNotMatch() async throws {
        // The server answers 200 but with the brand still active; reading it again says the same.
        let server = StubServer(
            .json(Fixture.lifecycle(lifecycleVersion: 2, state: "active")),
            .json(Fixture.lifecycle(lifecycleVersion: 2, state: "active"))
        )
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        }
        #expect(failure?.recovery == .retry)
    }

    @Test("A refusal is final: the brand is not read again")
    func refused() async {
        let server = StubServer(.refused(404, code: "not_found"))
        let failure = await thrown(ProjectChangeFailure.self) {
            _ = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        }
        #expect(failure?.recovery == .refresh)
        #expect(failure?.message == "This project is no longer available here. Refresh projects to check its current state.")
        let sent = await server.sent
        #expect(sent.count == 1)
    }

    @Test("Cancelling leaves the question open instead of reading on")
    func cancelled() async {
        let server = StubServer(.cancelled)
        await #expect(throws: CancellationError.self) {
            _ = try await server.api().changeDeletion(id: "p1", revision: 4, lifecycleVersion: 2, delete: true)
        }
        let sent = await server.sent
        #expect(sent.count == 1)
    }
}

@Suite("Deleted projects")
struct DeletedProjectsTests {
    @Test("The next page is asked for from the last brand, with the time zone's plus sign kept")
    func nextPage() async throws {
        let page = """
        {"ownerId": "w1",
         "items": [\(Fixture.lifecycleFields(id: "p8", lifecycleVersion: 1, state: "deleted")),
                   \(Fixture.lifecycleFields(id: "p7", lifecycleVersion: 3, state: "stopping"))],
         "nextCursor": {"createdAt": "2026-11-30T09:00:00+00:00", "id": "p7"}}
        """
        let server = StubServer(.json(page))
        let cursor = BrandCursor(createdAt: "2026-12-01T10:00:00.123456+00:00", id: "p9")
        let result = try await server.api().deletedProjects(after: cursor)

        #expect(result.projects.map(\.id) == ["p8", "p7"])
        #expect(result.projects.map(\.state) == [.deleted, .stopping])
        #expect(result.next == BrandCursor(createdAt: "2026-11-30T09:00:00+00:00", id: "p7"))

        let requests = await server.sent
        let sent = try #require(requests.first)
        #expect(sent.path == "/api/projects/page")
        // A bare "+" would reach the server as a space and the page would come back wrong.
        #expect(!sent.query.contains("+"))
        let items = URLComponents(url: sent.url, resolvingAgainstBaseURL: true)?.queryItems ?? []
        #expect(items.first { $0.name == "state" }?.value == "deleted")
        #expect(items.first { $0.name == "cursorCreatedAt" }?.value == "2026-12-01T10:00:00.123456+00:00")
        #expect(items.first { $0.name == "cursorId" }?.value == "p9")
    }

    @Test("A page that holds a brand in use, or another workspace's, is refused whole")
    func refusesOddPages() async {
        let active = #"{"ownerId": "w1", "items": [\#(Fixture.lifecycleFields(lifecycleVersion: 1, state: "active"))], "nextCursor": null}"#
        let foreign = #"{"ownerId": "w1", "items": [\#(Fixture.lifecycleFields(owner: "w2", lifecycleVersion: 1, state: "deleted"))], "nextCursor": null}"#
        for page in [active, foreign] {
            let server = StubServer(.json(page))
            await #expect(throws: WebAPIError.unexpectedAnswer) {
                _ = try await server.api().deletedProjects(after: nil)
            }
        }
    }
}
