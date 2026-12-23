import Foundation
import Testing
@testable import Embel

/// Choosing the AI model that answers in the brand conversation.
@Suite("AI models")
@MainActor
struct AIModelTests {
    /// The models as `GET /api/models` lists them.
    private static let listed = """
    {"models": [
      {"id": "default", "name": "Embel default", "provider": "OpenAI", "description": "OpenAI’s GPT models", "creditMultiplier": 1},
      {"id": "claude-sonnet-5-6", "name": "Claude Sonnet 5.6", "provider": "Anthropic", "description": "Balanced for most brands", "creditMultiplier": 1},
      {"id": "claude-opus-5-6", "name": "Claude Opus 5.6", "provider": "Anthropic", "description": "Most thoughtful", "creditMultiplier": 2}
    ]}
    """
    private static let onlyDefault = """
    {"models": [
      {"id": "default", "name": "Embel default", "provider": "OpenAI", "description": "OpenAI’s GPT models", "creditMultiplier": 1}
    ]}
    """

    /// Its own storage, so a test never touches the app's saved choice.
    private func storage() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "EmbelTests.\(UUID().uuidString)"))
    }

    @Test("The server's list is shown in its order, by provider, with what a model costs above the usual")
    func list() async throws {
        let server = StubServer(.json(Self.listed))
        let models = AIModelChoice(defaults: try storage())
        #expect(!models.hasChoice)
        await models.load(using: server.api())

        let lines = await server.lines
        #expect(lines == ["GET /api/models"])
        #expect(models.hasChoice)
        #expect(models.groups.map(\.provider) == ["OpenAI", "Anthropic"])
        #expect(models.groups.last?.options.map(\.name) == ["Claude Sonnet 5.6", "Claude Opus 5.6"])
        #expect(models.options.map(\.detail) == [
            "OpenAI’s GPT models", "Balanced for most brands", "Most thoughtful · 2×\u{A0}the\u{A0}credits",
        ])
        #expect(models.chosen?.id == AIModelOption.defaultId)
        #expect(models.requested == nil)
    }

    @Test("With only Embel's default there is nothing to choose")
    func onlyTheDefault() async throws {
        let models = AIModelChoice(defaults: try storage())
        await models.load(using: StubServer(.json(Self.onlyDefault)).api())
        #expect(!models.hasChoice)
    }

    @Test("A server that has no list yet leaves the reply box as it was")
    func olderServer() async throws {
        let models = AIModelChoice(defaults: try storage())
        await models.load(using: StubServer(.refused(404, code: "not_found")).api())
        #expect(!models.hasChoice)
        #expect(models.requested == nil)
    }

    @Test("The choice is remembered on the device, and choosing the default forgets it")
    func remembered() async throws {
        let defaults = try storage()
        AIModelChoice(defaults: defaults).choose("claude-opus-5-6")

        let next = AIModelChoice(defaults: defaults)
        #expect(next.requested == "claude-opus-5-6")
        await next.load(using: StubServer(.json(Self.listed)).api())
        #expect(next.chosen?.name == "Claude Opus 5.6")

        next.choose(AIModelOption.defaultId)
        #expect(next.requested == nil)
        #expect(AIModelChoice(defaults: defaults).requested == nil)
    }

    @Test("A remembered model the server no longer lists counts as the default")
    func noLongerListed() async throws {
        let models = AIModelChoice(defaults: try storage())
        models.choose("claude-opus-5-6")
        await models.load(using: StubServer(.json(Self.onlyDefault)).api())
        #expect(models.chosen?.id == AIModelOption.defaultId)
        #expect(models.requested == nil)
    }

    // MARK: Asking Embel

    private static let waiting = Fixture.conversation(
        items: [Fixture.turn(id: "t1", status: "not_started")], open: Fixture.open(turnId: "t1", next: "ask")
    )

    @Test("Asking Embel names the chosen model")
    func asksWithTheModel() async throws {
        let server = StubServer(
            .json(Self.waiting), .json(#"{"run": {"id": "run-1"}}"#),
            .json(Fixture.conversation(items: [Fixture.turn(id: "t1")], open: Fixture.open(turnId: "t1", next: "reply")))
        )
        let models = AIModelChoice(defaults: try storage())
        models.choose("claude-sonnet-5-6")
        let model = BrandConversationModel(projectId: "p1", api: server.api(), models: models)
        await model.run()
        await model.ask()

        #expect(model.actionError == nil)
        let sent = await server.sent
        let body = try sent[1].json()
        #expect(body["input"] == .object(["expectedRevision": .int(3), "model": .string("claude-sonnet-5-6")]))
    }

    @Test("A model that was switched off is said, and the next try uses Embel's default")
    func switchedOff() async throws {
        let server = StubServer(
            .json(Self.waiting), .refused(409, code: "model_unavailable"), .json(Self.onlyDefault),
            .json(#"{"run": {"id": "run-1"}}"#),
            .json(Fixture.conversation(items: [Fixture.turn(id: "t1")], open: Fixture.open(turnId: "t1", next: "reply")))
        )
        let models = AIModelChoice(defaults: try storage())
        models.choose("claude-opus-5-6")
        let model = BrandConversationModel(projectId: "p1", api: server.api(), models: models)
        await model.run()
        await model.ask()
        #expect(model.actionError == WebAPIError.modelUnavailable.message)
        #expect(!model.working)
        #expect(models.requested == nil)

        await model.ask()
        #expect(model.actionError == nil)
        let sent = await server.sent
        #expect(sent.map(\.line) == [
            "GET /api/app/brands/p1/conversation", "POST /api/projects/p1/generations", "GET /api/models",
            "POST /api/projects/p1/generations", "GET /api/app/brands/p1/conversation",
        ])
        let retried = try sent[3].json()
        #expect(retried["input"] == .object(["expectedRevision": .int(3)]))
    }
}
