import SwiftUI

/// Create a custom style, as on the web app: pictures from Stock, the Library or the device go on a
/// free-form moodboard; the person says what they like about each one (or the whole board); Build
/// style turns the board into rules, then Preview shows samples. It saves to the workspace as the
/// person works, so closing keeps a draft. On a wide screen the sources sit beside the board; on a
/// phone they open from Add images.
struct StyleStudioView: View {
    let model: StyleStudioModel
    /// Called when the screen should go; true after Save style.
    let onDone: (Bool) -> Void

    @State private var sourcesOpen = false
    @State private var sourceTab: StyleSourceTab = .stock
    @State private var width: CGFloat = 0
    @State private var closing = false
    @State private var confirmLeave = false
    @State private var confirmRebuild = false
    @FocusState private var composerFocused: Bool

    /// Wide enough for the sources beside the board.
    private var sideBySide: Bool { width >= 760 }

    private var title: String {
        if let opened = model.openedName { return "Edit \(model.built ? model.name : opened)" }
        // Once built, the style's own name: shorter, so it fits beside Preview and Save style.
        return model.step == .board ? "Create a custom style" : model.name
    }

    var body: some View {
        NavigationStack {
            content
                .background(Tokens.Palette.bgCanvas)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .sheet(isPresented: $sourcesOpen) {
                    NavigationStack {
                        StyleSourcesView(model: model, tab: $sourceTab)
                            .navigationTitle("Add images")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Done") { sourcesOpen = false }
                                }
                            }
                    }
                    .presentationDetents([.medium, .large])
                    // Opaque, so the board's dark Add images button does not show through the
                    // sheet's glass as a smudge behind the source tabs.
                    .presentationBackground(Tokens.Palette.bgPaper)
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                }
                .alert("Leave without saving your latest changes?", isPresented: $confirmLeave) {
                    Button("Keep editing", role: .cancel) {}
                    Button("Leave", role: .destructive) { onDone(false) }
                } message: {
                    Text(model.saveProblem?.message ?? "")
                }
                .alert("Rebuild the rules?", isPresented: $confirmRebuild) {
                    Button("Keep my edits", role: .cancel) {}
                    Button("Rebuild") { model.rebuild() }
                } message: {
                    Text("Rebuilding replaces your edits to the rules with a fresh reading of the moodboard.")
                }
        }
        .interactiveDismissDisabled()
        .task { await model.open() }
        // A notice about the board belongs to the board step.
        .onChange(of: model.step) { model.notice = nil }
    }

    // MARK: Layout

    @ViewBuilder private var content: some View {
        switch model.status {
        case .loading:
            ProgressView("Opening the style…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failedToOpen:
            EmbelEmptyState(
                systemImage: "exclamationmark.triangle",
                title: "This style didn’t open",
                message: "Check your connection and try again."
            ) {
                Button("Try again") { Task { await model.open() } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        case .ready:
            HStack(spacing: 0) {
                if sideBySide {
                    Group {
                        if model.step == .board {
                            StyleSourcesView(model: model, tab: $sourceTab)
                        } else {
                            MoodboardSummary(model: model)
                        }
                    }
                    .frame(width: 320)
                    .background(Tokens.Palette.bgPaper)
                    Rectangle().fill(Tokens.Palette.border).frame(width: Tokens.Size.border)
                }
                VStack(spacing: 0) {
                    messages
                    step
                }
            }
        }
    }

    @ViewBuilder private var step: some View {
        switch model.step {
        case .board:
            VStack(spacing: 0) {
                MoodboardCanvas(model: model, sideBySide: sideBySide) { sourcesOpen = true }
                composer
            }
        case .rules:
            StyleRulesView(model: model) {
                if model.rulesEdited { confirmRebuild = true } else { model.rebuild() }
            }
        case .preview:
            StylePreviewView(model: model)
        }
    }

    /// Saving trouble and notices about the board, above the step.
    @ViewBuilder private var messages: some View {
        VStack(spacing: Tokens.Space.s2) {
            if let problem = model.saveProblem {
                HStack(spacing: Tokens.Space.s2) {
                    EmbelErrorMessage(text: problem.message)
                    if problem == .failed {
                        Button("Try again") { model.retry() }
                            .buttonStyle(EmbelButtonStyle(variant: .secondary))
                            .fixedSize()
                    }
                }
            }
            if let notice = model.notice {
                HStack(spacing: Tokens.Space.s2) {
                    Text(notice)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { model.notice = nil } label: {
                        Image(systemName: "xmark")
                            .font(.embelCaption)
                            .foregroundStyle(Tokens.Palette.textMuted)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.leading, Tokens.Space.s4)
                .padding(.vertical, Tokens.Space.s1)
                .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                        .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                )
            }
        }
        .padding(.horizontal, Tokens.Space.s4)
        .padding(.top, model.saveProblem == nil && model.notice == nil ? 0 : Tokens.Space.s3)
    }

    private var composer: some View {
        @Bindable var model = model
        return EmbelComposer(
            text: $model.draft,
            placeholder: model.selected == nil ? "What do you like about these images?" : "What do you like about this image?",
            label: "Message",
            enabled: !model.board.isEmpty,
            focused: $composerFocused,
            onSend: { model.sendNote() }
        ) {
            ComposerContext(model: model)
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, Tokens.Space.s4)
        .padding(.vertical, Tokens.Space.s3)
        .frame(maxWidth: .infinity)
        .background(Tokens.Palette.bgCanvas)
    }

    // MARK: Bar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if closing {
                ProgressView()
            } else {
                Button { close() } label: { Label("Close", systemImage: "xmark") }
            }
        }
        if model.status == .ready {
            switch model.step {
            case .board:
                if !sideBySide {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { sourcesOpen = true } label: { Label("Add images", systemImage: "photo.badge.plus") }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.build() } label: {
                        if model.building { ProgressView() } else { Text("Build style").bold() }
                    }
                    .disabled(!model.canBuild || model.building)
                    .accessibilityHint(
                        model.canBuild
                            ? "Builds the rules from your moodboard"
                            : "Add at least \(StyleLimits.minImagesToBuild) images to build a style"
                    )
                }
            case .rules, .preview:
                if !sideBySide {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { model.step = .board } label: { Label("Moodboard", systemImage: "square.grid.2x2") }
                    }
                }
                if model.step == .rules {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Preview") { model.step = .preview }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { save() } label: { Text("Save style").bold() }
                        .disabled(closing)
                }
            }
        }
    }

    // MARK: Actions

    /// Waits for what is still being saved, then closes; asks only when the latest changes are lost.
    private func close() {
        guard !closing else { return }
        closing = true
        Task {
            let kept = await model.finish()
            closing = false
            if kept { onDone(false) } else { confirmLeave = true }
        }
    }

    private func save() {
        guard !closing else { return }
        closing = true
        Task {
            let kept = await model.saveStyle()
            closing = false
            if kept {
                Haptics.play(.success)
                onDone(true)
            }
        }
    }
}

// MARK: The moodboard

/// The free-form board on the 8-point white grid. Drag a picture to move it, tap it to select it
/// (its note goes in the composer), and remove it with its × button.
private struct MoodboardCanvas: View {
    let model: StyleStudioModel
    let sideBySide: Bool
    let onAddImages: () -> Void

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            ZStack(alignment: .topLeading) {
                WhiteGrid()
                    .frame(width: StyleStudioModel.canvas.width, height: StyleStudioModel.canvas.height)
                    .contentShape(Rectangle())
                    .onTapGesture { model.select(nil) }
                ForEach(model.board.sorted { $0.z < $1.z }) { picture in
                    BoardTile(model: model, picture: picture, selected: picture.id == model.selectedId)
                }
            }
            .frame(width: StyleStudioModel.canvas.width, height: StyleStudioModel.canvas.height, alignment: .topLeading)
        }
        .scrollIndicators(.visible)
        .background(Tokens.Palette.bgCanvas)
        .overlay(alignment: .top) { header }
        .overlay {
            if model.board.isEmpty { empty }
        }
        .accessibilityLabel("Moodboard")
    }

    /// The hint under the bar: how many more pictures Build style needs, or that it is working.
    @ViewBuilder private var header: some View {
        let text: String? = model.building
            ? "Reading each image, then combining them"
            : model.board.isEmpty || model.canBuild
                ? nil
                : "Add at least \(StyleLimits.minImagesToBuild) images to build a style"
        if let text {
            Text(text)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .padding(.horizontal, Tokens.Space.s3)
                .padding(.vertical, Tokens.Space.s1)
                .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                        .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                )
                .padding(.top, Tokens.Space.s3)
        }
    }

    private var empty: some View {
        VStack(spacing: Tokens.Space.s2) {
            Text("Start your moodboard")
                .font(.embelTitleSmall)
                .foregroundStyle(Tokens.Palette.text)
            Text(sideBySide ? "Add images from the left: stock, your Library or your own." : "Add images from stock, your Library or your own.")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .multilineTextAlignment(.center)
            if !sideBySide {
                Button { onAddImages() } label: { Label("Add images", systemImage: "plus") }
                    .buttonStyle(EmbelButtonStyle())
                    .fixedSize()
                    .padding(.top, Tokens.Space.s2)
            }
        }
        .padding(Tokens.Space.s6)
        .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
        )
        .padding(Tokens.Space.s6)
    }
}

private struct BoardTile: View {
    let model: StyleStudioModel
    let picture: BoardPicture
    let selected: Bool
    @GestureState private var drag: CGSize = .zero

    var body: some View {
        let height = CGFloat(picture.w) * picture.aspect
        tile(height: height)
            .overlay(alignment: .topLeading) {
                // The Unsplash credit, under the selected photo: on a touch screen this is where
                // people see it (the web app also shows it on hover in the source grid).
                if selected, let photo = picture.credit {
                    Text(Self.credit(photo))
                        .font(.embelCaption)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .tint(Tokens.Palette.text)
                        .lineLimit(2)
                        .frame(width: CGFloat(picture.w), alignment: .leading)
                        .offset(y: height + Tokens.Space.s1)
                }
            }
            .offset(x: CGFloat(picture.x) + drag.width, y: CGFloat(picture.y) + drag.height)
            .onTapGesture { model.select(picture.id) }
            .highPriorityGesture(
                DragGesture(minimumDistance: 4)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        model.select(picture.id)
                        model.moveBy(picture.id, dx: value.translation.width, dy: value.translation.height)
                    }
            )
    }

    /// "Photo by NAME on Unsplash", both linked, as Unsplash's guidelines ask.
    static func credit(_ photo: StockPhoto) -> AttributedString {
        var name = AttributedString(photo.photographerName)
        name.link = StockPhoto.withUtm(photo.photographerUrl)
        name.underlineStyle = .single
        var unsplash = AttributedString("Unsplash")
        unsplash.link = StockPhoto.unsplashHome
        unsplash.underlineStyle = .single
        return AttributedString("Photo by ") + name + AttributedString(" on ") + unsplash
    }

    private func tile(height: CGFloat) -> some View {
        StyleImageView(preview: picture.preview, colour: picture.colour)
            .frame(width: CGFloat(picture.w), height: height)
            .overlay(
                Rectangle().strokeBorder(
                    selected ? Tokens.Palette.borderSelected : Tokens.Palette.border,
                    lineWidth: selected ? 2 : Tokens.Size.border
                )
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Button { model.remove(picture.id) } label: {
                        Image(systemName: "xmark")
                            .font(.embelCaption.weight(.semibold))
                            .foregroundStyle(Tokens.Palette.onAccent)
                            .frame(width: 28, height: 28)
                            .background(Tokens.Palette.accent, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                            .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(picture.label)")
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: Tokens.Space.s1) {
                    if picture.note != nil {
                        Image(systemName: "text.bubble")
                            .font(.embelCaption)
                            .foregroundStyle(Tokens.Palette.text)
                            .padding(Tokens.Space.s1)
                            .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
                    }
                    if !picture.sent {
                        ProgressView()
                            .controlSize(.mini)
                            .padding(Tokens.Space.s1)
                            .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
                    }
                }
                .padding(Tokens.Space.s1)
                .accessibilityHidden(true)
            }
            .accessibilityElement()
            .accessibilityLabel(
                [Optional(picture.label), picture.credit.map { "photo by \($0.photographerName) on Unsplash" }, picture.note == nil ? nil : "has a note"]
                    .compactMap { $0 }.joined(separator: ", ")
            )
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { model.select(picture.id) }
            .accessibilityAction(named: "Remove") { model.remove(picture.id) }
    }
}

/// Over the composer: which picture the message is about, and the note already given.
private struct ComposerContext: View {
    let model: StyleStudioModel

    var body: some View {
        let note: String? = model.selected == nil ? model.boardNote : model.selected?.note
        if model.selected != nil || note != nil {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                if let selected = model.selected {
                    HStack(spacing: Tokens.Space.s2) {
                        StyleImageView(preview: selected.preview, colour: selected.colour)
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
                        Text(selected.label)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.text)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Button { model.select(nil) } label: {
                            Image(systemName: "xmark")
                                .font(.embelCaption)
                                .foregroundStyle(Tokens.Palette.textMuted)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove this image from the message")
                    }
                }
                if let note {
                    Text(model.selected == nil ? "Your note on the moodboard: \(note)" : "Your note: \(note)")
                        .font(.embelCaption)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, Tokens.Space.s3)
            .padding(.top, Tokens.Space.s2)
        }
    }
}

/// Beside the Rules and Preview steps on a wide screen: the board's pictures and a way back to it.
private struct MoodboardSummary: View {
    let model: StyleStudioModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                Text("Moodboard")
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Text(model.board.count == 1 ? "1 image" : "\(model.board.count) images")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: Tokens.Space.s2)], spacing: Tokens.Space.s2) {
                    ForEach(model.board) { picture in
                        StyleImageView(preview: picture.preview, colour: picture.colour)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
                    }
                }
                Button("Edit moodboard") { model.step = .board }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
            }
            .padding(Tokens.Space.s4)
        }
    }
}
