import SwiftUI

/// The Projects screen: the brands of the person's current workspace, newest first.
///
/// It is a navigation split view, so it adapts by itself: one column on an iPhone and on iPhone
/// Duo's outer display, the list beside the chosen brand on Duo's inner display, with the system
/// keeping both columns clear of the fold. Toolbar items carry a title and a symbol so the system
/// can show them in a vertical bar or in the overflow menu.
struct BrandsView: View {
    let account: Account
    @Environment(AppModel.self) private var app
    @State private var model = BrandsModel()
    @State private var selection: Brand.ID?
    @State private var creating = false

    var body: some View {
        NavigationSplitView {
            list
                .navigationTitle("Projects")
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button { creating = true } label: {
                            Label("New brand", systemImage: "plus")
                        }
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Section(account.email) {
                                Button(role: .destructive) {
                                    Task { await app.signOut() }
                                } label: {
                                    Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right")
                                }
                            }
                        } label: {
                            Label("Account", systemImage: "person.crop.circle")
                        }
                    }
                }
        } detail: {
            if let brand = model.brands.first(where: { $0.id == selection }) {
                BrandConversationView(
                    model: BrandConversationModel(projectId: brand.id, api: app.backend?.webAPI),
                    title: brand.name
                )
                .id(brand.id)
            } else {
                EmbelEmptyState(
                    systemImage: "square.grid.2x2",
                    title: "Choose a project",
                    message: "Pick a project from the list to see it here."
                )
                .background(Tokens.Palette.bgCanvas)
            }
        }
        .task { await model.reload(using: app.backend) }
        .fullScreenCover(isPresented: $creating) {
            NewBrandView(api: app.backend?.webAPI) {
                creating = false
                Task { await model.reload(using: app.backend) }
            }
        }
    }

    @ViewBuilder private var list: some View {
        switch model.status {
        case .loading:
            ProgressView()
                .accessibilityLabel("Loading your projects")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Tokens.Palette.bgCanvas)
        case .failed:
            EmbelEmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Your projects didn’t load",
                message: "Check your connection and try again."
            ) {
                Button("Try again") {
                    Task { await model.reload(using: app.backend) }
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .fixedSize()
            }
            .background(Tokens.Palette.bgCanvas)
        case .loaded where model.brands.isEmpty:
            EmbelEmptyState(
                systemImage: "sparkles",
                title: "No projects yet",
                message: "Describe your idea and Embel starts by researching your competitors."
            ) {
                Button("New brand") { creating = true }
                    .buttonStyle(EmbelButtonStyle())
                    .fixedSize()
            }
            .background(Tokens.Palette.bgCanvas)
        case .loaded:
            List(selection: $selection) {
                Section {
                    ForEach(model.brands) { brand in
                        BrandRow(brand: brand)
                            .listRowBackground(
                                selection == brand.id ? Tokens.Palette.bgSelected : Tokens.Palette.bgPaper
                            )
                            .listRowSeparatorTint(Tokens.Palette.border)
                    }
                    if model.hasMore {
                        loadMoreRow
                            .listRowBackground(Tokens.Palette.bgPaper)
                            .listRowSeparatorTint(Tokens.Palette.border)
                    }
                } header: {
                    if let workspace = model.workspace {
                        Text(workspace.name)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                            .textCase(nil)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Tokens.Palette.bgCanvas)
            .refreshable { await model.reload(using: app.backend) }
        }
    }

    private var loadMoreRow: some View {
        Button {
            Task { await model.loadMore(using: app.backend) }
        } label: {
            HStack(spacing: Tokens.Space.s2) {
                if model.loadingMore { ProgressView() }
                Text(model.loadMoreFailed ? "Couldn’t load more. Try again" : "Show more projects")
                    .font(.embelLabel)
                    .foregroundStyle(Tokens.Palette.text)
            }
            .frame(maxWidth: .infinity, minHeight: Tokens.Size.control)
        }
        .buttonStyle(.plain)
        .disabled(model.loadingMore)
    }
}

private struct BrandRow: View {
    let brand: Brand

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s1) {
            Text(brand.name)
                .font(.embelTitleSmall)
                .foregroundStyle(Tokens.Palette.text)
                .lineLimit(2)
            if let createdAt = brand.createdAt {
                Text("Created \(createdAt.formatted(date: .abbreviated, time: .omitted))")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
        }
        .padding(.vertical, Tokens.Space.s1)
        .frame(minHeight: Tokens.Size.control, alignment: .leading)
    }
}
