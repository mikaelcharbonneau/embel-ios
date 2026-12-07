import Foundation

/// A run the server accepted (`/api/projects/{id}/generations`). The app only needs to know it exists;
/// its progress and result come with the conversation.
struct GenerationRun: Decodable, Hashable {
    let id: String
}

/// A brand's conversation as the server assembles it for the app (`/api/app/brands/{id}/conversation`).
struct BrandConversation: Decodable, Hashable {
    let projectId: String
    let title: String
    let revision: Int
    /// The interview's open step, "complete" after the last one, or nil before it has started.
    let stage: String?
    let items: [Item]
    let open: OpenTurn?

    /// The turn that waits for Embel or for the person, with what to send to ask Embel for it.
    struct OpenTurn: Decodable, Hashable {
        let turnId: String
        let kind: String
        let inputRevision: Int
        let idempotencyKey: String
    }

    enum Item: Decodable, Hashable, Identifiable {
        case user(id: String, text: String)
        case turn(Turn)

        var id: String {
            switch self {
            case .user(let id, _): "user-\(id)"
            case .turn(let turn): "turn-\(turn.id)"
            }
        }

        private enum CodingKeys: String, CodingKey { case kind, id, text }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if try container.decode(String.self, forKey: .kind) == "user" {
                self = .user(
                    id: try container.decode(String.self, forKey: .id),
                    text: try container.decode(String.self, forKey: .text)
                )
            } else {
                self = .turn(try Turn(from: decoder))
            }
        }
    }

    struct Turn: Decodable, Hashable {
        enum Status: String, Decodable { case notStarted = "not_started", working, failed, answered }
        let id: String
        let stage: String
        let status: Status
        let reply: GuidedReply?
        /// The options the person chose under this turn, once they answered it.
        let chosenOptionIds: [String]?
    }

    var openTurn: Turn? {
        guard let open else { return nil }
        for case .turn(let turn) in items where turn.id == open.turnId { return turn }
        return nil
    }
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
