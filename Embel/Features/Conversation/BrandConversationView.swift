import SwiftUI

/// A brand's conversation with Embel. For now it covers the first step: the person's idea, then
/// competitor research and the competitors Embel found.
struct BrandConversationView: View {
    @State var model: BrandConversationModel
    var title: String = "New brand"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                StepHeader(step: "Strategy", substep: "Competitors")
                if let prompt = model.prompt {
                    UserBubble(text: prompt)
                }
                content
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: 792, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.run() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .saving:
            Working(text: "Saving your brand…")
        case .loading:
            Working(text: "Loading…")
        case .researching:
            Working(text: "Researching competitors. This usually takes a minute or two.")
        case .answered(let reply):
            ReplyView(reply: reply)
        case .idle:
            Card {
                Text("Embel hasn’t researched competitors for this brand yet. Continue this brand in Embel on the web.")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                EmbelErrorMessage(text: message)
                Button("Try again") { Task { await model.run() } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        }
    }
}

private struct StepHeader: View {
    let step: String
    let substep: String

    var body: some View {
        Text("\(step) · \(substep)")
            .font(.embelSmall)
            .foregroundStyle(Tokens.Palette.textMuted)
    }
}

private struct UserBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.embelBody)
            .foregroundStyle(Tokens.Palette.text)
            .padding(Tokens.Space.s3)
            .background(
                Tokens.Palette.bgSunken,
                in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You: \(text)")
    }
}

private struct Working: View {
    let text: String

    var body: some View {
        HStack(spacing: Tokens.Space.s3) {
            ProgressView()
            Text(text)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ReplyView: View {
    let reply: GuidedReply

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s4) {
            Text(reply.message)
                .font(.embelBody)
                .foregroundStyle(Tokens.Palette.text)
            if let question = reply.question {
                Text(question)
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
            }
            ForEach(reply.options ?? []) { option in
                OptionCard(option: option)
            }
            if !(reply.options ?? []).isEmpty {
                Text("Choosing from your iPhone is coming next. For now, pick your answer in Embel on the web.")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
        }
    }
}

private struct OptionCard: View {
    let option: GuidedOption

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(option.label)
                        .font(.embelTitleSmall)
                        .foregroundStyle(Tokens.Palette.text)
                    Spacer()
                    if option.recommended {
                        Text("Recommended")
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }
                Text(option.description)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                if let host = option.displayURL, let link = option.payload?.url, let url = URL(string: link),
                   url.scheme == "https" || url.scheme == "http" {
                    Link(destination: url) {
                        Text(host)
                            .font(.embelSmall)
                            .underline()
                    }
                    .foregroundStyle(Tokens.Palette.text)
                }
            }
        }
    }
}

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(Tokens.Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Tokens.Palette.bgPaper,
                in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                    .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
            )
    }
}
