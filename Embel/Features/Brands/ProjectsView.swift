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
    @State private var lifecycle = ProjectLifecycleModel()
    @State private var renaming: Brand?
    @State private var confirmingDelete: Brand?
    @State private var showingDeleted = false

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
                    // In the bar's overflow menu on iPhone, as the website's quiet link beside the title.
                    ToolbarItem(placement: .secondaryAction) {
                        Button { showingDeleted = true } label: {
                            Label("Deleted projects", systemImage: "trash")
                        }
                    }
                }
                .navigationDestination(for: Brand.self) { brand in
                    BrandConversationView(
                        model: BrandConversationModel(projectId: brand.id, api: app.backend?.webAPI, models: app.aiModels),
                        title: brand.name
                    )
                    .id(brand.id)
                }
                .navigationDestination(isPresented: $showingDeleted) {
                    DeletedProjectsView(shell: shell) { brand in
                        showingDeleted = false
                        // Opens once Deleted projects has closed.
                        Task { @MainActor in shell.projectsPath = [brand] }
                    }
                }
                .sheet(item: $renaming) { brand in
                    RenameProjectSheet(brand: brand) { name in
                        // Debug sample mode saves nothing.
                        guard let api = app.backend?.webAPI else { return brand.revision + 1 }
                        return try await api.renameProject(id: brand.id, to: name)
                    } onRenamed: { name, revision in
                        model.renamed(brand.id, to: name, revision: revision)
                    }
                }
                .alert(
                    "Delete “\(Wording.shortened(confirmingDelete?.name ?? ""))”?",
                    isPresented: Binding(get: { confirmingDelete != nil }, set: { if !$0 { confirmingDelete = nil } }),
                    presenting: confirmingDelete
                ) { brand in
                    Button("Delete project", role: .destructive) { delete(brand) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("You can restore it from Deleted projects. Work already started may still finish and use credits.")
                }
                .modifier(ProjectFailureAlert(model: lifecycle) {
                    Task { await shell.reload(using: app.backend) }
                })
                // Another workspace: its projects, without what the last one had open over them.
                .onChange(of: shell.workspaceChanges) {
                    showingDeleted = false
                    lifecycle.notice = nil
                    search = ""
                }
        }
    }

    /// Moves a brand to Deleted projects once the person confirmed.
    private func delete(_ brand: Brand) {
        lifecycle.change(
            id: brand.id, name: brand.name, lifecycleVersion: brand.lifecycleVersion, delete: true, api: app.backend?.webAPI
        ) { _ in
            model.removed(brand.id)
            lifecycle.notice = .init(name: brand.name, deleted: true, brand: nil)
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
            if let notice = lifecycle.notice, notice.deleted {
                ProjectNoticeBar(
                    text: "“\(Wording.shortened(notice.name))” moved to Deleted projects.",
                    action: "View deleted projects",
                    onAction: {
                        lifecycle.notice = nil
                        showingDeleted = true
                    },
                    onClose: { lifecycle.notice = nil }
                )
                .padding(.horizontal, Tokens.Space.s4)
                .padding(.top, Tokens.Space.s2)
            }
            LazyVGrid(columns: columns, spacing: Tokens.Space.s2) {
                ForEach(shown) { brand in
                    card(brand)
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
        // Its own task: a change on screen meanwhile would cancel the one of the pull.
        .refreshable { await Task { await shell.reload(using: app.backend) }.value }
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

    /// A brand's card: tapping opens it; the options button in its corner, or a long press, renames
    /// or deletes it. While it is being deleted it shows so and can't be opened.
    private func card(_ brand: Brand) -> some View {
        let deleting = lifecycle.workingId == brand.id
        let items = ProjectCardMenuItems(
            onRename: { renaming = brand },
            onDelete: { confirmingDelete = brand }
        )
        return NavigationLink(value: brand) { BrandRow(brand: brand, reservesMenu: true) }
            .buttonStyle(.plain)
            .contextMenu { if lifecycle.workingId == nil { items } }
            .overlay(alignment: .topTrailing) {
                if deleting {
                    HStack(spacing: Tokens.Space.s2) {
                        ProgressView()
                        Text(lifecycle.checking ? "Checking status…" : "Moving to Deleted projects…")
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                    .padding(Tokens.Space.s3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .background(Tokens.Palette.bgPaper.opacity(0.85), in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous))
                    .accessibilityElement(children: .combine)
                } else {
                    ProjectCardMenu(name: brand.name, onRename: { renaming = brand }, onDelete: { confirmingDelete = brand })
                        .disabled(lifecycle.workingId != nil)
                        .padding(Tokens.Space.s1)
                }
            }
            .disabled(deleting)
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
    /// Leaves the top corner to the card's options button.
    var reservesMenu = false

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
            if reservesMenu {
                Color.clear.frame(width: Tokens.Size.control - Tokens.Space.s4, height: 1)
            } else {
                Image(systemName: "chevron.right")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, minHeight: Tokens.Size.control, maxHeight: .infinity, alignment: .topLeading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
        .contentShape(shape)
    }
}
