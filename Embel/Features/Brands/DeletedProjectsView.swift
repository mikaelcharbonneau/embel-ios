import SwiftUI

/// The brands in Deleted projects, newest first (the web app's `/brands?state=deleted`).
@MainActor
@Observable
final class DeletedProjectsModel {
    enum Status: Equatable { case loading, loaded, failed }

    private(set) var status: Status = .loading
    private(set) var projects: [DeletedProject] = []
    private(set) var loadingMore = false
    private(set) var loadMoreFailed = false
    @ObservationIgnored private var next: BrandCursor?
    @ObservationIgnored private var generation = 0

    var hasMore: Bool { next != nil }

    /// Brands whose AI work is still being stopped; their status is read again until it settles.
    var settling: [DeletedProject] { projects.filter { $0.state == .stopping || $0.state == .awaitingResolution } }

    func reload(using api: EmbelWebAPI?) async {
        guard let api else {
            #if DEBUG
            loadSample()
            #endif
            return
        }
        generation += 1
        let mine = generation
        if status == .failed { status = .loading }
        do {
            let page = try await api.deletedProjects(after: nil)
            guard mine == generation else { return }
            projects = page.projects
            next = page.next
            loadMoreFailed = false
            status = .loaded
            // A next page that was asked for before belongs after the last list, not after this one.
            generation += 1
        } catch {
            guard mine == generation, !(error is CancellationError) else { return }
            if projects.isEmpty { status = .failed }
        }
    }

    func loadMore(using api: EmbelWebAPI?) async {
        guard let api, let cursor = next, !loadingMore else { return }
        let mine = generation
        loadingMore = true
        loadMoreFailed = false
        defer { loadingMore = false }
        do {
            let page = try await api.deletedProjects(after: cursor)
            guard mine == generation else { return }
            let known = Set(projects.map(\.id))
            projects.append(contentsOf: page.projects.filter { !known.contains($0.id) })
            next = page.next
        } catch {
            guard mine == generation else { return }
            loadMoreFailed = true
        }
    }

    /// Reads the status of brands whose work is still being stopped. Only observes: it never
    /// cancels, restarts or retries anything.
    func refreshSettling(using api: EmbelWebAPI?) async {
        guard let api else { return }
        for project in settling {
            // A reading that fails is simply tried again at the next check, 5 seconds later.
            guard let saved = try? await api.projectLifecycle(id: project.id),
                  let index = projects.firstIndex(where: { $0.id == project.id }),
                  saved.lifecycleVersion >= projects[index].lifecycleVersion
            else { continue }
            if saved.deletionState == .active {
                // Restored elsewhere meanwhile.
                projects.remove(at: index)
                continue
            }
            let old = projects[index]
            projects[index] = DeletedProject(
                id: old.id, name: old.name, revision: saved.currentRevision, lifecycleVersion: saved.lifecycleVersion,
                state: saved.deletionState, createdAt: old.createdAt, cursor: old.cursor
            )
        }
    }

    func removed(_ id: String) {
        projects.removeAll { $0.id == id }
    }

    #if DEBUG
    private func loadSample() {
        let names = ["Old Harbor Coffee", "Quiet Hours"]
        projects = names.enumerated().map { index, name in
            DeletedProject(
                id: "deleted-sample-\(index)", name: name, revision: 3, lifecycleVersion: 1,
                state: index == 0 ? .deleted : .stopping,
                createdAt: Date(timeIntervalSince1970: 1_795_000_000 - Double(index) * 86_400),
                cursor: BrandCursor(createdAt: "", id: "deleted-sample-\(index)")
            )
        }
        status = .loaded
    }
    #endif
}

/// Deleted projects: each brand with Restore. Restoring brings it back to Projects as it was;
/// it never restarts AI work that was stopped.
struct DeletedProjectsView: View {
    let shell: ShellModel
    /// Opens a restored brand.
    let onOpen: (Brand) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(PadChrome.self) private var pad: PadChrome?
    @State private var model = DeletedProjectsModel()
    @State private var lifecycle = ProjectLifecycleModel()
    @State private var search = ""

    private var api: EmbelWebAPI? { app.backend?.webAPI }

    /// The same columns as Projects.
    private var columns: [GridItem] {
        if pad != nil {
            return [GridItem(.adaptive(minimum: 270), spacing: Tokens.Space.s4, alignment: .top)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.s4, alignment: .top), count: widthClass == .regular ? 2 : 1)
    }

    private var shown: [DeletedProject] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.projects }
        return model.projects.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        content
            .background(Tokens.Palette.bgCanvas)
            .navigationTitle("Deleted projects")
            .visitTask { await model.reload(using: api) }
            // Reload in the Mac's View menu.
            .onChange(of: shell.reloadRequests) { Task { await model.reload(using: api) } }
            .task(id: model.settling.map(\.id)) {
                // Every 5 seconds while work is being stopped, as the website checks.
                while !model.settling.isEmpty, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled else { return }
                    await model.refreshSettling(using: api)
                }
            }
            .modifier(ProjectFailureAlert(model: lifecycle) {
                Task {
                    await model.reload(using: api)
                    await shell.reload(using: app.backend)
                }
            })
    }

    @ViewBuilder private var content: some View {
        switch model.status {
        case .loading:
            ProgressView()
                .accessibilityLabel("Loading your deleted projects")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            EmbelEmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Your deleted projects couldn’t be loaded",
                message: "Your work is saved. Check your connection, then try again."
            ) {
                Button("Try again") { Task { await model.reload(using: api) } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        case .loaded where model.projects.isEmpty && lifecycle.notice == nil:
            EmbelEmptyState(
                systemImage: "trash",
                title: "No deleted projects",
                message: "Projects you delete are kept here, and you can restore them."
            )
        case .loaded:
            list
        }
    }

    private var list: some View {
        ScrollView {
            if let notice = lifecycle.notice {
                ProjectNoticeBar(
                    text: "“\(Wording.shortened(notice.name))” restored.",
                    action: "Open project",
                    onAction: {
                        lifecycle.notice = nil
                        if let brand = notice.brand { onOpen(brand) }
                    },
                    onClose: { lifecycle.notice = nil }
                )
                .padding(.horizontal, Tokens.Space.s4)
                .padding(.top, Tokens.Space.s2)
            }
            LazyVGrid(columns: columns, spacing: Tokens.Space.s2) {
                ForEach(shown) { project in
                    DeletedProjectCard(
                        project: project,
                        restoring: lifecycle.workingId == project.id,
                        checking: lifecycle.checking,
                        disabled: lifecycle.workingId != nil
                    ) { restore(project) }
                }
            }
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.top, Tokens.Space.s2)
            VStack(spacing: Tokens.Space.s2) {
                if shown.isEmpty, !search.isEmpty {
                    Text("No deleted projects match “\(search)”.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .padding(.top, Tokens.Space.s6)
                }
                if model.hasMore, !search.isEmpty {
                    Text("Search covers the projects shown. Load more to include older projects.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                if model.hasMore {
                    Button {
                        Task { await model.loadMore(using: api) }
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
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.vertical, Tokens.Space.s2)
        }
        .searchable(text: $search, prompt: "Search deleted projects")
        // Its own task: a change on screen meanwhile would cancel the one of the pull.
        .refreshable { await Task { await model.reload(using: api) }.value }
    }

    private func restore(_ project: DeletedProject) {
        lifecycle.change(
            id: project.id, name: project.name, lifecycleVersion: project.lifecycleVersion, delete: false, api: api
        ) { saved in
            model.removed(project.id)
            let brand = Brand(
                id: project.id, name: project.name, idea: nil, createdAt: project.createdAt, cursor: project.cursor,
                revision: saved.currentRevision, lifecycleVersion: saved.lifecycleVersion
            )
            lifecycle.notice = .init(name: project.name, deleted: false, brand: brand)
            // Projects shows it again.
            Task { await shell.reload(using: app.backend) }
        }
    }
}

private struct DeletedProjectCard: View {
    let project: DeletedProject
    let restoring: Bool
    let checking: Bool
    let disabled: Bool
    let onRestore: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                Text(project.name)
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .lineLimit(2)
                HStack(spacing: Tokens.Space.s2) {
                    Text("Deleted")
                        .font(.embelCaption.weight(.medium))
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .padding(.horizontal, Tokens.Space.s2)
                        .padding(.vertical, 2)
                        .background(
                            Tokens.Palette.bgSunken,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous)
                        )
                    if project.state == .stopping {
                        Text("Cancellation requested")
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }
                if let createdAt = project.createdAt {
                    Text("Created \(createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            Button(action: onRestore) {
                HStack(spacing: Tokens.Space.s2) {
                    if restoring {
                        ProgressView()
                        Text(checking ? "Checking status…" : "Restoring…")
                    } else {
                        Image(systemName: "arrow.uturn.backward")
                        Text("Restore")
                    }
                }
            }
            .buttonStyle(EmbelButtonStyle(variant: .secondary))
            .disabled(disabled)
            .accessibilityLabel(restoring ? "Restoring \(project.name)" : "Restore \(project.name)")
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
    }
}
