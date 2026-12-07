import SwiftUI

/// Home: the person describes their idea in the prompt box at the bottom. Sending it saves the
/// brand and starts competitor research, with no extra click, as the web app's Home does.
struct HomeView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @State private var prompt = ""
    @State private var started: StartedConversation?
    @FocusState private var focused: Bool

    /// The web app's examples (`homeExamples`): the chip shows the title and fills the description.
    private static let examples: [(title: String, description: String)] = [
        (
            "A neighborhood coffee shop",
            "A neighborhood coffee shop serving carefully sourced coffee and simple seasonal food. A welcoming everyday place for people who live and work nearby."
        ),
        (
            "A skincare studio",
            "An independent skincare studio offering thoughtful personal treatments and a small range of gentle products. The brand should feel calm, knowledgeable, and approachable."
        ),
        (
            "An independent magazine",
            "An independent magazine about the people shaping everyday culture, with original photography and long-form stories. It should feel curious, thoughtful, and distinctive."
        ),
    ]

    private var trimmed: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !trimmed.isEmpty && trimmed.count <= 12_000 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Tokens.Space.s5) {
                    Text("Your next brand starts here.")
                        .font(.title.weight(.medium))
                        .foregroundStyle(Tokens.Palette.text)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    VStack(spacing: Tokens.Space.s2) {
                        ForEach(Self.examples, id: \.title) { example in
                            Button(example.title) { prompt = example.description }
                                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                                .fixedSize()
                        }
                    }
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .containerRelativeFrame(.vertical, alignment: .center)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Tokens.Palette.bgCanvas)
            .safeAreaInset(edge: .bottom) { composer }
            .toolbar { MenuToolbarItem(shell: shell) }
            .navigationDestination(item: $started) { conversation in
                BrandConversationView(model: conversation.model)
            }
            .onChange(of: started) { _, now in
                // Back from a brand started here: the lists should know it.
                if now == nil { Task { await shell.reload(using: app.backend) } }
            }
        }
    }

    private var composer: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        return HStack(alignment: .bottom, spacing: Tokens.Space.s2) {
            TextField("An idea you can’t stop thinking about…", text: $prompt, axis: .vertical)
                .lineLimit(1...6)
                .font(.embelBody)
                .foregroundStyle(Tokens.Palette.text)
                .focused($focused)
                .padding(.vertical, Tokens.Space.s2)
                .accessibilityLabel("Describe your idea")
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.embelLabel)
                    .frame(width: 36, height: 36)
                    .foregroundStyle(canSend ? Tokens.Palette.onAccent : Tokens.Palette.textMuted)
                    .background(
                        canSend ? Tokens.Palette.accent : Tokens.Palette.bgSunken,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                    )
                    .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("Send prompt")
        }
        .padding(.leading, Tokens.Space.s4)
        .padding(.trailing, Tokens.Space.s1)
        .padding(.vertical, Tokens.Space.s1)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.borderControl, lineWidth: Tokens.Size.border))
        .frame(maxWidth: 640)
        .padding(.horizontal, Tokens.Space.s4)
        .padding(.bottom, Tokens.Space.s3)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend, started == nil else { return }
        focused = false
        // One model per send: its request key keeps retries from making a second brand.
        started = StartedConversation(model: BrandConversationModel(prompt: trimmed, api: app.backend?.webAPI))
        prompt = ""
    }
}

/// A brand started from Home, as something a navigation stack can show.
struct StartedConversation: Identifiable, Hashable {
    let id = UUID()
    let model: BrandConversationModel

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
