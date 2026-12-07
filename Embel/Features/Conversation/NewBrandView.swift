import SwiftUI

/// New brand: the person describes their idea, as on the web app's Home. Sending it saves the brand
/// and starts competitor research, with no extra click.
struct NewBrandView: View {
    let api: EmbelWebAPI?
    /// Called when the screen closes, so the list can show the new brand.
    var onClose: () -> Void

    @State private var prompt = ""
    @State private var started: BrandConversationModel?
    @FocusState private var focused: Bool

    private static let examples = ["A neighborhood coffee shop", "A skincare studio", "An independent magazine"]

    var body: some View {
        NavigationStack {
            Group {
                if let started {
                    BrandConversationView(model: started)
                } else {
                    composer
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(started == nil ? "Cancel" : "Done", action: onClose)
                }
            }
        }
    }

    private var trimmed: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var composer: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                Text("What are you building?")
                    .font(.embelTitleLarge)
                    .foregroundStyle(Tokens.Palette.text)
                    .accessibilityAddTraits(.isHeader)

                TextField("An idea you can’t stop thinking about…", text: $prompt, axis: .vertical)
                    .lineLimit(4...10)
                    .font(.embelBody)
                    .foregroundStyle(Tokens.Palette.text)
                    .focused($focused)
                    .padding(Tokens.Space.s3)
                    .background(
                        Tokens.Palette.bgPaper,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                            .strokeBorder(Tokens.Palette.borderControl, lineWidth: Tokens.Size.border)
                    )

                VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                    Text("Or start from an example")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                    ForEach(Self.examples, id: \.self) { example in
                        Button(example) { prompt = example }
                            .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    }
                }

                Button("Start brand") { send() }
                    .buttonStyle(EmbelButtonStyle())
                    .disabled(trimmed.isEmpty || trimmed.count > 12_000)
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle("New brand")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focused = true }
    }

    private func send() {
        guard !trimmed.isEmpty, started == nil else { return }
        focused = false
        // One model per send: its request key keeps retries from making a second brand.
        started = BrandConversationModel(prompt: trimmed, api: api)
    }
}
