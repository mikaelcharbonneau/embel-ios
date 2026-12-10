import SwiftUI

/// The Library tab: every file Embel has made for the workspace's brands, grouped by brand and by
/// the journey's sections, in the web app's two views. On a wide screen the chosen file opens
/// beside the list; on a phone-width screen it is pushed.
struct LibraryView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(PadChrome.self) private var pad: PadChrome?
    @State private var model = LibraryModel()
    @State private var path: [LibraryEntry] = []
    @State private var selected: LibraryEntry?
    @State private var search = ""
    @State private var searching = false

    private var api: EmbelWebAPI? { app.backend?.webAPI }
    private var wide: Bool { widthClass == .regular }

    /// The names the Projects list shows, so a brand reads the same in both places.
    private var names: [String: String] {
        Dictionary(shell.brands.brands.map { ($0.id.lowercased(), $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private var needle: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The loaded files, grouped, with search applied to the names on screen.
    private var brands: [LibraryBrand] {
        // Numbers are real only when every file of every brand is loaded and none is filtered out.
        let groups = LibraryBrand.group(model.items, numbered: !model.hasMore && model.format == nil, names: names)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { brand in
            let sections = brand.sections
                .map { section in
                    (section: section.section, entries: section.entries.filter {
                        $0.name.localizedCaseInsensitiveContains(needle) || $0.brandName.localizedCaseInsensitiveContains(needle)
                    })
                }
                .filter { !$0.entries.isEmpty }
            return sections.isEmpty ? nil : LibraryBrand(id: brand.id, name: brand.name, sections: sections)
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            panes
                .background(Tokens.Palette.bgCanvas)
                .navigationTitle("Library")
                .searchable(text: $search, isPresented: $searching, prompt: "Search your library")
                .toolbar {
                    MenuToolbarItem(shell: shell)
                    // Beside the iPad sidebar the bar shows the search field itself.
                    if pad == nil {
                        ToolbarItem(placement: .primaryAction) {
                            Button { searching = true } label: {
                                Label("Search your library", systemImage: "magnifyingglass")
                            }
                        }
                    }
                    ToolbarItem(placement: .primaryAction) { filterMenu }
                }
                .navigationDestination(for: LibraryEntry.self) { entry in
                    AssetDetailView(entry: entry)
                        .navigationTitle(entry.name)
                        .inlineBarTitle()
                        // The page shows the name itself, under the picture.
                        .modifier(HidesBarTitle())
                }
        }
        .task { await model.reload(using: api) }
        // Reload in the Mac's View menu.
        .onChange(of: shell.reloadRequests) { Task { await model.reload(using: api) } }
        // Folding or unfolding keeps the file that was open: beside the list when wide, pushed when not.
        .onChange(of: wide) { _, wide in
            if wide, let top = path.last {
                selected = top
                path = []
            } else if !wide, let selected {
                path = [selected]
            }
        }
    }

    @ViewBuilder private var panes: some View {
        // Beside the list only when there is a list: an empty or failed library is one message, not two.
        #if os(iOS)
        if #available(iOS 27.1, *), wide, model.status == .loaded, !model.items.isEmpty {
            ArrangementView {
                content
            } secondary: {
                chosenFile
            }
            .arrangementViewStyle(.split.axes(.horizontal))
        } else {
            content
        }
        #else
        // A Mac window is always wide enough for the file beside the list, with a line between them.
        if model.status == .loaded, !model.items.isEmpty {
            HStack(spacing: 0) {
                content
                    .frame(minWidth: 300, maxWidth: .infinity)
                Rectangle()
                    .fill(Tokens.Palette.border)
                    .frame(width: Tokens.Size.border)
                chosenFile
                    .frame(minWidth: 320, idealWidth: 420, maxWidth: 480)
            }
        } else {
            content
        }
        #endif
    }

    /// The file chosen in the list, or what to do when none is.
    @ViewBuilder private var chosenFile: some View {
        if let selected {
            AssetDetailView(entry: selected)
                .id(selected.id)
        } else {
            EmbelEmptyState(
                systemImage: "photo",
                title: "Choose a file",
                message: "Pick a file from the list to see it here."
            )
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Show", selection: Binding(
                get: { model.tab },
                set: { tab in Task { await model.show(tab, using: api) } }
            )) {
                ForEach(LibraryTab.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Picker("Project", selection: Binding(
                get: { model.projectId },
                set: { id in Task { await model.show(projectId: .some(id), using: api) } }
            )) {
                Text("All projects").tag(String?.none)
                ForEach(shell.brands.brands) { brand in
                    Text(brand.name == "Untitled brand" ? brand.idea ?? brand.name : brand.name).tag(String?.some(brand.id))
                }
            }
            .pickerStyle(.menu)
            Picker("File type", selection: Binding(
                get: { model.format },
                set: { format in Task { await model.show(format: .some(format), using: api) } }
            )) {
                Text("All formats").tag(String?.none)
                ForEach(LibraryModel.formats, id: \.self) { format in
                    Text(format == "other" ? "Other files" : format.uppercased()).tag(String?.some(format))
                }
            }
            .pickerStyle(.menu)
        } label: {
            Label("Filter", systemImage: model.filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.status {
        case .loading:
            ProgressView()
                .accessibilityLabel("Loading your library")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            EmbelEmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Your library couldn’t be loaded",
                message: "Your files are saved. Check your connection, then try again."
            ) {
                Button("Try again") { Task { await model.reload(using: api) } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        case .loaded where model.items.isEmpty && model.filtered:
            EmbelEmptyState(
                systemImage: "slider.horizontal.3",
                title: "No files match these filters",
                message: "\(model.tab.title), with the project or file type you chose."
            ) {
                Button("Clear filters") {
                    Task { await model.show(projectId: .some(nil), format: .some(nil), using: api) }
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .fixedSize()
            }
        case .loaded where model.items.isEmpty && model.tab == .inYourBrands:
            EmbelEmptyState(
                systemImage: "photo.on.rectangle",
                title: "Nothing in your brands yet",
                message: "Files you choose, like or save appear here."
            ) {
                Button("See everything made") { Task { await model.show(.everythingMade, using: api) } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        case .loaded where model.items.isEmpty:
            EmbelEmptyState(
                systemImage: "photo.on.rectangle",
                title: "Your library is empty",
                message: "Logos, images and files from your brands are kept here. Start a brand to fill it."
            ) {
                Button("New brand") { shell.newBrand() }
                    .buttonStyle(EmbelButtonStyle())
                    .fixedSize()
            }
        case .loaded:
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Tokens.Space.s8) {
                Text(model.tab.title)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                if brands.isEmpty {
                    VStack(spacing: Tokens.Space.s3) {
                        Text("No files match “\(needle)”")
                            .font(.embelTitleSmall)
                            .foregroundStyle(Tokens.Palette.text)
                        Button("Clear search") { search = "" }
                            .buttonStyle(EmbelButtonStyle(variant: .secondary))
                            .fixedSize()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Tokens.Space.s8)
                }
                ForEach(brands) { brand in
                    VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                        Text(brand.name)
                            .font(.embelTitleMedium)
                            .foregroundStyle(Tokens.Palette.text)
                            .lineLimit(2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(brand.sections, id: \.section) { section in
                            VStack(alignment: .leading, spacing: Tokens.Space.s2) {
                                Text(section.section.title)
                                    .font(.embelSmall)
                                    .foregroundStyle(Tokens.Palette.textMuted)
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 150), spacing: Tokens.Space.s3, alignment: .top)],
                                    spacing: Tokens.Space.s3
                                ) {
                                    ForEach(section.entries) { entry in
                                        Button { open(entry) } label: {
                                            AssetTile(entry: entry, selected: wide && selected?.id == entry.id)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                if model.hasMore { more }
            }
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.vertical, Tokens.Space.s3)
        }
        .refreshable { await model.reload(using: api) }
    }

    /// The next page is read when the end of the list comes on screen; after a failure it waits for a tap.
    @ViewBuilder private var more: some View {
        if model.loadMoreFailed {
            Button("Couldn’t load more. Try again") { Task { await model.loadMore(using: api) } }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
        } else {
            ProgressView()
                .accessibilityLabel("Loading more files")
                .frame(maxWidth: .infinity, minHeight: Tokens.Size.control)
                .task { await model.loadMore(using: api) }
        }
    }

    private func open(_ entry: LibraryEntry) {
        if wide {
            selected = entry
        } else {
            path = [entry]
        }
    }
}

/// A file in the grid: its picture, its name, and whether it is in use in its brand.
private struct AssetTile: View {
    let entry: LibraryEntry
    let selected: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            // Inset, so a mark drawn to its edges doesn't touch the tile's.
            AssetPicture(version: entry.item.displayedVersion, side: 480)
                .padding(Tokens.Space.s4)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .background(Tokens.Palette.bgSunken)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.name)
                    .font(.embelLabel)
                    .foregroundStyle(Tokens.Palette.text)
                    .lineLimit(1)
                Text(detail)
                    .font(.embelCaption)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
            .padding(Tokens.Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Palette.bgPaper)
        .clipShape(shape)
        .overlay(shape.strokeBorder(
            selected ? Tokens.Palette.borderSelected : Tokens.Palette.border, lineWidth: Tokens.Size.border
        ))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// "Chosen" where the web app marks it; otherwise the file type, or that the file is unavailable.
    private var detail: String {
        guard let version = entry.item.displayedVersion, version.canRead else { return "Unavailable" }
        return entry.item.asset.chosen ? "Chosen · \(version.formatName)" : version.formatName
    }
}

/// A stored picture, read when it comes on screen. A file that is not a picture, or cannot be
/// read, says so instead of showing a blank.
struct AssetPicture: View {
    let version: AssetVersion?
    /// The long edge to read at, in pixels.
    let side: CGFloat
    @Environment(AppModel.self) private var app
    @State private var image: PlatformImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityHidden(true)
            } else if let version, version.canPreview, !failed {
                ProgressView()
            } else {
                VStack(spacing: Tokens.Space.s1) {
                    Image(systemName: unavailable ? "exclamationmark.triangle" : "doc")
                        .font(.title3)
                    Text(unavailable ? "Preview unavailable" : version?.formatName ?? "No file")
                        .font(.embelCaption)
                }
                .foregroundStyle(Tokens.Palette.textMuted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: version?.versionId) {
            guard let version, version.canPreview, let api = app.backend?.webAPI else { return }
            let loaded = await LibraryImages.shared.thumbnail(for: version, side: side, api: api)
            if Task.isCancelled { return }
            image = loaded
            failed = loaded == nil
        }
    }

    /// The picture could not be read, or the record says its file is missing or invalid.
    private var unavailable: Bool { failed || version?.canRead == false }
}
