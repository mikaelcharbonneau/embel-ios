import SwiftUI

/// The brand so far: the idea and what the person has chosen at each step, read from the
/// conversation's answered turns. Shown beside the conversation on a wide screen.
struct BrandSoFarView: View {
    let conversation: BrandConversation?

    private struct Part: Identifiable {
        let id: String
        let title: String
        let lines: [String]
    }

    private static let titles = [
        "competitors": "Competitors", "audience": "Audience", "positioning": "Positioning",
        "personality": "Personality", "slogan": "Slogan",
    ]

    /// The person's first message is the idea they started from.
    private var idea: String? {
        for case .user(_, let text) in conversation?.items ?? [] { return text }
        return nil
    }

    /// One part per answered question, in the order they were answered: the labels of the options chosen.
    private var parts: [Part] {
        var parts: [Part] = []
        for case .turn(let turn) in conversation?.items ?? [] {
            guard let chosen = turn.chosenOptionIds, let options = turn.reply?.options else { continue }
            let labels = options.filter { chosen.contains($0.id) }.map(\.label)
            guard !labels.isEmpty else { continue }
            parts.append(Part(id: turn.id, title: Self.titles[turn.stage] ?? turn.stage.capitalized, lines: labels))
        }
        return parts
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s5) {
                Text("The brand so far")
                    .font(.embelTitleMedium)
                    .foregroundStyle(Tokens.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                if let idea {
                    card("Idea", lines: [idea])
                }
                ForEach(parts) { part in
                    card(part.title, lines: part.lines)
                }
                if conversation != nil, parts.isEmpty {
                    Text("Your choices will collect here as you answer.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            // The conversation's own padding, so the first lines of the two panes line up.
            .padding(.horizontal, Tokens.Space.s6)
            .padding(.vertical, Tokens.Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Palette.bgCanvas)
    }

    private func card(_ title: String, lines: [String]) -> some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: Tokens.Space.s2) {
            Text(title)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
            ForEach(lines, id: \.self) { line in
                Text(line)
                    .font(.embelBody)
                    .foregroundStyle(Tokens.Palette.text)
            }
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
        .accessibilityElement(children: .combine)
    }
}
