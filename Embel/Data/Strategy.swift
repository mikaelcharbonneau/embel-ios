import Foundation

/// One AI run in the generation engine (`/api/projects/{id}/generations`).
struct GenerationRun: Decodable, Identifiable, Hashable {
    enum Status: String, Decodable {
        case queued, running, succeeded, failed, cancelled
    }

    let id: String
    let kind: String
    let status: Status
    let errorCode: String?
    let inputRevision: Int?
    let outputs: [Output]

    /// What a run produced. Only the output named "result" is the run's verified answer.
    struct Output: Decodable, Hashable {
        let key: String
        let result: StrategyResult?

        enum CodingKeys: String, CodingKey { case key, output }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            key = try container.decode(String.self, forKey: .key)
            // Outputs of other kinds have other shapes; those are simply not Strategy results.
            result = try? container.decode(StrategyResult.self, forKey: .output)
        }
    }

    var isWorking: Bool { status == .queued || status == .running }

    /// The interview's reply carried by a finished Strategy run, if any.
    var guidance: GuidedReply? {
        guard status == .succeeded else { return nil }
        return outputs.first { $0.key == "result" }?.result?.guidance
    }
}

/// A Strategy run's result (`strategyJobResultSchema` in the web app). The app reads its guidance.
struct StrategyResult: Decodable, Hashable {
    let operation: String
    let guidance: GuidedReply?
}

/// Embel's reply in the brand conversation (`guidedReplySchema` in the web app).
struct GuidedReply: Decodable, Hashable {
    let turnId: String
    let stage: String
    let kind: String
    let message: String
    let question: String?
    let selectionMode: String?
    let options: [GuidedOption]?
}

/// One choice Embel offers: a competitor, an audience, a positioning, a personality or a slogan.
struct GuidedOption: Decodable, Hashable, Identifiable {
    let id: String
    let label: String
    let description: String
    let recommended: Bool
    let recommendationReason: String?
    let payload: Payload?

    /// The fields the app shows from the option's details. Each stage has its own shape; what a
    /// stage does not have is simply absent.
    struct Payload: Decodable, Hashable {
        let name: String?
        let url: String?
        let relevance: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, label, description, recommended, recommendationReason, payload
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decode(String.self, forKey: .label)
        description = try container.decode(String.self, forKey: .description)
        recommended = try container.decode(Bool.self, forKey: .recommended)
        recommendationReason = try container.decodeIfPresent(String.self, forKey: .recommendationReason)
        payload = try? container.decodeIfPresent(Payload.self, forKey: .payload)
    }

    /// The competitor's website without "https://" and "www.", for showing.
    var displayURL: String? {
        guard let url = payload?.url, let host = URL(string: url)?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
