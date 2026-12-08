import SwiftUI

/// The Projects tab: the brands of the person's current workspace, newest first, with one wide
/// New brand button at the bottom.
struct ProjectsView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @State private var search = ""
    @State private var searching = false
    @Environment(\.horizontalSizeClass) private var widthClass

    @Environment(PadChrome.self) private var pad: PadChrome?

    /// One column on a phone-width screen, two on a wide one such as iPhone Duo's inner display:
    /// an even number, so the gap between columns falls on the fold. Beside the iPad sidebar, as
    /// many as fit: three in landscape with the sidebar open.
    private var columns: [GridItem] {
        if pad != nil {
            return [GridItem(.adaptive(minimum: 270), spacing: Tokens.Space.s4, alignment: .top)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.s4, alignment: .top), count: widthClass == .regular ? 2 : 1)
    }

    private var model: BrandsModel { shell.brands }

    /// Search looks through the names already on screen.
    private var shown: [Brand] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.brands }
        return model.brands.filter {
            $0.name.localizedCaseInsensitiveContains(query) || ($0.idea?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        @Bindable var shell = shell
        NavigationStack(path: $shell.projectsPath) {
            content
                .background(Tokens.Palette.bgCanvas)
                .navigationTitle("Projects")
                .toolbar {
                    MenuToolbarItem(shell: shell)
                    // A button, so search has a place in the vertical bar on iPhone Duo. On iPad the
                    // system gives search its own place in the bar, and a second button would double it.
                    if pad == nil {
                        ToolbarItem(placement: .primaryAction) {
                            Button { searching = true } label: {
                                Label("Search projects", systemImage: "magnifyingglass")
                            }
                        }
                    }
                }
                .navigationDestination(for: Brand.self) { brand in
                    BrandConversationView(
                        model: BrandConversationModel(projectId: brand.id, api: app.backend?.webAPI),
                        title: brand.name
                    )
                    .id(brand.id)
                }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.status {
        case .loading:
            ProgressView()
                .accessibilityLabel("Loading your projects")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            EmbelEmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Your projects didn’t load",
                message: "Check your connection and try again."
            ) {
                Button("Try again") {
                    Task { await shell.reload(using: app.backend) }
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .fixedSize()
            }
        case .loaded where model.brands.isEmpty:
            EmbelEmptyState(
                systemImage: "sparkles",
                title: "No projects yet",
                message: "Each brand you start is saved here. Describe your idea on Home to begin."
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
            LazyVGrid(columns: columns, spacing: Tokens.Space.s2) {
                ForEach(shown) { brand in
                    NavigationLink(value: brand) { BrandRow(brand: brand) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.top, Tokens.Space.s2)
            VStack(spacing: Tokens.Space.s2) {
                if shown.isEmpty {
                    Text("No projects match “\(search)”.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .padding(.top, Tokens.Space.s6)
                }
                if model.hasMore, search.isEmpty { loadMore }
            }
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.vertical, Tokens.Space.s2)
        }
        .searchable(text: $search, isPresented: $searching, prompt: "Search projects")
        .refreshable { await shell.reload(using: app.backend) }
        .safeAreaInset(edge: .bottom) {
            // In the same columns as the cards, so on a wide screen the button stays on one side of the fold.
            // The iPad sidebar has its own New brand button; in a phone-width window it is put away.
            if pad == nil || pad?.layout == .drawer {
                LazyVGrid(columns: columns) {
                    Button { shell.newBrand() } label: {
                        Label("New brand", systemImage: "plus")
                    }
                    .buttonStyle(EmbelButtonStyle())
                }
                .padding(.horizontal, Tokens.Space.s4)
                .padding(.bottom, Tokens.Space.s3)
            }
        }
    }

    private var loadMore: some View {
        Button {
            Task { await model.loadMore(using: app.backend) }
        } label: {
            HStack(spacing: Tokens.Space.s2) {
                if model.loadingMore { ProgressView() }
                Text(model.loadMoreFailed ? "Couldn’t load more. Try again" : "Show more projects")
            }
        }
        .buttonStyle(EmbelButtonStyle(variant: .secondary))
        .disabled(model.loadingMore)
    }
}

private struct BrandRow: View {
    let brand: Brand

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        HStack(spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                Text(brand.name)
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let idea = brand.idea {
                    Text(idea)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if let createdAt = brand.createdAt {
                    Text("Created \(createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .accessibilityHidden(true)
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, minHeight: Tokens.Size.control, maxHeight: .infinity, alignment: .topLeading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
        .contentShape(shape)
    }
}
