import SwiftUI

/// Choosing pictures from the Library to attach to a prompt or a reply, as the web app's "Add from
/// your Library" does. It lists the pictures made in the person's brands, newest brand first.
/// Tapping a picture ticks it; Add reads the ticked ones and hands them back as attached pictures.
struct LibraryPickerView: View {
    /// How many more pictures fit in the box.
    let room: Int
    /// Library files already in the box: not offered again.
    let held: Set<String>
    /// File names already in the box, so a new picture never shares one.
    var heldNames: Set<String> = []
    let names: [String: String]
    let onAdd: ([AttachedPicture]) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var model = LibraryModel()
    @State private var chosen: [String] = []
    @State private var adding = false
    @State private var error: String?

    private var api: EmbelWebAPI? { app.backend?.webAPI }
    private let columns = [GridItem(.adaptive(minimum: 120), spacing: Tokens.Space.s3)]

    /// Only pictures can be attached; other files are left out.
    private var brands: [LibraryBrand] {
        let pictures = model.items.filter { $0.displayedVersion?.canPreview == true && !held.contains($0.id) }
        // Numbered as the Library numbers them ("Logo concept 3") once every file is loaded.
        return LibraryBrand.group(pictures, numbered: !model.hasMore, names: names)
    }

    private var entries: [LibraryEntry] { brands.flatMap { $0.sections.flatMap(\.entries) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.Space.s6) {
                    Text(room == 1 ? "Choose 1 picture made in your brands." : "Choose up to \(room) pictures made in your brands.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                    if let error { EmbelErrorMessage(text: error) }
                    content
                }
                .padding(Tokens.Space.s4)
            }
            .background(Tokens.Palette.bgCanvas)
            .navigationTitle("Add from your Library")
            .inlineBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(adding)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if adding {
                        ProgressView()
                    } else {
                        Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") { Task { await add() } }
                            .disabled(chosen.isEmpty)
                    }
                }
            }
            .interactiveDismissDisabled(adding)
        }
        .macSheet("Add from your Library", width: 640, height: 560)
        .task { await model.show(.everythingMade, using: api) }
    }

    @ViewBuilder private var content: some View {
        switch model.status {
        case .loading:
            ProgressView("Loading your library…")
                .frame(maxWidth: .infinity)
                .padding(.top, Tokens.Space.s10)
        case .failed:
            EmbelEmptyState(
                systemImage: "exclamationmark.circle",
                title: "Your library couldn’t be loaded",
                message: "Your files are saved. Check your connection, then try again."
            )
            Button("Try again") { Task { await model.reload(using: api) } }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
        case .loaded:
            if entries.isEmpty, !model.hasMore {
                EmbelEmptyState(
                    systemImage: "photo.on.rectangle",
                    title: "No pictures to add yet",
                    message: "Logo concepts, direction boards and brand images you make will appear here."
                )
            }
            ForEach(brands) { brand in
                VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                    Text(brand.name)
                        .font(.embelLabel)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: columns, spacing: Tokens.Space.s3) {
                        ForEach(brand.sections.flatMap(\.entries)) { entry in
                            tile(entry)
                        }
                    }
                }
            }
            if model.hasMore {
                Button(model.loadingMore ? "Loading…" : "Load more") { Task { await model.loadMore(using: api) } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .disabled(model.loadingMore || adding)
            }
        }
    }

    private func tile(_ entry: LibraryEntry) -> some View {
        let selected = chosen.contains(entry.id)
        let full = !selected && chosen.count >= room
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        return Button {
            Haptics.play(.selection)
            if selected { chosen.removeAll { $0 == entry.id } } else { chosen.append(entry.id) }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                AssetPicture(version: entry.item.displayedVersion, side: 320)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Tokens.Palette.bgSunken)
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Tokens.Palette.onAccent)
                                .frame(width: 24, height: 24)
                                .background(Tokens.Palette.accent, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                                .padding(Tokens.Space.s2)
                        }
                    }
                Text(entry.name)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .lineLimit(1)
                    .padding(.horizontal, Tokens.Space.s3)
                    .padding(.vertical, Tokens.Space.s2)
            }
            .background(Tokens.Palette.bgPaper)
            .clipShape(shape)
            .overlay(shape.strokeBorder(
                selected ? Tokens.Palette.borderSelected : Tokens.Palette.border,
                lineWidth: selected ? 2 * Tokens.Size.border : Tokens.Size.border
            ))
            .opacity(full ? 0.5 : 1)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(full || adding)
        .accessibilityLabel("\(entry.name), \(entry.brandName)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Reads the ticked pictures from the Library, in the order they were ticked, and hands them on.
    private func add() async {
        guard let api, !adding else { return }
        let picked = chosen.compactMap { id in entries.first { $0.id == id } }
        guard !picked.isEmpty else { return }
        adding = true
        error = nil
        defer { adding = false }
        var pictures: [AttachedPicture] = []
        var taken = heldNames
        for entry in picked {
            guard let version = entry.item.displayedVersion else { continue }
            do {
                let data = try await api.file(of: version)
                let picture = try AttachedPicture.make(from: entry, data: data, mimeType: version.previewMime, taken: taken)
                taken.insert(picture.name)
                pictures.append(picture)
            } catch is CancellationError {
                return
            } catch {
                self.error = "\(entry.name) of \(entry.brandName) couldn’t be added. Untick it or try again."
                return
            }
        }
        onAdd(pictures)
        dismiss()
    }
}
