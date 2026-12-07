import Foundation
import Observation

/// A brand's conversation with Embel: the Strategy and Voice interview (competitors, audience,
/// positioning, personality). The server assembles the conversation; this model starts brands,
/// asks Embel for the open step, saves the person's answers and follows the work.
@MainActor
@Observable
final class BrandConversationModel {
    enum Phase: Equatable {
        /// Saving the new brand.
        case saving
        /// Reading the conversation for the first time.
        case loading
        case ready
        /// Nothing could be shown at all.
        case failed(String)
    }

    private(set) var phase: Phase
    private(set) var conversation: BrandConversation?
    /// A request is on its way (asking Embel, or saving an answer).
    private(set) var sending = false
    /// The last action failed; the conversation itself is still shown.
    private(set) var actionError: String?
    /// The options ticked in a multiple-choice question, before Send.
    var ticked: Set<String> = []
    /// The person's first message, shown while a brand started here is being saved.
    let prompt: String?

    @ObservationIgnored private let api: EmbelWebAPI?
    /// Kept for retries: the same key makes the server return the same brand, never a second one.
    @ObservationIgnored private let requestKey = UUID()
    @ObservationIgnored private var projectId: String?
    /// A brand started here asks for its competitor research by itself, as the website's Home does.
    @ObservationIgnored private var askWhenLoaded: Bool

    /// A brand started from the person's first message.
    init(prompt: String, api: EmbelWebAPI?) {
        self.prompt = prompt
        self.api = api
        askWhenLoaded = true
        phase = .saving
    }

    /// An existing brand, opened from the list.
    init(projectId: String, api: EmbelWebAPI?) {
        prompt = nil
        self.projectId = projectId
        self.api = api
        askWhenLoaded = false
        phase = .loading
    }

    /// Turns whose reply was already applied here: at most one advance each, so a reply that
    /// keeps asking to be applied cannot loop.
    @ObservationIgnored private var advanced: Set<String> = []

    /// A request is on its way or Embel is working on the open turn: nothing can be sent.
    var working: Bool { sending || conversation?.open?.next == .wait }

    /// Loads the conversation and follows it while Embel works. Call again to retry after a failure.
    func run() async {
        guard let api else { return }
        do {
            if projectId == nil {
                phase = .saving
                projectId = try await api.startBrand(prompt: prompt ?? "", requestKey: requestKey).id
            }
            guard let projectId else { return }
            if conversation == nil { phase = .loading }
            conversation = try await api.conversation(projectId: projectId)
            phase = .ready
            // A brand started here asks for its research; a brand opened from the list never
            // starts AI work by itself.
            let ask = askWhenLoaded
            askWhenLoaded = false
            try await settle(api: api, projectId: projectId, mayAsk: ask)
        } catch is CancellationError {
            return
        } catch {
            let message = (error as? WebAPIError ?? .offline).message
            if conversation == nil { phase = .failed(message) } else { actionError = message }
        }
    }

    /// Asks Embel for the open turn. One deliberate tap; the server's key keeps it to one run.
    func ask() async {
        await act { _, _ in }
    }

    /// Saves the person's choice, then asks Embel for the next step, as the website's Send does.
    func answer(turn: BrandConversation.Turn, optionIds: [String]) async {
        guard !optionIds.isEmpty else { return }
        await act { [self] api, projectId in
            guard let revision = conversation?.revision else { return }
            conversation = try await api.answer(
                projectId: projectId, turnId: turn.id, optionIds: optionIds, revision: revision
            )
            ticked = []
        }
    }

    /// Saves a reply the person typed, then asks Embel to read it, as the website's reply box does.
    /// `saved` runs as soon as the reply is saved, before Embel answers, so the box can clear then
    /// and keeps the text when it could not be saved.
    func send(text: String, saved: @escaping () -> Void) async {
        await act { [self] api, projectId in
            guard let revision = conversation?.revision else { return }
            conversation = try await api.message(projectId: projectId, text: text, revision: revision)
            saved()
        }
    }

    /// One thing the person asked for: the change itself, then whatever follows from it.
    private func act(_ change: (EmbelWebAPI, String) async throws -> Void) async {
        guard let api, let projectId, conversation != nil, !sending else { return }
        sending = true
        actionError = nil
        do {
            try await change(api, projectId)
            sending = false
            try await settle(api: api, projectId: projectId, mayAsk: true)
        } catch is CancellationError {
            sending = false
        } catch WebAPIError.busy {
            // The brand changed somewhere else (the website, another device): show where it is now.
            sending = false
            conversation = (try? await api.conversation(projectId: projectId)) ?? conversation
            actionError = "This brand changed somewhere else. Here is where it is now."
        } catch {
            sending = false
            actionError = (error as? WebAPIError ?? .offline).message
        }
    }

    /// Carries the open turn as far as it goes without the person: waits while Embel works, applies
    /// a reply that settles something by itself, and, only when the person's own action led here
    /// (`mayAsk`), asks Embel for the turn that opens.
    private func settle(api: EmbelWebAPI, projectId: String, mayAsk: Bool) async throws {
        var asked: Set<String> = []
        while let open = conversation?.open {
            switch open.next {
            case .wait:
                // Read every few seconds while Embel works, as the website does.
                try await Task.sleep(for: .seconds(3))
                conversation = try await api.conversation(projectId: projectId)
            case .advance:
                guard advanced.insert(open.turnId).inserted, let revision = conversation?.revision else { return }
                conversation = try await api.advance(projectId: projectId, turnId: open.turnId, revision: revision)
            case .ask:
                guard mayAsk, asked.insert(open.turnId).inserted else { return }
                sending = true
                defer { sending = false }
                try await api.ask(projectId: projectId, turn: open)
                conversation = try await api.conversation(projectId: projectId)
            case .reply, .failed:
                return
            }
        }
    }
}
