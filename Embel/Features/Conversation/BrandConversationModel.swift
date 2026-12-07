import Foundation
import Observation

/// A brand's conversation with Embel: for now its first step, competitor research.
@MainActor
@Observable
final class BrandConversationModel {
    enum Phase: Equatable {
        /// Saving the new brand.
        case saving
        /// Reading what Embel has already done for this brand.
        case loading
        /// Embel is researching competitors.
        case researching
        /// Embel answered.
        case answered(GuidedReply)
        /// Nothing has been asked for this brand from the app yet.
        case idle
        case failed(String)
    }

    private(set) var phase: Phase
    private(set) var projectId: String?
    /// The person's first message, when the brand was started here.
    let prompt: String?

    @ObservationIgnored private let api: EmbelWebAPI?
    /// Kept for retries: the same key makes the server return the same brand, never a second one.
    @ObservationIgnored private let requestKey = UUID()
    @ObservationIgnored private var runId: String?

    private static let research = "strategy.competitors"

    /// A brand started from the person's first message.
    init(prompt: String, api: EmbelWebAPI?) {
        self.prompt = prompt
        self.api = api
        phase = .saving
    }

    /// An existing brand, opened from the list.
    init(projectId: String, api: EmbelWebAPI?) {
        prompt = nil
        self.projectId = projectId
        self.api = api
        phase = .loading
    }

    /// Runs until the conversation has an answer or fails. Call again to retry after a failure.
    func run() async {
        guard let api else { return }
        do {
            if projectId == nil {
                phase = .saving
                let brand = try await api.startBrand(prompt: prompt ?? "", requestKey: requestKey)
                projectId = brand.id
            }
            guard let projectId else { return }
            if prompt != nil && runId == nil {
                // A brand started here: its first turn waits at revision 1 for competitor research.
                // Until a run is admitted, a retry asks again with the same key.
                phase = .researching
                let run = try await api.startStrategyStep(projectId: projectId, operation: Self.research, revision: 1)
                runId = run.id
                try await follow(api: api, projectId: projectId, initial: run)
            } else {
                phase = .loading
                let runs = try await api.runs(projectId: projectId, kind: Self.research)
                guard let latest = runs.first(where: { $0.id == runId }) ?? runs.first else {
                    phase = .idle
                    return
                }
                runId = latest.id
                try await follow(api: api, projectId: projectId, initial: latest)
            }
        } catch is CancellationError {
            return
        } catch let error as WebAPIError {
            phase = .failed(error.message)
        } catch {
            phase = .failed(WebAPIError.offline.message)
        }
    }

    /// Polls the run every few seconds until it finishes, as the website does.
    private func follow(api: EmbelWebAPI, projectId: String, initial: GenerationRun) async throws {
        var run = initial
        while run.isWorking {
            phase = .researching
            try await Task.sleep(for: .seconds(3))
            let runs = try await api.runs(projectId: projectId, kind: Self.research)
            guard let latest = runs.first(where: { $0.id == run.id }) else { throw WebAPIError.unexpectedAnswer }
            run = latest
        }
        switch run.status {
        case .succeeded:
            if let reply = run.guidance {
                phase = .answered(reply)
            } else {
                phase = .failed(WebAPIError.unexpectedAnswer.message)
            }
        case .cancelled:
            phase = .failed("The research was stopped. Your brand is saved; open it on the web to start again.")
        default:
            phase = .failed("The research didn’t finish, and its credits were returned. Your brand is saved; open it on the web to try again.")
        }
    }
}
