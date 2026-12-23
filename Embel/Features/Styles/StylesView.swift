import Observation
import SwiftUI

/// The workspace's custom styles, as the Styles page lists them.
@MainActor
@Observable
final class StylesModel {
    enum Status: Equatable { case loading, loaded, failed }

    private(set) var status: Status = .loading
    private(set) var styles: [CustomStyleSummary] = []
    /// The styles on screen couldn't be read again, so newer ones may be missing.
    private(set) var refreshFailed = false
    /// A rename, duplicate or delete that failed.
    var problem: String?
    @ObservationIgnored private var generation = 0

    /// Reads the styles again. What is on screen stays until they arrive, and when they can't be read.
    func reload(using api: EmbelWebAPI?) async {
        guard let api else { return }
        generation += 1
        let mine = generation
        if status == .failed { status = .loading }
        do {
            let read = try await api.styles()
            // An answer that was asked for before a later change would undo it on screen.
            guard mine == generation else { return }
            styles = read
            status = .loaded
            refreshFailed = false
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            if styles.isEmpty { status = .failed } else { refreshFailed = true }
        }
    }

    func rename(_ style: CustomStyleSummary, to name: String, using api: EmbelWebAPI?) async {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(StyleLimits.nameMaxLength))
        guard let api, !trimmed.isEmpty, trimmed != style.name else { return }
        do {
            var changes = StyleChanges(expectedRevision: nil)
            changes.style = StyleChanges.Fields(name: trimmed)
            _ = try await api.saveStyle(id: style.id, changes: changes)
        } catch {
            problem = "“\(Wording.shortened(style.name))” couldn’t be renamed. Try again."
        }
        await reload(using: api)
    }

    func duplicate(_ style: CustomStyleSummary, using api: EmbelWebAPI?) async {
        guard let api else { return }
        do {
            _ = try await api.duplicateStyle(id: style.id, copyId: UUID().uuidString.lowercased())
        } catch {
            problem = "“\(Wording.shortened(style.name))” couldn’t be duplicated. Try again."
        }
        await reload(using: api)
    }

    func delete(_ style: CustomStyleSummary, using api: EmbelWebAPI?) async {
        guard let api else { return }
        do {
            try await api.deleteStyle(id: style.id)
            styles.removeAll { $0.id == style.id }
        } catch {
            problem = "“\(Wording.shortened(style.name))” couldn’t be deleted. Try again."
        }
        await reload(using: api)
    }
}

/// The Styles page: a gallery of visual styles to browse, and a card to create one, as on the web
/// app. A style opens in the Create a custom style screen; its menu renames, duplicates or deletes it.
/// The placeholder card stands in for Embel's own style library.
struct StylesView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var model = StylesModel()
    @State private var studio: StudioSession?
    @State private var renaming: CustomStyleSummary?
    @State private var newName = ""
    @State private var deleting: CustomStyleSummary?
    @State private var saved = false
    /// How many styles this device last saw here. While the list loads, that many placeholder cards
    /// hold their place, so the card that creates a style does not move from under a finger when
    /// the styles arrive.
    @AppStorage("embel.styles.count") private var lastCount = 0

    private var api: EmbelWebAPI? { app.backend?.webAPI }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: widthClass == .regular ? 240 : 160), spacing: Tokens.Space.s4, alignment: .top)]
    }

    var body: some View {
        content
            // Another workspace: its styles, from the start. An editor that is open stays until it is closed.
            .onChange(of: shell.workspaceChanges) {
                model = StylesModel()
                renaming = nil
                deleting = nil
                saved = false
            }
    }

    @ViewBuilder private var content: some View {
        #if os(macOS)
        // A Mac has no full-screen cover: the editor takes the gallery's place in the window, with
        // its title and buttons in the window's toolbar, and gives the place back when it closes.
        if let session = studio {
            editor(session)
        } else {
            gallery
        }
        #else
        gallery
            .fullScreenCover(item: $studio) { session in editor(session) }
        #endif
    }

    private func editor(_ session: StudioSession) -> some View {
        StyleStudioView(model: session.model) { didSave in
            studio = nil
            // A style of the workspace that was left isn't on this page.
            saved = didSave && session.workspaceChanges == shell.workspaceChanges
            Task { await model.reload(using: api) }
        }
    }

    private var gallery: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                    if saved {
                        notice("Style saved. It’s on your Styles page.") { saved = false }
                    }
                    if let problem = model.problem {
                        notice(problem, danger: true) { model.problem = nil }
                    }
                    if model.status == .failed {
                        VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                            EmbelErrorMessage(text: "Your styles didn’t load. Check your connection and try again.")
                            Button("Try again") { Task { await model.reload(using: api) } }
                                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                                .fixedSize()
                        }
                    }
                    LazyVGrid(columns: columns, alignment: .leading, spacing: Tokens.Space.s4) {
                        ForEach(model.styles) { style in
                            Button { open(style) } label: { StyleCard(style: style) }
                                .buttonStyle(.plain)
                                .contextMenu { menu(for: style) }
                                .accessibilityHint("Opens the style")
                        }
                        if model.status == .loading, model.styles.isEmpty {
                            ForEach(0..<min(lastCount, 12), id: \.self) { _ in
                                PlaceholderStyleCard()
                                    .redacted(reason: .placeholder)
                                    .accessibilityHidden(true)
                            }
                        }
                        PlaceholderStyleCard()
                        Button { create() } label: { CreateStyleCard() }
                            .buttonStyle(.plain)
                    }
                    if model.status == .loading {
                        ProgressView()
                            .accessibilityLabel("Loading your styles")
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(Tokens.Space.s4)
            }
            .refreshNotice(
                "Your styles couldn’t be refreshed. Check your connection and try again.",
                // A change that failed says so itself, with the same way out.
                shown: model.refreshFailed && model.problem == nil
            ) {
                await model.reload(using: api)
            }
            .background(Tokens.Palette.bgCanvas)
            .navigationTitle("Styles")
            .toolbar { MenuToolbarItem(shell: shell) }
            // Its own task: a change on screen meanwhile would cancel the one of the pull.
            .refreshable { await Task { await model.reload(using: api) }.value }
            .visitTask(id: ObjectIdentifier(model)) { await model.reload(using: api) }
            // Reload in the Mac's View menu.
            .onChange(of: shell.reloadRequests) { Task { await model.reload(using: api) } }
            .onChange(of: model.status) { _, status in
                if status == .loaded { lastCount = model.styles.count }
            }
            .onChange(of: model.styles.count) { _, count in
                if model.status == .loaded { lastCount = count }
            }
            .alert("Rename style", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) { renaming = nil }
                Button("Rename") {
                    if let style = renaming { Task { await model.rename(style, to: newName, using: api) } }
                    renaming = nil
                }
            }
            .confirmationDialog(
                deleting.map { "Delete “\(Wording.shortened($0.name))”?" } ?? "",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete style", role: .destructive) {
                    if let style = deleting { Task { await model.delete(style, using: api) } }
                    deleting = nil
                }
                Button("Cancel", role: .cancel) { deleting = nil }
            }
        }
    }

    @ViewBuilder private func menu(for style: CustomStyleSummary) -> some View {
        Button("Open", systemImage: "arrow.up.right") { open(style) }
        Button("Rename", systemImage: "pencil") {
            newName = style.name
            renaming = style
        }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            Task { await model.duplicate(style, using: api) }
        }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = style }
    }

    private func notice(_ text: String, danger: Bool = false, dismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: Tokens.Space.s2) {
            Text(text)
                .font(.embelSmall)
                .foregroundStyle(danger ? Tokens.Palette.textDanger : Tokens.Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.embelCaption)
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, Tokens.Space.s4)
        .padding(.vertical, Tokens.Space.s2)
        .padding(.trailing, Tokens.Space.s2)
        .background(
            danger ? Tokens.Palette.bgDangerSoft : Tokens.Palette.bgPaper,
            in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                .strokeBorder(danger ? .clear : Tokens.Palette.border, lineWidth: Tokens.Size.border)
        )
    }

    private func create() {
        saved = false
        studio = StudioSession(model: StyleStudioModel(api: api), workspaceChanges: shell.workspaceChanges)
    }

    private func open(_ style: CustomStyleSummary) {
        saved = false
        studio = StudioSession(
            model: StyleStudioModel(api: api, opening: style), workspaceChanges: shell.workspaceChanges
        )
    }
}

/// The Create a custom style screen, as something a cover can show.
struct StudioSession: Identifiable {
    let id = UUID()
    let model: StyleStudioModel
    /// How many changes of workspace there had been when it was opened.
    let workspaceChanges: Int
}

// MARK: Cards

private struct CardShell<Media: View, Body: View>: View {
    @ViewBuilder var media: Media
    @ViewBuilder var content: Body

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            media
                .frame(maxWidth: .infinity)
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipped()
            Rectangle().fill(Tokens.Palette.border).frame(height: Tokens.Size.border)
            VStack(alignment: .leading, spacing: 2) { content }
                .padding(Tokens.Space.s3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Palette.bgPaper)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
        .contentShape(shape)
    }
}

private struct Swatches: View {
    let colours: [String?]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(colours.prefix(5).enumerated()), id: \.offset) { _, hex in
                Rectangle()
                    .fill(hex.map(color(_:)) ?? Tokens.Palette.bgSunken)
                    .frame(width: 18, height: 18)
                    .overlay(Rectangle().strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
            }
        }
        .padding(Tokens.Space.s3)
    }

    private func color(_ hex: String) -> Color {
        let (r, g, b) = SampleStyle.channels(hex.lowercased())
        return Color(red: r / 255, green: g / 255, blue: b / 255)
    }
}

private struct Specimen: View {
    var body: some View {
        Text("Aa")
            .font(.system(size: 44, weight: .light, design: .serif))
            .foregroundStyle(Tokens.Palette.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Tokens.Palette.bgSunken)
    }
}

struct StyleCard: View {
    let style: CustomStyleSummary

    private var line: String {
        if style.status == .draft { return "Draft · custom style" }
        let description = style.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return description.isEmpty ? "Custom style" : description
    }

    private var cover: BoardPicture.Preview? {
        guard let address = style.coverUrl else { return nil }
        if address.hasPrefix("https://"), let url = URL(string: address) { return .remote(url) }
        return .stored(address)
    }

    var body: some View {
        CardShell {
            ZStack(alignment: .bottomLeading) {
                if let cover {
                    StyleImageView(preview: cover)
                } else {
                    Specimen()
                }
                if !style.palette.isEmpty {
                    Swatches(colours: style.palette.map(\.hex))
                }
            }
        } content: {
            Text(style.name)
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
                .lineLimit(1)
            Text(line)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PlaceholderStyleCard: View {
    var body: some View {
        CardShell {
            ZStack(alignment: .bottomLeading) {
                Specimen()
                Swatches(colours: [nil, nil, nil, nil])
            }
        } content: {
            Text("Style name")
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
            Text("A short description of the style goes here.")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CreateStyleCard: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(spacing: Tokens.Space.s2) {
            Image(systemName: "plus")
                .font(.embelTitleMedium)
                .foregroundStyle(Tokens.Palette.text)
                .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                .background(Tokens.Palette.bgSunken, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
            Text("Create a custom style")
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
            Text("Build a moodboard and turn it into rules.")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .multilineTextAlignment(.center)
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, minHeight: 200)
        .background(Tokens.Palette.bgPaper)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, style: StrokeStyle(lineWidth: Tokens.Size.border, dash: [4, 3])))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
