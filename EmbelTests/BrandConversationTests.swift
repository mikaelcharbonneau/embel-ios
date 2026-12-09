import Foundation
import Testing
@testable import Embel

@Suite("Reading a brand's conversation")
struct ConversationDecodingTests {
    private func conversation(_ text: String) throws -> BrandConversation {
        struct Answer: Decodable { let conversation: BrandConversation }
        return try JSONDecoder().decode(Answer.self, from: Data(text.utf8)).conversation
    }

    @Test("Messages, replies, options and the open turn are read")
    func wholeConversation() throws {
        let reply = """
        {"turnId": "t1", "stage": "competitors", "kind": "question", "message": "Here are three.",
         "question": "Which are closest?", "selectionMode": "multiple",
         "options": [
           {"id": "o1", "label": "Kestrel Coffee", "description": "A roaster.", "recommended": true,
            "recommendationReason": "Closest", "payload": {"name": "Kestrel", "url": "https://www.kestrel.co/about", "relevance": "high"}},
           {"id": "o2", "label": "Margin", "description": "A magazine.", "recommended": false, "payload": "not an object"},
           {"id": "o3", "label": "Fern", "description": "A studio.", "recommended": false}
         ]}
        """
        let read = try conversation(Fixture.conversation(
            items: [Fixture.userMessage(id: "m1", text: "A cafe"), Fixture.turn(id: "t1", feedback: "up", reply: reply)],
            choiceTurnId: "t1", open: Fixture.open(turnId: "t1", next: "reply")
        ))

        #expect(read.items.map(\.id) == ["user-m1", "turn-t1"])
        #expect(read.open?.next == .reply)
        #expect(read.openTurn?.id == "t1")
        #expect(read.choiceTurn?.feedback == "up")
        let options = try #require(read.choiceTurn?.reply?.options)
        #expect(options.map(\.id) == ["o1", "o2", "o3"])
        #expect(options[0].displayURL == "kestrel.co")
        // Details in a shape this app doesn't read leave the option usable.
        #expect(options[1].payload == nil)
        #expect(options[2].displayURL == nil)
    }

    @Test("A turn from an older server, without thoughts or feedback, is still read")
    func olderServer() throws {
        let turn = #"{"kind": "turn", "id": "t1", "stage": "audience", "status": "working"}"#
        let read = try conversation(Fixture.conversation(items: [turn], open: Fixture.open(turnId: "t1", next: "wait")))
        #expect(read.openTurn?.status == .working)
        #expect(read.openTurn?.thoughts == nil)
        #expect(read.choiceTurn == nil)
    }

    @Test("A brand before its first step has no stage and nothing open")
    func notStarted() throws {
        let read = try conversation(Fixture.conversation(stage: nil))
        #expect(read.stage == nil)
        #expect(read.open == nil)
        #expect(read.openTurn == nil)
    }

    @Test("A step this app doesn't know is refused rather than guessed at")
    func unknownNextStep() {
        #expect(throws: DecodingError.self) {
            _ = try conversation(Fixture.conversation(open: Fixture.open(turnId: "t1", next: "something_new")))
        }
    }
}

/// The brand conversation: what the app sends by itself, and what it only sends after a tap.
@Suite("Brand conversation")
@MainActor
struct BrandConversationModelTests {
    private func turn(in model: BrandConversationModel, _ id: String) throws -> BrandConversation.Turn {
        let items = model.conversation?.items ?? []
        for case .turn(let turn) in items where turn.id == id { return turn }
        throw WebAPIError.unexpectedAnswer
    }

    // MARK: Starting AI work

    @Test("Opening a brand from the list never starts AI work by itself")
    func openingStartsNothing() async {
        let server = StubServer(.json(Fixture.conversation(
            items: [Fixture.turn(id: "t1", status: "not_started")], open: Fixture.open(turnId: "t1", next: "ask")
        )))
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()

        #expect(model.phase == .ready)
        #expect(!model.working)
        let lines = await server.lines
        #expect(lines == ["GET /api/app/brands/p1/conversation"])
    }

    @Test("A brand started from Home is saved, then asks for its research once")
    func startedBrandAsksOnce() async throws {
        let server = StubServer(
            .json(#"{"project": {"id": "p1", "title": "Untitled", "current_revision": 1}}"#),
            .json(Fixture.conversation(
                revision: 1, items: [Fixture.turn(id: "t1", status: "not_started")],
                open: Fixture.open(turnId: "t1", next: "ask", inputRevision: 1)
            )),
            .json(#"{"run": {"id": "run-1"}}"#),
            .json(Fixture.conversation(
                revision: 1, items: [Fixture.turn(id: "t1", status: "answered")], open: Fixture.open(turnId: "t1", next: "reply")
            ))
        )
        let model = BrandConversationModel(prompt: "A cafe by the harbour", api: server.api())
        #expect(model.phase == .saving)
        await model.run()

        #expect(model.phase == .ready)
        #expect(model.actionError == nil)
        let sent = await server.sent
        #expect(sent.map(\.line) == [
            "POST /api/app/brands",
            "GET /api/app/brands/p1/conversation",
            "POST /api/projects/p1/generations",
            "GET /api/app/brands/p1/conversation",
        ])
        let start = try sent[0].json()
        #expect(start["prompt"] == .string("A cafe by the harbour"))
        #expect(start["requestKey"]?.string?.isEmpty == false)
    }

    @Test("Saving a new brand again after a failure reuses its key, so no second brand is made")
    func retryReusesTheKey() async throws {
        let server = StubServer(
            .noConnection,
            .json(#"{"project": {"id": "p1", "title": "Untitled", "current_revision": 1}}"#),
            .json(Fixture.conversation(revision: 1))
        )
        let model = BrandConversationModel(prompt: "A cafe", api: server.api())
        await model.run()
        #expect(model.phase == .failed(WebAPIError.offline.message))

        await model.run()
        #expect(model.phase == .ready)
        let sent = await server.sent
        let first = try sent[0].json()
        let second = try sent[1].json()
        #expect(first["requestKey"] == second["requestKey"])
    }

    @Test("A reply that settles something by itself is applied once, even if the server keeps asking")
    func advanceOnce() async {
        let advancing = Fixture.conversation(
            items: [Fixture.turn(id: "t1")], open: Fixture.open(turnId: "t1", next: "advance")
        )
        let server = StubServer(.json(advancing), .json(advancing))
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()

        let lines = await server.lines
        #expect(lines == ["GET /api/app/brands/p1/conversation", "POST /api/app/brands/p1/advance"])
    }

    // MARK: Answering

    @Test("An answer is saved against the revision on screen, then Embel is asked for the next step")
    func answer() async throws {
        let server = StubServer(
            .json(Fixture.conversation(
                revision: 3, items: [Fixture.turn(id: "t1")], choiceTurnId: "t1", open: Fixture.open(turnId: "t1", next: "reply")
            )),
            .json(Fixture.conversation(
                revision: 4, stage: "audience", items: [Fixture.turn(id: "t1"), Fixture.turn(id: "t2", status: "not_started")],
                open: Fixture.open(turnId: "t2", next: "ask", inputRevision: 4)
            )),
            .json(#"{"run": {"id": "run-2"}}"#),
            .json(Fixture.conversation(
                revision: 4, stage: "audience", items: [Fixture.turn(id: "t1"), Fixture.turn(id: "t2")],
                open: Fixture.open(turnId: "t2", next: "reply")
            ))
        )
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        model.ticked = ["o1", "o2"]
        await model.answer(turn: try turn(in: model, "t1"), optionIds: ["o1", "o2"])

        #expect(model.conversation?.stage == "audience")
        #expect(model.ticked.isEmpty)
        #expect(model.actionError == nil)
        #expect(!model.working)
        let sent = await server.sent
        #expect(sent.map(\.line) == [
            "GET /api/app/brands/p1/conversation",
            "POST /api/app/brands/p1/answers",
            "POST /api/projects/p1/generations",
            "GET /api/app/brands/p1/conversation",
        ])
        let body = try sent[1].json()
        #expect(body == .object([
            "turnId": .string("t1"), "optionIds": .array([.string("o1"), .string("o2")]), "expectedRevision": .int(3),
        ]))
    }

    @Test("Out of credits: the conversation stays, with the reason")
    func outOfCredits() async throws {
        let server = StubServer(
            .json(Fixture.conversation(items: [Fixture.turn(id: "t1", status: "not_started")], open: Fixture.open(turnId: "t1", next: "ask"))),
            .refused(402, code: "insufficient_credits")
        )
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        await model.ask()

        #expect(model.phase == .ready)
        #expect(model.conversation != nil)
        #expect(model.actionError == WebAPIError.outOfCredits.message)
        #expect(!model.working)
    }

    @Test("A brand that changed elsewhere is read again and shown where it is now")
    func changedElsewhere() async throws {
        let server = StubServer(
            .json(Fixture.conversation(revision: 3, items: [Fixture.turn(id: "t1")], choiceTurnId: "t1", open: Fixture.open(turnId: "t1", next: "reply"))),
            .refused(409, code: "conflict"),
            .json(Fixture.conversation(revision: 5, stage: "positioning", items: [Fixture.turn(id: "t1")]))
        )
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        await model.answer(turn: try turn(in: model, "t1"), optionIds: ["o1"])

        #expect(model.conversation?.revision == 5)
        #expect(model.actionError == "This brand changed somewhere else. Here is where it is now.")
    }

    @Test("If the changed brand can't be read either, the screen doesn't claim to be up to date")
    func changedElsewhereAndUnreadable() async throws {
        let server = StubServer(
            .json(Fixture.conversation(revision: 3, items: [Fixture.turn(id: "t1")], choiceTurnId: "t1", open: Fixture.open(turnId: "t1", next: "reply"))),
            .refused(409, code: "conflict"),
            .noConnection
        )
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        await model.answer(turn: try turn(in: model, "t1"), optionIds: ["o1"])

        #expect(model.conversation?.revision == 3)
        let message = try #require(model.actionError)
        #expect(message.contains("couldn’t be loaded"))
        #expect(!message.contains("Here is where it is now"))
    }

    @Test("A conversation that can't be read at all shows the failure, and loads on the next try")
    func firstLoadFails() async {
        let server = StubServer(.refused(503), .json(Fixture.conversation()))
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        #expect(model.phase == .failed(WebAPIError.unavailable.message))
        #expect(model.conversation == nil)

        await model.run()
        #expect(model.phase == .ready)
    }

    // MARK: Rating a reply

    @Test("A rating shows at once, and the same thumb again clears it with an explicit null")
    func rate() async throws {
        let server = StubServer(
            .json(Fixture.conversation(items: [Fixture.turn(id: "t1")])),
            .json(#"{"turnId": "t1"}"#), .json(#"{"turnId": "t1"}"#)
        )
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        let reply = try turn(in: model, "t1")

        await model.rate(reply, "up")
        #expect(model.rating(of: reply) == "up")
        await model.rate(reply, "up")
        #expect(model.rating(of: reply) == nil)
        #expect(model.feedbackError == nil)

        let sent = await server.sent
        #expect(sent.map(\.line).suffix(2) == ["PUT /api/projects/p1/reply-feedback", "PUT /api/projects/p1/reply-feedback"])
        let liked = try sent[1].json()
        #expect(liked == .object(["turnId": .string("t1"), "rating": .string("up")]))
        let cleared = try sent[2].json()
        #expect(cleared == .object(["turnId": .string("t1"), "rating": .null]))
    }

    @Test("A rating that can't be saved goes back to what it was, and says so")
    func rateFails() async throws {
        let server = StubServer(.json(Fixture.conversation(items: [Fixture.turn(id: "t1", feedback: "down")])), .noConnection)
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        let reply = try turn(in: model, "t1")

        await model.rate(reply, "up")
        #expect(model.rating(of: reply) == "down")
        #expect(model.feedbackError == "Your feedback couldn’t be saved. Try again.")
    }

    // MARK: Files

    @Test("The room left for files counts those the brand already holds; unknown when it can't be read")
    func fileRoom() async {
        let server = StubServer(
            .json(Fixture.conversation()), .json(#"{"files": [{}, {}, {}]}"#), .json(#"{"files": [{}, {}, {}, {}, {}, {}]}"#), .noConnection
        )
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()

        let withThree = await model.fileRoom()
        #expect(withThree == 2)
        let overFull = await model.fileRoom()
        #expect(overFull == 0)
        let unknown = await model.fileRoom()
        #expect(unknown == nil)
    }

    @Test("Try again is offered only under the open turn, once Embel has finished it")
    func canRetry() async throws {
        let server = StubServer(.json(Fixture.conversation(
            items: [Fixture.turn(id: "t1"), Fixture.turn(id: "t2", status: "failed")], open: Fixture.open(turnId: "t2", next: "failed")
        )))
        let model = BrandConversationModel(projectId: "p1", api: server.api())
        await model.run()
        let earlier = try turn(in: model, "t1")
        let open = try turn(in: model, "t2")
        #expect(!model.canRetry(earlier))
        #expect(model.canRetry(open))
    }
}
