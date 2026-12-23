import SwiftUI

/// A brand's conversation with Embel: the person's messages, Embel's replies, and the open
/// question with its options. Single-choice questions answer in one tap; multiple-choice
/// questions use Send, as on the web.
struct BrandConversationView: View {
    @State var model: BrandConversationModel
    var title: String = "New brand"
    @State private var reply = ""
    @FocusState private var replyFocused: Bool
    /// Library pictures waiting to be sent with the reply.
    @State private var attached: [AttachedPicture] = []
    @State private var choosingPictures = false
    /// How many more files the brand holds, read when the picker opens.
    @State private var brandRoom = AttachmentLimits.maxFiles
    /// Why the picker did not open (the brand is full).
    @State private var attachNote: String?
    /// Set beside the iPad sidebar.
    @Environment(PadChrome.self) private var pad: PadChrome?
    @Environment(AppModel.self) private var app
    /// The conversation shows its end, so new content is followed (otherwise Jump to latest shows).
    @State private var atEnd = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        panes
        .navigationTitle(name)
        .inlineBarTitle()
        .modifier(BrandHeader(name: name, step: JourneyStep.label(stage: model.conversation?.stage)))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Section("Step \(step.number) of \(JourneyStep.allCases.count)") {
                        ForEach(JourneyStep.allCases, id: \.self) { item in
                            Label(item.name, systemImage: item.number < step.number ? "checkmark" : item.symbol)
                        }
                    }
                } label: {
                    if let pad, pad.layout != .drawer {
                        // The iPad bar has room for the words.
                        Text("Step \(step.number) of \(JourneyStep.allCases.count)")
                    } else {
                        Label("Step \(step.number) of \(JourneyStep.allCases.count)", systemImage: step.symbol)
                    }
                }
            }
            // Where the panel is not beside the conversation, this button opens it over it.
            if overlaysPanel {
                ToolbarItem(placement: .primaryAction) {
                    Button { pad?.panelOpen.toggle() } label: {
                        Label("The brand so far", systemImage: "sidebar.right")
                    }
                }
            }
        }
        .task { await model.run() }
        .task { await app.aiModels.load(using: app.backend?.webAPI) }
        // Something the person asked for could not be done; the message is by the reply box.
        .onChange(of: model.actionError) { _, message in
            if message != nil { Haptics.play(.failure) }
        }
        // The iPad sidebar narrows to its icon rail while a brand is open.
        .onAppear { pad?.brandOpened() }
        .onDisappear { pad?.brandClosed() }
    }

    private var overlaysPanel: Bool { pad?.layout == .rail || pad?.layout == .drawer }

    /// On a wide screen (iPhone Duo's inner display) the conversation sits beside the brand so far,
    /// and the system keeps both clear of the fold. On a phone-width screen it is the conversation alone.
    @ViewBuilder private var panes: some View {
        if pad != nil {
            PadBrandPanes { chat } panel: { BrandSoFarView(conversation: model.conversation) }
        } else {
            #if os(iOS)
            if #available(iOS 27.1, *) {
                ArrangementView {
                    chat
                } secondary: {
                    BrandSoFarView(conversation: model.conversation)
                }
                .arrangementViewStyle(.split.axes(.horizontal))
                .background(Tokens.Palette.bgCanvas)
            } else {
                chat
            }
            #else
            chat
            #endif
        }
    }

    private var chat: some View {
        // The page's visible height, so options pinned above the reply box can be kept to a share of it.
        GeometryReader { page in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                        content
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, Tokens.Space.s6)
                    .padding(.vertical, Tokens.Space.s3)
                    .frame(maxWidth: 792, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .modifier(OpensAtLatest())
                .modifier(FollowsEnd(atEnd: $atEnd))
                // When the conversation gains a part or its newest part changes (a message sent, Embel's
                // reply arriving), bring the start of that part into view, so a long reply is read from
                // its top. Only while the person is at the end: someone reading higher up stays there
                // and gets Jump to latest.
                .onChange(of: followKey) { _, _ in
                    guard atEnd, let last = model.conversation?.items.last else { return }
                    withAnimation { proxy.scrollTo(last.id, anchor: .top) }
                }
                .overlay(alignment: .bottom) {
                    if !atEnd, model.phase == .ready {
                        JumpToLatest {
                            withAnimation { proxy.scrollTo("end", anchor: .bottom) }
                        }
                    }
                }
                .animation(.snappy(duration: 0.2), value: atEnd)
            }
            .background(Tokens.Palette.bgCanvas)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                answerBar(optionsLimit: page.size.height * PinnedOptions.share)
            }
        }
    }

    /// What changes when there is something new to follow: the newest part, and how far it is.
    private var followKey: String {
        guard let last = model.conversation?.items.last else { return "" }
        if case .turn(let turn) = last { return "\(last.id):\(turn.status.rawValue)" }
        return last.id
    }

    private var name: String { model.conversation?.title ?? title }
    private var step: JourneyStep { JourneyStep(stage: model.conversation?.stage) }

    /// The reply box, at the bottom of the page for as long as the conversation has started. The
    /// choices ticked in a multiple-choice question are sent from the same surface, above the field.
    /// On a regular iPhone the open question's options sit here too, right above the reply box.
    @ViewBuilder private func answerBar(optionsLimit: CGFloat) -> some View {
        if model.phase == .ready, let conversation = model.conversation, conversation.stage != nil {
            VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                PinnedOptions(conversation: conversation, model: model, limit: optionsLimit)
                if model.sending { ShimmerText(text: model.filesStatus ?? "Sending…") }
                EmbelComposer(
                    text: $reply,
                    placeholder: "Reply in your own words, or ask a question…",
                    label: "Reply to Embel",
                    enabled: !model.working,
                    focused: $replyFocused,
                    onAttach: { choosePictures() },
                    attachEnabled: AttachmentLimits.room(held: attached) > 0,
                    models: app.aiModels,
                    onSend: sendReply
                ) {
                    choicesToSend(conversation)
                    AttachmentChips(pictures: attached, enabled: !model.working) { picture in
                        attached.removeAll { $0.id == picture.id }
                    }
                    if let attachNote {
                        Text(attachNote)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                            .padding([.horizontal, .top], Tokens.Space.s2)
                    }
                }
            }
            .sheet(isPresented: $choosingPictures) {
                LibraryPickerView(
                    room: min(AttachmentLimits.room(held: attached), max(0, brandRoom - attached.count)),
                    held: Set(attached.map(\.assetId)),
                heldNames: Set(attached.map(\.name)),
                    names: [:]
                ) { pictures in
                    attached.append(contentsOf: pictures.prefix(AttachmentLimits.room(held: attached)))
                }
            }
            .frame(maxWidth: 792 - 2 * Tokens.Space.s6, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Space.s6)
            .padding(.top, Tokens.Space.s3)
            .padding(.bottom, Tokens.Space.s3)
            .background(Tokens.Palette.bgCanvas)
            // A hairline where the conversation scrolls under the reply box.
            .overlay(alignment: .top) {
                Rectangle().fill(Tokens.Palette.border).frame(height: Tokens.Size.border)
            }
            .animation(.snappy(duration: 0.2), value: model.ticked.isEmpty)
        }
    }

    /// Send for a multiple-choice question: the count, and one button, on top of the reply field. It
    /// appears with the first choice ticked; until then the cards' own boxes say what to do.
    @ViewBuilder private func choicesToSend(_ conversation: BrandConversation) -> some View {
        if let turn = conversation.choiceTurn, let guided = turn.reply, guided.selectionMode != "single",
           let options = guided.options, !options.isEmpty, !model.ticked.isEmpty {
            Button(sendChoicesTitle) {
                // Sent in the order Embel listed them.
                let ids = options.map(\.id).filter(model.ticked.contains)
                Haptics.play(.send)
                Task { await model.answer(turn: turn, optionIds: ids) }
            }
            .buttonStyle(EmbelButtonStyle())
            .disabled(model.working)
            .padding([.horizontal, .top], Tokens.Space.s2)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var sendChoicesTitle: String {
        model.ticked.count == 1 ? "Send 1 choice" : "Send \(model.ticked.count) choices"
    }

    /// Opens the Library to choose pictures, once it is known how many more files the brand holds.
    private func choosePictures() {
        attachNote = nil
        Task {
            // A brand holds 5 files in all, counting those added before.
            brandRoom = await model.fileRoom() ?? AttachmentLimits.maxFiles
            if brandRoom - attached.count > 0 {
                choosingPictures = true
            } else {
                attachNote = "This brand already has \(AttachmentLimits.maxFiles) files, the most it can hold."
            }
        }
    }

    private func sendReply() {
        let text = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !model.working else { return }
        replyFocused = false
        let pictures = attached
        Task {
            await model.send(text: text, attachments: pictures, filesAdded: {
                // They belong to the brand now; only what was sent leaves the box.
                attached.removeAll { picture in pictures.contains { $0.id == picture.id } }
            }) {
                // Only what was sent is cleared; anything typed since stays.
                if reply.trimmingCharacters(in: .whitespacesAndNewlines) == text { reply = "" }
            }
        }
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
                let earlier = StepLabel.previousStages(in: conversation.items)
                ForEach(conversation.items) { item in
                    Group {
                        switch item {
                        case .user(_, let text):
                            UserBubble(text: text)
                        case .turn(let turn):
                        TurnView(
                            turn: turn,
                            open: conversation.open?.turnId == turn.id ? conversation.open : nil,
                            canChoose: conversation.choiceTurnId == turn.id,
                            showsStep: StepLabel.isShown(
                                stage: turn.stage,
                                previousStage: earlier[turn.id] ?? nil,
                                currentStage: conversation.stage
                            ),
                            model: model
                        )
                        }
                    }
                    // New parts slide in a little as they arrive.
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 8)))
                }
                .animation(reduceMotion ? nil : Tokens.Motion.enter, value: conversation.items.map(\.id))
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
        if let error = model.feedbackError {
            Note(text: error)
        }
        if conversation.open == nil {
            Note(text: conversation.stage == nil
                ? "This brand’s conversation hasn’t started yet. Continue it in Embel on the web."
                : "Strategy and personality are set. Next comes your brand’s name; naming from your \(Platform.deviceName) is coming, so continue in Embel on the web for now. You can still ask Embel a question here.")
        }
    }
}

/// One of Embel's turns: its progress, its reply, and its options.
private struct TurnView: View {
    let turn: BrandConversation.Turn
    /// Set when this is the turn that waits for Embel or for the person.
    let open: BrandConversation.OpenTurn?
    /// Its options can still be answered.
    let canChoose: Bool
    /// Earlier steps keep their label; the current one is named in the page's header.
    let showsStep: Bool
    let model: BrandConversationModel
    /// On a regular iPhone the options still to answer sit above the reply box, not in the conversation.
    @Environment(\.pinsOptions) private var pinsOptions
    /// When this turn was first seen working here, for the thinking panel's timer.
    @State private var since = Date.now

    private var isOpen: Bool { open != nil }
    /// A typed reply is read by Embel, whatever the step: say that, not the step's own work.
    private var workingText: String {
        if open?.kind.hasSuffix("reformulate") == true { return "Reading your reply…" }
        return Self.workingText[turn.stage] ?? "Embel is working…"
    }

    private static let workingText = [
        "competitors": "Researching competitors. This usually takes a minute or two.",
        "audience": "Working out who this brand is for…",
        "positioning": "Writing positioning options…",
        "personality": "Shaping personality directions…",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            if showsStep {
                Text(JourneyStep.label(stage: turn.stage))
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
            switch turn.status {
            case .working:
                ThinkingPanel(live: true, label: workingText, startedAt: since, parts: turn.thoughts ?? [])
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
                ThinkingPanel(live: false, seconds: turn.thoughtSeconds, parts: turn.thoughts ?? [])
                Note(text: "This step didn’t finish, and its credits were returned.")
                if model.canRetry(turn) {
                    Button("Try again") { Task { await model.retry(turn) } }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .disabled(model.working)
                        .fixedSize()
                }
            case .answered:
                ThinkingPanel(live: false, seconds: turn.thoughtSeconds, parts: turn.thoughts ?? [])
                if let reply = turn.reply {
                    replyBody(reply)
                    ReplyActions(
                        text: [reply.message, reply.question].compactMap { $0 }.joined(separator: "\n\n"),
                        rating: model.rating(of: turn),
                        onRate: { thumb in Task { await model.rate(turn, thumb) } },
                        onRetry: model.canRetry(turn) ? { Task { await model.retry(turn) } } : nil,
                        retryDisabled: model.working
                    )
                }
            }
        }
    }

    @ViewBuilder private func replyBody(_ reply: GuidedReply) -> some View {
        // A reply that arrived while the conversation was open appears word by word, once.
        RevealText(text: reply.message, animate: model.arrived.contains(turn.id))
        if let question = reply.question {
            Text(question)
                .font(.embelTitleSmall)
                .foregroundStyle(Tokens.Palette.text)
        }
        let options = reply.options ?? []
        if let chosen = turn.chosenOptionIds {
            // Answered: show what was chosen.
            ForEach(options.filter { chosen.contains($0.id) }) { option in
                OptionCard(option: option, selected: true, mode: .answered)
            }
        } else if canChoose, !options.isEmpty, !pinsOptions {
            // Each card takes the same entrance, so they arrive as one block behind the reply.
            Group { OptionButtons(turn: turn, reply: reply, options: options, model: model) }
                .arrivesAfterReply(model.arrived.contains(turn.id))
        }
    }
}

/// The options of the question that waits for an answer: one tap answers a single-choice question,
/// and a multiple-choice question ticks, then sends from the reply box.
private struct OptionButtons: View {
    let turn: BrandConversation.Turn
    let reply: GuidedReply
    let options: [GuidedOption]
    let model: BrandConversationModel

    var body: some View {
        let single = reply.selectionMode == "single"
        ForEach(options) { option in
            Button {
                if single {
                    // One tap answers, so it feels like Send.
                    Haptics.play(.send)
                    Task { await model.answer(turn: turn, optionIds: [option.id]) }
                } else if model.ticked.contains(option.id) {
                    Haptics.play(.selection)
                    model.ticked.remove(option.id)
                } else {
                    Haptics.play(.selection)
                    model.ticked.insert(option.id)
                }
            } label: {
                OptionCard(
                    option: option,
                    selected: model.ticked.contains(option.id),
                    mode: single ? .sendsOnTap : .tick
                )
            }
            .buttonStyle(.plain)
            .disabled(model.working)
            .accessibilityAddTraits(model.ticked.contains(option.id) ? .isSelected : [])
        }
    }
}

/// The open question's options, pinned right above the reply box on a regular iPhone. A long list
/// scrolls by itself, so the conversation and the reply box both stay on screen.
private struct PinnedOptions: View {
    /// The most of the page's height the options may take.
    static let share: CGFloat = 0.4

    let conversation: BrandConversation
    let model: BrandConversationModel
    let limit: CGFloat
    @Environment(\.pinsOptions) private var pinsOptions

    var body: some View {
        if pinsOptions, let turn = conversation.choiceTurn, turn.chosenOptionIds == nil,
           let reply = turn.reply, let options = reply.options, !options.isEmpty {
            let list = VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                OptionButtons(turn: turn, reply: reply, options: options, model: model)
            }
            // The reply bar's hairline runs above them, so they read as part of the reply box, not the conversation.
            // As tall as its options when they fit, a scrolling list when they do not.
            ViewThatFits(in: .vertical) {
                list
                ScrollView { list }
            }
            .frame(maxHeight: max(limit, Tokens.Size.control * 2))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(reply.question ?? "Options")
            // The next question's options are a new arrival, not these ones changing.
            .arrivesAfterReply(model.arrived.contains(turn.id))
            .id(turn.id)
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
        ShimmerText(text: text)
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
    /// How the card answers: ticked then sent, sent with one tap, or already sent.
    enum Mode { case tick, sendsOnTap, answered }

    let option: GuidedOption
    let selected: Bool
    let mode: Mode

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.s2) {
                    Text(option.label)
                        .font(.embelTitleSmall)
                        .foregroundStyle(Tokens.Palette.text)
                        .multilineTextAlignment(.leading)
                    if option.recommended { RecommendedTag() }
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
            indicator
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)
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
        .animation(.snappy(duration: 0.15), value: selected)
    }

    /// A box to tick when several can be chosen, a chevron when one tap sends, a check once sent.
    @ViewBuilder private var indicator: some View {
        switch mode {
        case .tick:
            Image(systemName: selected ? "checkmark.square.fill" : "square")
                .font(.title3.weight(.light))
                .foregroundStyle(selected ? Tokens.Palette.accent : Tokens.Palette.borderControl)
                .contentTransition(.symbolEffect(.replace))
        case .sendsOnTap:
            Image(systemName: "chevron.right")
                .font(.embelSmall.weight(.semibold))
                .foregroundStyle(Tokens.Palette.borderStrong)
        case .answered:
            Image(systemName: "checkmark")
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
        }
    }
}

/// "Recommended", as a small flat tag beside an option's name.
private struct RecommendedTag: View {
    var body: some View {
        Text("Recommended")
            .font(.embelCaption.weight(.medium))
            .foregroundStyle(Tokens.Palette.textMuted)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Tokens.Palette.bgSunken,
                in: RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous)
            )
            .fixedSize()
    }
}

/// When a turn names its step ("Strategy · Competitors") above itself.
enum StepLabel {
    /// Decides whether a turn shows its step label.
    ///
    /// - `stage`: this turn's interview stage, such as "competitors".
    /// - `previousStage`: the stage of Embel's turn just before it, or nil for the first turn.
    /// - `currentStage`: the stage the brand is at now, already named in the pinned header.
    static func isShown(stage: String, previousStage: String?, currentStage: String?) -> Bool {
        // The step the brand is at now is named by the pinned header; the newest turn scrolls to
        // just under it, so a label there would say the same thing twice.
        if stage == currentStage { return false }
        // An earlier step is named once, where it begins: later turns of it stay quiet.
        return stage != previousStage
    }

    /// For each of Embel's turns, the stage of Embel's turn before it (nil for the first).
    static func previousStages(in items: [BrandConversation.Item]) -> [String: String?] {
        var result: [String: String?] = [:]
        var last: String?
        for case .turn(let turn) in items {
            result[turn.id] = last
            last = turn.stage
        }
        return result
    }
}

/// The four steps of the brand journey, and where an interview stage sits in them.
enum JourneyStep: Int, CaseIterable {
    case strategy = 1, voice, identity, assets

    var number: Int { rawValue }

    var name: String {
        switch self {
        case .strategy: "Strategy"
        case .voice: "Voice"
        case .identity: "Identity"
        case .assets: "Assets"
        }
    }

    /// A numbered circle, so the bar shows the step at a glance.
    var symbol: String { "\(rawValue).circle" }

    private static let parts = [
        "competitors": "Competitors", "audience": "Audience", "positioning": "Positioning",
        "personality": "Personality", "slogan": "Slogan",
    ]

    /// The interview covers Strategy and the start of Voice; once it is complete, Name is next.
    init(stage: String?) {
        switch stage {
        case "personality", "slogan", "complete": self = .voice
        default: self = .strategy
        }
    }

    /// "Strategy · Competitors", as the web app names a step and its part.
    static func label(stage: String?) -> String {
        guard let stage else { return "Strategy" }
        if stage == "complete" { return "Voice · Name" }
        let step = JourneyStep(stage: stage)
        return Self.parts[stage].map { "\(step.name) · \($0)" } ?? step.name
    }
}

/// The brand's name and where it is in the journey. On a regular iPhone they sit in the top bar,
/// between Back and the step menu, with the step in small text under the name. On iPhone Duo the
/// system draws the bar's buttons down the side and there is no middle of the bar, so they are pinned
/// at the top left of the page while the conversation scrolls under them. On Mac the window's title
/// is the name, and the step is the small line the window shows beside it.
private struct BrandHeader: ViewModifier {
    let name: String
    let step: String
    @State private var hinged = DeviceHingeState.found

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .navigationSubtitle(step)
            .environment(\.pinsOptions, true)
        #else
        content
            .toolbar {
                if !hinged {
                    ToolbarItem(placement: .principal) { lines(alignment: .center) }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if hinged {
                    lines(alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Tokens.Space.s6)
                        .padding(.vertical, Tokens.Space.s2)
                        .background(Tokens.Palette.bgCanvas)
                }
            }
            // The pinned lines stand in for the bar's own title, which would show the name twice.
            .modifier(BarTitleRemoved(active: hinged))
            .environment(\.pinsOptions, !hinged)
            .onHingeFound { hinged = $0 }
        #endif
    }

    private func lines(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(name)
                .font(.embelTitleSmall)
                .foregroundStyle(Tokens.Palette.text)
            Text(step)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct BarTitleRemoved: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.toolbar(removing: active ? .title : nil)
        } else {
            content
        }
    }
}

/// With the options pinned above the reply box, a brand opens on its latest part: the open
/// question, right above its options. Elsewhere it opens at the top, as before.
private struct OpensAtLatest: ViewModifier {
    @Environment(\.pinsOptions) private var pinsOptions

    func body(content: Content) -> some View {
        content.defaultScrollAnchor(pinsOptions ? .bottom : nil)
    }
}

private extension EnvironmentValues {
    /// The open question's options are pinned above the reply box (a regular iPhone), not listed in
    /// the conversation (iPhone Duo).
    @Entry var pinsOptions = false
}
