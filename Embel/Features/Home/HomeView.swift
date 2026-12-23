import SwiftUI

/// Home: the person describes their idea in the prompt box at the bottom. Sending it saves the
/// brand and starts competitor research, with no extra click, as the web app's Home does.
struct HomeView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @State private var prompt = ""
    @State private var started: StartedConversation?
    /// Library pictures waiting to be sent with the prompt.
    @State private var attached: [AttachedPicture] = []
    @State private var choosingPictures = false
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
                    // One even column: the examples read as a set, not three sizes of button.
                    VStack(spacing: Tokens.Space.s2) {
                        ForEach(Self.examples, id: \.title) { example in
                            Button(example.title) { prompt = example.description }
                                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        }
                    }
                    .frame(maxWidth: 300)
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .containerRelativeFrame(.vertical, alignment: .center)
            }
            .scrollDismissesKeyboard(.interactively)
            // Home alone has the tight white grid, as on the web app; it stays still while Home scrolls.
            .background { WhiteGrid().ignoresSafeArea() }
            .safeAreaInset(edge: .bottom) { composer }
            .toolbar { MenuToolbarItem(shell: shell) }
            .navigationDestination(item: $started) { conversation in
                BrandConversationView(model: conversation.model)
            }
            .onChange(of: shell.newBrandRequests) { started = nil }
            // The pictures come from the Library of the workspace that was left.
            .onChange(of: shell.workspaceChanges) {
                attached = []
                choosingPictures = false
            }
            .onChange(of: started) { _, now in
                // Back from a brand started here: the lists should know it.
                if now == nil { Task { await shell.reload(using: app.backend) } }
            }
        }
    }

    private var composer: some View {
        EmbelComposer(
            text: $prompt,
            placeholder: "An idea you can’t stop thinking about…",
            label: "Describe your idea",
            focused: $focused,
            onAttach: { choosingPictures = true },
            attachEnabled: AttachmentLimits.room(held: attached) > 0,
            models: app.aiModels,
            onSend: send
        ) {
            AttachmentChips(pictures: attached) { picture in attached.removeAll { $0.id == picture.id } }
        }
        .task { await app.aiModels.load(using: app.backend?.webAPI) }
        .sheet(isPresented: $choosingPictures) {
            LibraryPickerView(
                room: AttachmentLimits.room(held: attached),
                held: Set(attached.map(\.assetId)),
                heldNames: Set(attached.map(\.name)),
                names: Dictionary(shell.brands.brands.map { ($0.id.lowercased(), $0.name) }, uniquingKeysWith: { first, _ in first })
            ) { pictures in
                attached.append(contentsOf: pictures.prefix(AttachmentLimits.room(held: attached)))
            }
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, Tokens.Space.s4)
        .padding(.bottom, Tokens.Space.s3)
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard canSend, started == nil else { return }
        focused = false
        // One model per send: its request key keeps retries from making a second brand.
        started = StartedConversation(model: BrandConversationModel(
            prompt: trimmed, attachments: attached, api: app.backend?.webAPI, models: app.aiModels
        ))
        prompt = ""
        attached = []
    }
}

/// A brand started from Home, as something a navigation stack can show.
struct StartedConversation: Identifiable, Hashable {
    let id = UUID()
    let model: BrandConversationModel

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
