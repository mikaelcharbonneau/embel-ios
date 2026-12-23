import Foundation
import Observation

/// An AI model that can answer in the brand conversation, as the server lists it
/// (`GET /api/models`). The words come from the server, so an app older than a model still shows it.
struct AIModelOption: Decodable, Hashable, Identifiable {
    /// Embel's own choice of model. It is never sent with a request.
    static let defaultId = "default"

    let id: String
    let name: String
    let provider: String
    let description: String
    /// How many times a step's usual credits the model uses.
    let creditMultiplier: Int

    /// What the model is, and what it costs when that is more than a step's usual credits. The cost's
    /// own spaces don't break, so a narrow menu moves all of it to the next line.
    var detail: String {
        creditMultiplier > 1 ? "\(description) · \(creditMultiplier)×\u{A0}the\u{A0}credits" : description
    }
}

/// The AI model the person picked for the brand conversation. It is remembered on this device and
/// holds for every brand until it is changed. Each request reads it when it is sent, so work that
/// already started keeps its model.
@MainActor
@Observable
final class AIModelChoice {
    /// The models of one provider, in the server's order.
    struct ProviderGroup: Identifiable {
        let provider: String
        var options: [AIModelOption]
        var id: String { provider }
    }

    /// What the server offers now; empty until it has answered.
    private(set) var options: [AIModelOption] = []
    private var saved: String?
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "EmbelAIModel"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        saved = defaults.string(forKey: Self.key)
        #if DEBUG
        if ShellModel.debugSample { options = Self.sample }
        #endif
    }

    /// The model in use, once the list is known. A saved model the server no longer lists counts as
    /// Embel's default.
    var chosen: AIModelOption? {
        options.first { $0.id == saved } ?? options.first { $0.id == AIModelOption.defaultId }
    }

    /// Whether there is anything to choose between.
    var hasChoice: Bool { options.count > 1 && chosen != nil }

    var groups: [ProviderGroup] {
        options.reduce(into: []) { groups, option in
            if groups.last?.provider == option.provider {
                groups[groups.count - 1].options.append(option)
            } else {
                groups.append(ProviderGroup(provider: option.provider, options: [option]))
            }
        }
    }

    /// The model to name in a request; nil for Embel's default. Before the list is known the saved
    /// choice is sent as it is, and the server checks it.
    var requested: String? {
        let id = options.isEmpty ? saved : chosen?.id
        return id == AIModelOption.defaultId ? nil : id
    }

    func choose(_ id: String) {
        saved = id == AIModelOption.defaultId ? nil : id
        defaults.set(saved, forKey: Self.key)
    }

    /// Reads what the server offers. Without an answer the list stays as it was.
    func load(using api: EmbelWebAPI?) async {
        #if DEBUG
        if ShellModel.debugSample { return }
        #endif
        guard let api else { return }
        do {
            options = try await api.aiModels()
        } catch {
            // The web API has logged why. Requests still carry the saved choice.
        }
    }

    /// The server refused the model (it was switched off): back to Embel's default, so trying again
    /// works, and the list is read again.
    func drop(using api: EmbelWebAPI) async {
        choose(AIModelOption.defaultId)
        await load(using: api)
    }

    #if DEBUG
    /// The made-up account's models (`-EmbelDebugSample YES`).
    private static let sample = [
        AIModelOption(
            id: AIModelOption.defaultId, name: "Embel default", provider: "OpenAI",
            description: "OpenAI’s GPT models", creditMultiplier: 1
        ),
        AIModelOption(
            id: "claude-haiku-5-5", name: "Claude Haiku 5.5", provider: "Anthropic",
            description: "Quickest replies", creditMultiplier: 1
        ),
        AIModelOption(
            id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6", provider: "Anthropic",
            description: "Balanced for most brands", creditMultiplier: 1
        ),
        AIModelOption(
            id: "claude-opus-5-6", name: "Claude Opus 5.6", provider: "Anthropic",
            description: "Most thoughtful", creditMultiplier: 2
        ),
    ]
    #endif
}
