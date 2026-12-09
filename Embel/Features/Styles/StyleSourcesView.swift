import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum StyleSourceTab: String, CaseIterable, Identifiable {
    case stock, library, upload

    var id: Self { self }
    var title: String {
        switch self {
        case .stock: "Stock"
        case .library: "Library"
        case .upload: "Upload"
        }
    }
}

/// Where moodboard pictures come from: Stock (Unsplash), the Library, or the device.
struct StyleSourcesView: View {
    let model: StyleStudioModel
    @Binding var tab: StyleSourceTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("Source", selection: $tab) {
                ForEach(StyleSourceTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(Tokens.Space.s4)
            switch tab {
            case .stock: StockSourceView(model: model)
            case .library: LibrarySourceView(model: model)
            case .upload: UploadSourceView(model: model)
            }
        }
    }
}

/// A tile in a source grid: the picture, and a mark when it is on the board already.
private struct SourceTile: View {
    let preview: BoardPicture.Preview?
    var colour: String?
    let onBoard: Bool
    var busy = false

    var body: some View {
        StyleImageView(preview: preview, colour: colour)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if busy {
                    ProgressView()
                        .padding(Tokens.Space.s1)
                        .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
                        .padding(Tokens.Space.s1)
                } else if onBoard {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Tokens.Palette.onAccent)
                        .frame(width: 22, height: 22)
                        .background(Tokens.Palette.accent, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                        .padding(Tokens.Space.s1)
                }
            }
    }
}

private let sourceColumns = [GridItem(.adaptive(minimum: 96), spacing: Tokens.Space.s2, alignment: .top)]

// MARK: Stock

/// Unsplash photos, searched through Embel's route. Typing waits a moment before searching: the key
/// allows a limited number of searches an hour.
private struct StockSourceView: View {
    let model: StyleStudioModel
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var category = "All"
    @State private var orientation: String?
    @State private var colour: String?
    @State private var illustrations: Bool?
    @State private var photos: [StockPhoto] = []
    @State private var failure: Failure?
    @State private var loading = true
    @State private var attempt = 0

    enum Failure { case signedOut, unavailable, busy, failed }

    private static let categories = [
        "All", "Interiors", "Nature", "Landscapes", "Objects", "Ceramics", "Textures", "Architecture", "Type", "Print",
    ]
    private static let orientations: [(String?, String)] = [
        (nil, "Any"), ("landscape", "Landscape"), ("portrait", "Portrait"), ("squarish", "Square"),
    ]
    private static let colours: [(String?, String)] = [
        (nil, "Any"), ("black_and_white", "Black and white"), ("black", "Black"), ("white", "White"),
        ("yellow", "Yellow"), ("orange", "Orange"), ("red", "Red"), ("purple", "Purple"), ("magenta", "Magenta"),
        ("green", "Green"), ("teal", "Teal"), ("blue", "Blue"),
    ]

    /// The search box wins; otherwise the category, and "All" searches broadly (Unsplash needs words).
    private var query: String {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = text.isEmpty ? (category == "All" ? "aesthetic" : category.lowercased()) : text
        return illustrations == true ? "\(base) illustration" : base
    }

    private var filtered: Bool { orientation != nil || colour != nil || illustrations != nil }

    private struct SearchKey: Hashable {
        let query: String
        let orientation: String?
        let colour: String?
        let attempt: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            HStack(spacing: Tokens.Space.s2) {
                HStack(spacing: Tokens.Space.s2) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Tokens.Palette.textMuted)
                    TextField("Search stock photos", text: $search)
                        .font(.embelBody)
                        .submitLabel(.search)
                }
                .padding(.horizontal, Tokens.Space.s3)
                .frame(minHeight: Tokens.Size.control)
                .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                        .strokeBorder(Tokens.Palette.borderControl, lineWidth: Tokens.Size.border)
                )
                filters
            }
            .padding(.horizontal, Tokens.Space.s4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.Space.s2) {
                    ForEach(Self.categories, id: \.self) { name in
                        let chosen = name == category
                        Button(name) { category = name }
                            .font(.embelSmall)
                            .foregroundStyle(chosen ? Tokens.Palette.onAccent : Tokens.Palette.text)
                            .padding(.horizontal, Tokens.Space.s3)
                            .frame(minHeight: 32)
                            .background(
                                chosen ? Tokens.Palette.accent : Tokens.Palette.bgPaper,
                                in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                                    .strokeBorder(chosen ? .clear : Tokens.Palette.border, lineWidth: Tokens.Size.border)
                            )
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Tokens.Space.s4)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                    results
                }
                .padding(.horizontal, Tokens.Space.s4)
                .padding(.bottom, Tokens.Space.s4)
            }
        }
        .task(id: SearchKey(query: query, orientation: orientation, colour: colour, attempt: attempt)) {
            loading = true
            let cached = StockSearchCache.photos(for: StockSearchCache.key(query: query, orientation: orientation, colour: colour)) != nil
            if !cached { try? await Task.sleep(for: .milliseconds(450)) }
            guard !Task.isCancelled else { return }
            await load()
        }
    }

    private var filters: some View {
        Menu {
            Picker("Orientation", selection: $orientation) {
                ForEach(Self.orientations, id: \.1) { option in Text(option.1).tag(option.0) }
            }
            Picker("Colour", selection: $colour) {
                ForEach(Self.colours, id: \.1) { option in Text(option.1).tag(option.0) }
            }
            Picker("Kind", selection: $illustrations) {
                Text("Any").tag(Bool?.none)
                Text("Photos").tag(Bool?.some(false))
                Text("Illustrations").tag(Bool?.some(true))
            }
            if filtered {
                Button("Clear filters") {
                    orientation = nil
                    colour = nil
                    illustrations = nil
                }
            }
        } label: {
            Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .font(.embelTitleSmall)
                .foregroundStyle(Tokens.Palette.text)
                .frame(width: Tokens.Size.control, height: Tokens.Size.control)
        }
        .accessibilityLabel(filtered ? "Filters, on" : "Filters")
    }

    @ViewBuilder private var results: some View {
        if let failure {
            switch failure {
            case .signedOut:
                Text("Sign in to search stock photos from Unsplash.")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            case .unavailable:
                Text("Stock photos aren’t available right now.")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.text)
            case .busy, .failed:
                EmbelErrorMessage(text: failure == .busy
                    ? "Stock photos are busy right now. Try again in a few minutes."
                    : "Stock photos couldn’t load.")
                Button("Try again") { attempt += 1 }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        } else if loading && photos.isEmpty {
            ProgressView("Loading images…")
                .frame(maxWidth: .infinity)
                .padding(.top, Tokens.Space.s6)
        } else if photos.isEmpty {
            Text("No images match that search.")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
        } else {
            Text("Tap an image to add it to the board.")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
            let onBoard = model.keysOnBoard
            LazyVGrid(columns: sourceColumns, spacing: Tokens.Space.s3) {
                // Pictures only, as on the web app: the credit shows under the photo once it is on
                // the board and selected (there is no hover on a touch screen).
                ForEach(photos) { photo in
                    Button { model.addStock(photo) } label: {
                        SourceTile(preview: .remote(photo.thumbUrl), colour: photo.colour, onBoard: onBoard.contains("stock:\(photo.id)"))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        "\(onBoard.contains("stock:\(photo.id)") ? "On the board" : "Add to board"): \(photo.label), photo by \(photo.photographerName) on Unsplash"
                    )
                }
            }
        }
    }

    private func load() async {
        guard let api = app.backend?.webAPI else { return }
        let key = StockSearchCache.key(query: query, orientation: orientation, colour: colour)
        if let cached = StockSearchCache.photos(for: key) {
            photos = cached
            failure = nil
            loading = false
            return
        }
        do {
            let result = try await api.searchStock(query: query, orientation: orientation, color: colour)
            guard !Task.isCancelled else { return }
            StockSearchCache.keep(result.photos, for: key)
            photos = result.photos
            failure = nil
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            photos = []
            switch error as? WebAPIError {
            case .signedOut: failure = .signedOut
            case .unavailable: failure = .unavailable
            case .tooManyRequests, .dailyLimit: failure = .busy
            default: failure = .failed
            }
        }
        loading = false
    }
}

// MARK: Library

/// Pictures made in the person's brands. Tapping one copies it onto the board.
private struct LibrarySourceView: View {
    let model: StyleStudioModel
    @Environment(AppModel.self) private var app
    @State private var library = LibraryModel()
    @State private var search = ""
    /// Pictures being read from the Library, by entry.
    @State private var adding: Set<String> = []
    @State private var failed: String?

    private var api: EmbelWebAPI? { app.backend?.webAPI }

    private var entries: [LibraryEntry] {
        let pictures = library.items.filter { $0.displayedVersion?.canPreview == true }
        let all = LibraryBrand.group(pictures, numbered: !library.hasMore, names: [:]).flatMap { $0.sections.flatMap(\.entries) }
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(needle) || $0.brandName.localizedCaseInsensitiveContains(needle) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            HStack(spacing: Tokens.Space.s2) {
                Image(systemName: "magnifyingglass").foregroundStyle(Tokens.Palette.textMuted)
                TextField("Search your Library", text: $search)
                    .font(.embelBody)
            }
            .padding(.horizontal, Tokens.Space.s3)
            .frame(minHeight: Tokens.Size.control)
            .background(Tokens.Palette.bgPaper, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                    .strokeBorder(Tokens.Palette.borderControl, lineWidth: Tokens.Size.border)
            )
            .padding(.horizontal, Tokens.Space.s4)
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                    if let failed { EmbelErrorMessage(text: failed) }
                    content
                }
                .padding(.horizontal, Tokens.Space.s4)
                .padding(.bottom, Tokens.Space.s4)
            }
        }
        .task { await library.show(.everythingMade, using: api) }
    }

    @ViewBuilder private var content: some View {
        switch library.status {
        case .loading:
            ProgressView("Loading your library…")
                .frame(maxWidth: .infinity)
                .padding(.top, Tokens.Space.s6)
        case .failed:
            EmbelErrorMessage(text: "Your library couldn’t be loaded. Check your connection, then try again.")
            Button("Try again") { Task { await library.reload(using: api) } }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .fixedSize()
        case .loaded:
            if entries.isEmpty, !library.hasMore {
                Text("No pictures in your Library yet. Logo concepts, direction boards and brand images you make appear here.")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
            let onBoard = model.keysOnBoard
            LazyVGrid(columns: sourceColumns, spacing: Tokens.Space.s3) {
                ForEach(entries) { entry in
                    let key = "library:\(entry.item.displayedVersion?.versionId.lowercased() ?? "")"
                    Button { Task { await add(entry) } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            AssetPicture(version: entry.item.displayedVersion, side: 320)
                                .aspectRatio(1, contentMode: .fit)
                                .background(Tokens.Palette.bgSunken)
                                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    if adding.contains(entry.id) {
                                        ProgressView().padding(Tokens.Space.s1)
                                    } else if onBoard.contains(key) {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(Tokens.Palette.onAccent)
                                            .frame(width: 22, height: 22)
                                            .background(Tokens.Palette.accent, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                                            .padding(Tokens.Space.s1)
                                    }
                                }
                            Text(entry.name)
                                .font(.embelCaption)
                                .foregroundStyle(Tokens.Palette.text)
                                .lineLimit(1)
                            Text(entry.brandName)
                                .font(.embelCaption)
                                .foregroundStyle(Tokens.Palette.textMuted)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(adding.contains(entry.id))
                    .accessibilityLabel("\(onBoard.contains(key) ? "On the board" : "Add to board"): \(entry.name), \(entry.brandName)")
                }
            }
            if library.hasMore {
                Button(library.loadingMore ? "Loading…" : "Load more") { Task { await library.loadMore(using: api) } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .disabled(library.loadingMore)
            }
        }
    }

    private func add(_ entry: LibraryEntry) async {
        guard let api, let version = entry.item.displayedVersion, !adding.contains(entry.id) else { return }
        let key = "library:\(version.versionId.lowercased())"
        if model.keysOnBoard.contains(key) {
            model.addLibrary(versionId: version.versionId, label: entry.name, data: Data())
            return
        }
        adding.insert(entry.id)
        failed = nil
        defer { adding.remove(entry.id) }
        do {
            let data = try await api.file(of: version)
            model.addLibrary(versionId: version.versionId, label: entry.name, data: data)
        } catch is CancellationError {
        } catch {
            failed = "\(entry.name) of \(entry.brandName) couldn’t be added. Try again."
        }
    }
}

// MARK: Upload

/// Pictures from the device: Photos or Files. PNG, JPEG or WebP, at most 10 MB each; larger or
/// other pictures are redrawn as JPEG to fit.
private struct UploadSourceView: View {
    struct Upload: Identifiable {
        let key: String
        let data: Data
        let mimeType: String
        let name: String
        let size: CGSize
        var id: String { key }
    }

    let model: StyleStudioModel
    @State private var picked: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var uploads: [Upload] = []
    @State private var reading = false
    @State private var problem: String?

    private var room: Int { max(0, StyleLimits.maxImages - model.board.count) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                Text("Photos, posters, packaging, anything with a look you like. PNG, JPEG or WebP.")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                HStack(spacing: Tokens.Space.s2) {
                    PhotosPicker(selection: $picked, maxSelectionCount: max(1, room), matching: .images) {
                        Label("Photos", systemImage: "photo.on.rectangle")
                    }
                    .buttonStyle(EmbelButtonStyle())
                    Button { importing = true } label: { Label("Files", systemImage: "folder") }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                }
                .disabled(room == 0 || reading)
                if reading { ProgressView("Reading pictures…") }
                if let problem { EmbelErrorMessage(text: problem) }
                if !uploads.isEmpty {
                    let onBoard = model.keysOnBoard
                    LazyVGrid(columns: sourceColumns, spacing: Tokens.Space.s3) {
                        ForEach(uploads) { upload in
                            Button { add(upload) } label: {
                                SourceTile(preview: .local(upload.data), onBoard: onBoard.contains(upload.key))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(onBoard.contains(upload.key) ? "On the board" : "Add to board"): \(upload.name)")
                        }
                    }
                }
            }
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.bottom, Tokens.Space.s4)
        }
        .onChange(of: picked) {
            let items = picked
            guard !items.isEmpty else { return }
            picked = []
            Task { await read(photos: items) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.png, .jpeg, .webP, .image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await read(files: urls) }
        }
    }

    private func add(_ upload: Upload) {
        model.addUpload(key: upload.key, data: upload.data, mimeType: upload.mimeType, name: upload.name, size: upload.size)
    }

    private func read(photos items: [PhotosPickerItem]) async {
        reading = true
        defer { reading = false }
        var skipped = 0
        for (index, item) in items.enumerated() {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let upload = Self.prepare(data, type: item.supportedContentTypes.first, name: "Photo \(uploads.count + index + 1)")
            else { skipped += 1; continue }
            uploads.insert(upload, at: 0)
            add(upload)
        }
        report(skipped)
    }

    private func read(files urls: [URL]) async {
        reading = true
        defer { reading = false }
        var skipped = 0
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let type = UTType(filenameExtension: url.pathExtension)
            guard let data = try? Data(contentsOf: url),
                  let upload = Self.prepare(data, type: type, name: url.deletingPathExtension().lastPathComponent)
            else { skipped += 1; continue }
            uploads.insert(upload, at: 0)
            add(upload)
        }
        report(skipped)
    }

    private func report(_ skipped: Int) {
        problem = skipped == 0 ? nil
            : "\(skipped == 1 ? "1 file wasn’t" : "\(skipped) files weren’t") added. Use PNG, JPEG or WebP pictures; the board holds \(StyleLimits.maxImages) images."
    }

    /// A PNG, JPEG or WebP within the limit is sent as it is; anything else is redrawn as JPEG, at
    /// most 2048 points on its long side (the size the board keeps).
    private static func prepare(_ data: Data, type: UTType?, name: String) -> Upload? {
        guard let image = UIImage(data: data) else { return nil }
        let size = image.size
        let key = "upload:\(UUID().uuidString.lowercased())"
        let mimeType: String? = switch type {
        case .some(let type) where type.conforms(to: .png): "image/png"
        case .some(let type) where type.conforms(to: .jpeg): "image/jpeg"
        case .some(let type) where type.conforms(to: .webP): "image/webp"
        default: nil
        }
        if let mimeType, data.count <= StyleLimits.uploadMaxBytes {
            return Upload(key: key, data: data, mimeType: mimeType, name: name, size: size)
        }
        let longest = max(size.width, size.height)
        let scale = min(1, 2048 / max(1, longest))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let redrawn = UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = redrawn.jpegData(compressionQuality: 0.88), jpeg.count <= StyleLimits.uploadMaxBytes else { return nil }
        return Upload(key: key, data: jpeg, mimeType: "image/jpeg", name: name, size: target)
    }
}

/// Stock searches kept for an hour while the app runs, as the web screen keeps them: switching
/// tabs or reopening the screen doesn't search Unsplash again (the key allows a limited number an hour).
@MainActor
private enum StockSearchCache {
    private static var entries: [String: (photos: [StockPhoto], at: Date)] = [:]
    private static let lifetime: TimeInterval = 3_600

    static func key(query: String, orientation: String?, colour: String?) -> String {
        "\(query.lowercased())|\(orientation ?? "")|\(colour ?? "")"
    }

    static func photos(for key: String) -> [StockPhoto]? {
        guard let entry = entries[key] else { return nil }
        guard Date().timeIntervalSince(entry.at) < lifetime else {
            entries[key] = nil
            return nil
        }
        return entry.photos
    }

    static func keep(_ photos: [StockPhoto], for key: String) {
        entries[key] = (photos, Date())
    }
}
