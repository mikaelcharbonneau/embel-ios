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
    /// Which AI model answers, read each time Embel is asked.
    @ObservationIgnored private let models: AIModelChoice?
    /// Kept for retries: the same key makes the server return the same brand, never a second one.
    @ObservationIgnored private let requestKey = UUID()
    @ObservationIgnored private var projectId: String?
    /// A brand started here asks for its competitor research by itself, as the website's Home does.
    @ObservationIgnored private var askWhenLoaded: Bool
    /// Library pictures sent with the first message; emptied once they belong to the brand.
    @ObservationIgnored private var startFiles: [AttachedPicture] = []
    /// Ids of pictures already uploaded, by picture, so a retry uploads nothing twice.
    @ObservationIgnored private var uploaded: [UUID: String] = [:]
    /// What is happening to attached pictures, for the line above the reply box.
    private(set) var filesStatus: String?
    /// Ratings changed here and not yet confirmed (or confirmed since the last reading), by turn.
    /// `.some(nil)` is a cleared rating.
    private(set) var ratings: [String: String?] = [:]
    /// A rating could not be saved.
    private(set) var feedbackError: String?
    /// Turns whose reply arrived while the conversation was open: shown word by word, once.
    private(set) var arrived: Set<String> = []

    /// A brand started from the person's first message.
    init(prompt: String, attachments: [AttachedPicture] = [], api: EmbelWebAPI?, models: AIModelChoice? = nil) {
        self.prompt = prompt
        startFiles = attachments
        self.api = api
        self.models = models
        askWhenLoaded = true
        phase = .saving
    }

    /// An existing brand, opened from the list.
    init(projectId: String, api: EmbelWebAPI?, models: AIModelChoice? = nil) {
        prompt = nil
        self.projectId = projectId
        self.api = api
        self.models = models
        askWhenLoaded = false
        phase = .loading
    }

    /// Turns whose reply was already applied here: at most one advance each, so a reply that
    /// keeps asking to be applied cannot loop.
    @ObservationIgnored private var advanced: Set<String> = []

    /// This person's rating of a reply, with any change made here.
    func rating(of turn: BrandConversation.Turn) -> String? {
        if let changed = ratings[turn.id] { return changed }
        return turn.feedback
    }

    /// Thumbs up or down on one of Embel's replies; the same thumb again clears it. Shown at once,
    /// and put back as it was when it could not be saved.
    func rate(_ turn: BrandConversation.Turn, _ thumb: String) async {
        guard let api, let projectId else { return }
        let previous = rating(of: turn)
        let next: String? = previous == thumb ? nil : thumb
        ratings[turn.id] = .some(next)
        feedbackError = nil
        do {
            try await api.rateReply(projectId: projectId, turnId: turn.id, rating: next)
        } catch is CancellationError {
            ratings[turn.id] = .some(previous)
        } catch {
            ratings[turn.id] = .some(previous)
            feedbackError = "Your feedback couldn’t be saved. Try again."
        }
    }

    /// Try again: asks Embel the open question again, as a new turn, for its credits like the first
    /// ask. The earlier reply stays in the conversation.
    func retry(_ turn: BrandConversation.Turn) async {
        await act { [self] api, projectId in
            guard let revision = conversation?.revision else { return }
            conversation = try await api.retry(projectId: projectId, turnId: turn.id, revision: revision)
        }
    }

    /// Whether Try again is offered under a turn: the open turn, once Embel finished it, before the
    /// interview is complete.
    func canRetry(_ turn: BrandConversation.Turn) -> Bool {
        guard let conversation, conversation.stage != "complete", conversation.open?.turnId == turn.id else { return false }
        return turn.status == .answered || turn.status == .failed
    }

    /// A newer reading of the conversation: notes which replies arrived in it.
    private func received(_ next: BrandConversation) {
        if let previous = conversation {
            var waiting: Set<String> = []
            var unfailed: Set<String> = []
            for case .turn(let turn) in previous.items where turn.status != .answered {
                waiting.insert(turn.id)
                if turn.status != .failed { unfailed.insert(turn.id) }
            }
            var answered = false
            var failed = false
            for case .turn(let turn) in next.items {
                if turn.status == .answered, waiting.contains(turn.id) {
                    arrived.insert(turn.id)
                    answered = true
                } else if turn.status == .failed, unfailed.contains(turn.id) {
                    failed = true
                }
            }
            // One tap as the reply lands, with its first words; a firmer one when Embel could not finish.
            if answered { Haptics.play(.arrived) } else if failed { Haptics.play(.failure) }
        }
        // A rating read from the server is the truth again.
        for case .turn(let turn) in next.items where ratings[turn.id] == .some(turn.feedback) {
            ratings[turn.id] = nil
        }
        conversation = next
    }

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
            // The pictures join the brand before research is asked for, so the first reading
            // covers them, as on the website's Home.
            if !startFiles.isEmpty {
                try await addToBrand(startFiles, api: api, projectId: projectId)
                startFiles = []
            }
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
    /// Pictures attached to the reply are added to the brand and read by Embel (no credits) first;
    /// `filesAdded` runs once they belong to the brand, whatever happens to the reading.
    func send(
        text: String, attachments: [AttachedPicture] = [], filesAdded: @escaping () -> Void = {},
        saved: @escaping () -> Void
    ) async {
        await act { [self] api, projectId in
            if !attachments.isEmpty {
                defer { filesStatus = nil }
                filesStatus = "Adding your files…"
                try await addToBrand(attachments, api: api, projectId: projectId)
                filesAdded()
                filesStatus = "Embel is reading your files…"
                await readFiles(api: api, projectId: projectId)
            }
            guard let revision = conversation?.revision else { return }
            conversation = try await api.message(projectId: projectId, text: text, revision: revision)
            saved()
        }
    }

    /// How many more files this brand can hold, or `nil` when that could not be read.
    func fileRoom() async -> Int? {
        guard let api, let projectId else { return nil }
        do {
            return AttachmentLimits.room(alreadyHeld: try await api.attachedFileCount(projectId: projectId))
        } catch {
            // The web API has logged why. The server still refuses a file too many.
            return nil
        }
    }

    /// Uploads the pictures (each once, even across retries) and adds them to the brand.
    private func addToBrand(_ pictures: [AttachedPicture], api: EmbelWebAPI, projectId: String) async throws {
        var ids: [String] = []
        for picture in pictures {
            if let id = uploaded[picture.id] {
                ids.append(id)
            } else {
                let id = try await api.upload(picture)
                uploaded[picture.id] = id
                ids.append(id)
            }
        }
        try await api.attach(projectId: projectId, attachmentIds: ids)
    }

    /// Asks for the reading and waits for it, at most 200 seconds. A reading that fails or runs
    /// long never holds the message back: the files stay with the brand and the next Strategy
    /// step reads them.
    private func readFiles(api: EmbelWebAPI, projectId: String) async {
        do {
            let runId = try await api.readAttachedFiles(projectId: projectId)
            let deadline = ContinuousClock.now + .seconds(200)
            while ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(2500))
                guard try await api.isReadingAttachedFiles(projectId: projectId, runId: runId) else { return }
            }
            Log.api.notice("Reading a brand's files took over 200 seconds; the message went ahead")
        } catch {
            // Deliberately not shown: the message goes ahead either way. The web API has logged why.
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
            do {
                received(try await api.conversation(projectId: projectId))
                actionError = "This brand changed somewhere else. Here is where it is now."
            } catch {
                // What is on screen is then still the older reading, so it must not say otherwise.
                actionError = "This brand changed somewhere else, and its latest state couldn’t be loaded. Check your connection and open it again."
            }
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
                received(try await api.conversation(projectId: projectId))
            case .advance:
                guard advanced.insert(open.turnId).inserted, let revision = conversation?.revision else { return }
                received(try await api.advance(projectId: projectId, turnId: open.turnId, revision: revision))
            case .ask:
                guard mayAsk, asked.insert(open.turnId).inserted else { return }
                sending = true
                defer { sending = false }
                do {
                    try await api.ask(projectId: projectId, turn: open, model: models?.requested)
                } catch WebAPIError.modelUnavailable {
                    // Never answered by another model without a word: the message says so, and the
                    // next try uses Embel's default.
                    models?.drop()
                    await models?.load(using: api)
                    throw WebAPIError.modelUnavailable
                }
                conversation = try await api.conversation(projectId: projectId)
            case .reply, .failed:
                return
            }
        }
    }
}
