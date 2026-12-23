import SwiftUI

/// The Library tab: every file Embel has made for the workspace's brands, grouped by brand and by
/// the journey's sections, in the web app's two views. The chosen file opens beside the list where
/// there is room (`opensBeside`); elsewhere it is pushed as a page of its own.
struct LibraryView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(PadChrome.self) private var pad: PadChrome?
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = LibraryModel()
    @State private var openFile = LibraryOpenFile()
    @State private var widerThanTall = false
    /// What `beside` was when the app was last on screen.
    @State private var besideOnScreen = false
    @State private var search = ""
    @State private var searching = false

    private var api: EmbelWebAPI? { app.backend?.webAPI }
    private var wide: Bool { widthClass == .regular }

    /// Whether a file has its place beside the list now. Everything on this screen asks this one
    /// question, so a tap never chooses a file with nowhere to show it.
    private var beside: Bool {
        #if os(iOS)
        // As the app is left, the system also lays it out for iPhone Duo's other display, for the app
        // switcher. A file that moved with that would be opened anew, so it stays where it is.
        if scenePhase == .background { return besideOnScreen }
        var systemSplits = false
        if #available(iOS 27.1, *) { systemSplits = true }
        return Self.opensBeside(pad: pad?.layout, systemSplits: systemSplits, wide: wide, widerThanTall: widerThanTall)
        #else
        // A Mac window is always wide enough.
        return true
        #endif
    }

    /// On iPad it follows the window, as a brand's panel does. On iPhone the system splits the screen
    /// (iOS 27.1), and only where it is wider than tall: iPhone Duo held upright shows the list alone.
    /// It must never say yes where `panes` shows no second half: a tap there would open nothing.
    static func opensBeside(pad: PadChrome.Layout?, systemSplits: Bool, wide: Bool, widerThanTall: Bool) -> Bool {
        if let pad { return pad == .wide }
        return systemSplits && wide && widerThanTall
    }

    /// The names the Projects list shows, so a brand reads the same in both places.
    private var names: [String: String] {
        Dictionary(shell.brands.brands.map { ($0.id.lowercased(), $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    private var needle: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The loaded files, grouped.
    private var groups: [LibraryBrand] {
        LibraryBrand.group(model.items, numbered: model.numbered, names: names)
    }

    /// An open file as the list has it now: it may have been chosen, or got a newer version, since.
    private func latest(_ opened: LibraryEntry) -> LibraryEntry {
        for brand in groups {
            for section in brand.sections {
                if let entry = section.entries.first(where: { $0.id == opened.id }) { return entry }
            }
        }
        return opened
    }

    /// The same with search applied to the names on screen.
    private var brands: [LibraryBrand] {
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
        NavigationStack(path: $openFile.pages) {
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
                .navigationDestination(for: LibraryEntry.self) { opened in
                    let entry = latest(opened)
                    AssetDetailView(entry: entry)
                        .id(entry.item.displayedVersion?.versionId)
                        .navigationTitle(entry.name)
                        .inlineBarTitle()
                        // The page shows the name itself, under the picture.
                        .modifier(HidesBarTitle())
                }
        }
        // Read outside the page stack, so it is known while a file covers the list, and over the whole
        // display, so an open keyboard doesn't count.
        .background {
            Color.clear
                .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { widerThanTall = $0 }
                .ignoresSafeArea()
        }
        .visitTask { await model.reload(using: api) }
        // Reload in the Mac's View menu.
        .onChange(of: shell.reloadRequests) { Task { await model.reload(using: api) } }
        // Folding, turning or resizing keeps the file that was open.
        .onChange(of: beside, initial: true) {
            besideOnScreen = beside
            openFile.move(beside: beside, hasList: hasList)
        }
        .onChange(of: model.items) { before, now in openFile.listChanged(from: before, to: now) }
        // Choosing Library in the iPad's sidebar returns from a file's page to the list.
        .onChange(of: shell.libraryListRequests) { openFile.pages = [] }
    }

    /// The file is beside the list only when there is a list: an empty or failed library is one
    /// message, not two.
    private var hasList: Bool { model.status == .loaded && !model.items.isEmpty }

    @ViewBuilder private var panes: some View {
        #if os(iOS)
        if pad != nil {
            // One layout for every window, so turning the iPad keeps the place in the list.
            HStack(spacing: 0) {
                content
                    .frame(maxWidth: .infinity)
                if beside, hasList {
                    chosenFile
                        .frame(maxWidth: .infinity)
                }
            }
        } else if #available(iOS 27.1, *), wide, hasList {
            // The system keeps both clear of iPhone Duo's fold. It would also split an upright screen
            // when the keyboard leaves less height than width, so it is told when not to.
            let axes: Axis.Set = beside ? .horizontal : []
            ArrangementView {
                content
            } secondary: {
                chosenFile
            }
            .arrangementViewStyle(.split.axes(axes))
        } else {
            content
        }
        #else
        // On Mac there is a line between them.
        if hasList {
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
        if let opened = openFile.besideList {
            let entry = latest(opened)
            AssetDetailView(entry: entry)
                // A newer version is another file to get, not the one that was got before.
                .id([entry.id, entry.item.displayedVersion?.versionId])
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
                // While there is more to read, nothing can be said about what isn't found yet.
                if brands.isEmpty, !model.hasMore {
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
                                        Button { openFile.open(entry, beside: beside) } label: {
                                            AssetTile(entry: entry, selected: beside && openFile.besideList?.id == entry.id)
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
        // Its own task: a change on screen meanwhile would cancel the one of the pull.
        .refreshable { await Task { await model.reload(using: api) }.value }
        .refreshNotice(
            "Your library couldn’t be refreshed. Check your connection and try again.", shown: model.refreshFailed
        ) {
            await model.reload(using: api)
        }
    }

    /// The next page is read when the end of the list comes on screen, and the ones after it for as long
    /// as the end stays there, as it can during a search. After a failure it waits for a tap.
    @ViewBuilder private var more: some View {
        if model.loadMoreFailed {
            Button("Couldn’t load more. Try again") { Task { await model.loadMore(using: api) } }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
        } else {
            ProgressView()
                .accessibilityLabel("Loading more files")
                .frame(maxWidth: .infinity, minHeight: Tokens.Size.control)
                .visitTask {
                    while !Task.isCancelled {
                        await model.loadMore(using: api)
                        // The files just added take the end off the screen, which stops this.
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
        }
    }
}

/// The file that is open in the Library: beside the list, or as a page over it. It is only ever in one
/// of the two, so a file that was closed doesn't come back when the window changes.
struct LibraryOpenFile {
    private(set) var besideList: LibraryEntry?
    /// The page stack's path: the file's page, or nothing.
    var pages: [LibraryEntry] = []

    mutating func open(_ entry: LibraryEntry, beside: Bool) {
        besideList = beside ? entry : nil
        pages = beside ? [] : [entry]
    }

    /// A file that left the list when it was read again, such as one that isn't chosen anymore, doesn't
    /// stay open beside it. Other filters empty the list first, and close nothing.
    mutating func listChanged(from before: [LibraryItem], to now: [LibraryItem]) {
        guard let id = besideList?.id, !now.isEmpty else { return }
        if before.contains(where: { $0.id == id }), !now.contains(where: { $0.id == id }) { besideList = nil }
    }

    /// Files now open in the other place, and the open one goes there. Without a list nothing is shown
    /// beside it, so a page stays as it is and none opens by itself.
    mutating func move(beside: Bool, hasList: Bool) {
        if beside {
            if hasList, let entry = pages.last { open(entry, beside: true) }
        } else {
            if hasList, let entry = besideList { open(entry, beside: false) }
            besideList = nil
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
    /// The version `image` shows.
    @State private var shown: String?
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
        // A picture that couldn't be read is tried again on the next visit.
        .visitTask(id: version?.versionId) {
            guard let version, version.canPreview, version.versionId != shown, let api = app.backend?.webAPI
            else { return }
            let loaded = await LibraryImages.shared.thumbnail(for: version, side: side, api: api)
            if Task.isCancelled { return }
            image = loaded
            shown = loaded == nil ? nil : version.versionId
            failed = loaded == nil
        }
    }

    /// The picture could not be read, or the record says its file is missing or invalid.
    private var unavailable: Bool { failed || version?.canRead == false }
}
