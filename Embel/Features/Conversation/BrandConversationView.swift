import SwiftUI

/// A brand's conversation with Embel: the person's messages, Embel's replies, and the open
/// question with its options. Single-choice questions answer in one tap; multiple-choice
/// questions use Send, as on the web.
struct BrandConversationView: View {
    @State var model: BrandConversationModel
    var title: String = "New brand"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                    content
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: 792, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: model.conversation?.items.count) {
                withAnimation { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle(model.conversation?.title ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.run() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .saving:
            if let prompt = model.prompt { UserBubble(text: prompt) }
            Working(text: "Saving your brand…")
        case .loading:
            if let prompt = model.prompt { UserBubble(text: prompt) }
            Working(text: "Loading…")
        case .failed(let message):
            if let prompt = model.prompt { UserBubble(text: prompt) }
            EmbelErrorMessage(text: message)
            retry
        case .ready:
            if let conversation = model.conversation {
                ForEach(conversation.items) { item in
                    switch item {
                    case .user(_, let text):
                        UserBubble(text: text)
                    case .turn(let turn):
                        TurnView(turn: turn, isOpen: conversation.open?.turnId == turn.id, model: model)
                    }
                }
                footer(conversation)
            }
        }
    }

    private var retry: some View {
        Button("Try again") { Task { await model.run() } }
            .buttonStyle(EmbelButtonStyle(variant: .secondary))
            .fixedSize()
    }

    @ViewBuilder private func footer(_ conversation: BrandConversation) -> some View {
        if let error = model.actionError {
            EmbelErrorMessage(text: error)
        }
        if conversation.open == nil {
            Note(text: conversation.stage == nil
                ? "This brand’s conversation hasn’t started yet. Continue it in Embel on the web."
                : "Strategy and personality are set. Next comes your brand’s name; naming from your iPhone is coming, so continue in Embel on the web for now.")
        }
    }
}

/// One of Embel's turns: its progress, its reply, and its options.
private struct TurnView: View {
    let turn: BrandConversation.Turn
    let isOpen: Bool
    let model: BrandConversationModel

    private static let stepNames = [
        "competitors": "Strategy · Competitors", "audience": "Strategy · Audience",
        "positioning": "Strategy · Positioning", "personality": "Voice · Personality", "slogan": "Voice · Slogan",
    ]
    private static let workingText = [
        "competitors": "Researching competitors. This usually takes a minute or two.",
        "audience": "Working out who this brand is for…",
        "positioning": "Writing positioning options…",
        "personality": "Shaping personality directions…",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            Text(Self.stepNames[turn.stage] ?? turn.stage.capitalized)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
            switch turn.status {
            case .working:
                Working(text: Self.workingText[turn.stage] ?? "Embel is working…")
            case .notStarted:
                if isOpen {
                    if model.sending {
                        Working(text: "Asking Embel…")
                    } else {
                        Button("Ask Embel") { Task { await model.ask() } }
                            .buttonStyle(EmbelButtonStyle())
                            .fixedSize()
                    }
                }
            case .failed:
                Note(text: "This step didn’t finish, and its credits were returned. Open this brand in Embel on the web to try it again.")
            case .answered:
                if let reply = turn.reply { replyBody(reply) }
            }
        }
    }

    @ViewBuilder private func replyBody(_ reply: GuidedReply) -> some View {
        Text(reply.message)
            .font(.embelBody)
            .foregroundStyle(Tokens.Palette.text)
        if let question = reply.question {
            Text(question)
                .font(.embelTitleSmall)
                .foregroundStyle(Tokens.Palette.text)
        }
        let options = reply.options ?? []
        if let chosen = turn.chosenOptionIds {
            // Answered: show what was chosen.
            ForEach(options.filter { chosen.contains($0.id) }) { option in
                OptionCard(option: option, selected: true)
            }
        } else if isOpen, !options.isEmpty {
            let single = reply.selectionMode == "single"
            ForEach(options) { option in
                Button {
                    if single {
                        Task { await model.answer(turn: turn, optionIds: [option.id]) }
                    } else if model.ticked.contains(option.id) {
                        model.ticked.remove(option.id)
                    } else {
                        model.ticked.insert(option.id)
                    }
                } label: {
                    OptionCard(option: option, selected: model.ticked.contains(option.id))
                }
                .buttonStyle(.plain)
                .disabled(model.sending)
                .accessibilityAddTraits(model.ticked.contains(option.id) ? .isSelected : [])
            }
            if model.sending {
                Working(text: "Saving your answer…")
            } else if !single {
                Button("Send") {
                    // Sent in the order Embel listed them.
                    let ids = options.map(\.id).filter(model.ticked.contains)
                    Task { await model.answer(turn: turn, optionIds: ids) }
                }
                .buttonStyle(EmbelButtonStyle())
                .disabled(model.ticked.isEmpty)
            }
        }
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

private struct Note: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.embelSmall)
            .foregroundStyle(Tokens.Palette.textMuted)
    }
}

private struct OptionCard: View {
    let option: GuidedOption
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                Text(option.label)
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
                if option.recommended {
                    Text("Recommended")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                Text(option.description)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .multilineTextAlignment(.leading)
                if let host = option.displayURL {
                    Text(host)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.text)
                }
            }
            Spacer(minLength: 0)
            if selected {
                Image(systemName: "checkmark")
                    .font(.embelLabel)
                    .foregroundStyle(Tokens.Palette.text)
                    .accessibilityHidden(true)
            }
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(
            shape.strokeBorder(
                selected ? Tokens.Palette.borderSelected : Tokens.Palette.border,
                lineWidth: Tokens.Size.border
            )
        )
        .contentShape(shape)
    }
}
