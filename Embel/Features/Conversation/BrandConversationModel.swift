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

    /// Embel is working on the open turn.
    var working: Bool { sending || conversation?.openTurn?.status == .working }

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
            if askWhenLoaded, conversation?.openTurn?.status == .notStarted {
                await ask()
            }
            askWhenLoaded = false
            try await follow(api: api, projectId: projectId)
        } catch is CancellationError {
            return
        } catch {
            let message = (error as? WebAPIError ?? .offline).message
            if conversation == nil { phase = .failed(message) } else { actionError = message }
        }
    }

    /// Asks Embel for the open turn. One deliberate tap; the server's key keeps it to one run.
    func ask() async {
        guard let api, let projectId, let open = conversation?.open, !sending else { return }
        sending = true
        actionError = nil
        defer { sending = false }
        do {
            try await api.ask(projectId: projectId, turn: open)
            conversation = try await api.conversation(projectId: projectId)
        } catch is CancellationError {
            return
        } catch {
            actionError = (error as? WebAPIError ?? .offline).message
        }
    }

    /// Saves the person's choice, then asks Embel for the next step, as the website's Send does.
    func answer(turn: BrandConversation.Turn, optionIds: [String]) async {
        guard let api, let projectId, let current = conversation, !sending, !optionIds.isEmpty else { return }
        sending = true
        actionError = nil
        do {
            conversation = try await api.answer(
                projectId: projectId, turnId: turn.id, optionIds: optionIds, revision: current.revision
            )
            ticked = []
            sending = false
            if conversation?.openTurn?.status == .notStarted { await ask() }
            try await follow(api: api, projectId: projectId)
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

    /// Reads the conversation every few seconds while Embel works, as the website does.
    private func follow(api: EmbelWebAPI, projectId: String) async throws {
        while conversation?.openTurn?.status == .working {
            try await Task.sleep(for: .seconds(3))
            conversation = try await api.conversation(projectId: projectId)
        }
    }
}
