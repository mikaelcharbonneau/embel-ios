import SwiftUI

// Rename, Delete and Restore for brands, as on the web app's Projects page: a card's options menu
// (also a long press) renames or deletes; Deleted projects restores. Shared by iPhone, iPhone Duo
// and iPad, which all show the same Projects page.

/// Runs one delete or restore at a time and keeps what the page shows about it: which card is busy,
/// the failure with its way out, and the notice once it is done.
@MainActor
@Observable
final class ProjectLifecycleModel {
    struct Notice: Equatable {
        let name: String
        let deleted: Bool
        /// The restored brand, for Open project.
        let brand: Brand?
    }

    struct Failure: Identifiable {
        let id = UUID()
        let name: String
        let deleting: Bool
        let failure: ProjectChangeFailure
        /// What Try again or Check status does.
        let retry: (() -> Void)?
    }

    /// The brand whose change is running.
    private(set) var workingId: String?
    /// True while a lost answer is being checked.
    private(set) var checking = false
    var failure: Failure?
    var notice: Notice?

    /// Moves a brand to Deleted projects (`delete`) or back (restore). `done` runs with the saved
    /// state once the server confirmed it.
    ///
    /// The change is tied to the lifecycle version the list showed, so a brand deleted or restored
    /// elsewhere meanwhile is never changed by mistake. Its saved revision is read just before, since
    /// the brand's conversation adds revisions all the time. `checkRevision` is set only to settle an
    /// earlier request whose answer was lost: nothing is sent then, the brand is only read.
    func change(
        id: String, name: String, lifecycleVersion: Int, delete: Bool,
        api: EmbelWebAPI?, checkRevision: Int? = nil, done: @escaping (ProjectLifecycle) -> Void
    ) {
        guard workingId == nil else { return }
        workingId = id
        checking = checkRevision != nil
        failure = nil
        notice = nil
        Task {
            defer {
                workingId = nil
                checking = false
            }
            guard let api else {
                // Debug sample mode: nothing is saved anywhere.
                done(ProjectLifecycle(
                    id: id, ownerId: "", title: name, currentRevision: 1,
                    lifecycleVersion: lifecycleVersion + 1, deletionState: delete ? .deleted : .active, createdAt: ""
                ))
                return
            }
            var sent: Int?
            do {
                if let checkRevision {
                    sent = checkRevision
                    done(try await api.settleDeletion(
                        id: id, revision: checkRevision, lifecycleVersion: lifecycleVersion, delete: delete
                    ))
                    return
                }
                let current: ProjectLifecycle
                do {
                    current = try await api.projectLifecycle(id: id)
                } catch WebAPIError.signedOut {
                    throw ProjectChangeFailure(message: WebAPIError.signedOut.message, recovery: .none)
                } catch WebAPIError.refused(.some("not_found")) {
                    throw ProjectChangeFailure(
                        message: "This project is no longer available here. Refresh projects to check its current state.",
                        recovery: .refresh
                    )
                } catch let error as WebAPIError {
                    throw ProjectChangeFailure(message: error.message, recovery: .retry)
                }
                guard current.lifecycleVersion == lifecycleVersion, (current.deletionState == .active) == delete else {
                    throw ProjectChangeFailure(
                        message: "This project changed since it was loaded. Refresh projects before trying again.",
                        recovery: .refresh
                    )
                }
                sent = current.currentRevision
                done(try await api.changeDeletion(
                    id: id, revision: current.currentRevision, lifecycleVersion: lifecycleVersion, delete: delete
                ))
            } catch let problem as ProjectChangeFailure {
                let sentRevision = sent
                let again: (() -> Void)?
                switch problem.recovery {
                case .retry:
                    again = { [weak self] in
                        self?.change(id: id, name: name, lifecycleVersion: lifecycleVersion, delete: delete, api: api, done: done)
                    }
                case .checkStatus:
                    again = { [weak self] in
                        self?.change(
                            id: id, name: name, lifecycleVersion: lifecycleVersion, delete: delete, api: api,
                            checkRevision: sentRevision, done: done
                        )
                    }
                case .refresh, .none:
                    again = nil
                }
                failure = Failure(name: name, deleting: delete, failure: problem, retry: again)
            } catch {
                guard !(error is CancellationError) else { return }
                failure = Failure(
                    name: name, deleting: delete,
                    failure: ProjectChangeFailure(
                        message: "This change could not be confirmed. Refresh projects to check its status.",
                        recovery: .refresh
                    ),
                    retry: nil
                )
            }
        }
    }
}

/// The failure of a delete or restore, with its way out: Try again, Check status or Refresh
/// projects, as in the web app's dialog.
struct ProjectFailureAlert: ViewModifier {
    let model: ProjectLifecycleModel
    let refresh: () -> Void

    func body(content: Content) -> some View {
        content.alert(
            title,
            isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } }),
            presenting: model.failure
        ) { failure in
            switch failure.failure.recovery {
            case .retry:
                Button("Try again") { failure.retry?() }
            case .checkStatus:
                Button("Check status") { failure.retry?() }
            case .refresh:
                Button("Refresh projects") { refresh() }
            case .none:
                EmptyView()
            }
            Button("Close", role: .cancel) {}
        } message: { failure in
            Text(failure.failure.message)
        }
        // The page says what happened; the hand feels whether it worked.
        .onChange(of: model.failure?.id) { _, id in
            if id != nil { Haptics.play(.failure) }
        }
        .onChange(of: model.notice) { _, notice in
            if notice != nil { Haptics.play(.success) }
        }
    }

    private var title: String {
        guard let failure = model.failure else { return "" }
        let name = Wording.shortened(failure.name)
        return failure.deleting ? "“\(name)” wasn’t deleted" : "“\(name)” wasn’t restored"
    }
}

/// The card's options: Rename and Delete. A small button in the card's corner, so it never opens
/// the brand by mistake.
struct ProjectCardMenu: View {
    let name: String
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Menu {
            ProjectCardMenuItems(onRename: onRename, onDelete: onDelete)
        } label: {
            Image(systemName: "ellipsis")
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.textMuted)
                .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                .contentShape(Rectangle())
        }
        .plainMenu()
        .accessibilityLabel("Project options for \(name)")
    }
}

/// The same items in the card's menu and in its long-press menu.
struct ProjectCardMenuItems: View {
    let onRename: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onRename) { Label("Rename", systemImage: "pencil") }
        Divider()
        Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
    }
}

/// What happened, at the top of the list, with the way to the brand: "moved to Deleted projects"
/// with View deleted projects, or "restored" with Open project.
struct ProjectNoticeBar: View {
    let text: String
    let action: String
    let onAction: () -> Void
    let onClose: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        HStack(spacing: Tokens.Space.s3) {
            Image(systemName: "checkmark.circle")
                .foregroundStyle(Tokens.Palette.text)
                .accessibilityHidden(true)
            Text(text)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: onAction)
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
                .underline()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, Tokens.Space.s4)
        .padding(.trailing, Tokens.Space.s1)
        .padding(.vertical, Tokens.Space.s1)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
        .accessibilityElement(children: .contain)
    }
}

/// Rename project: the name the brand's card and bar show from then on, even after a brand name
/// is chosen. The chosen brand name, logo and brand kit are not touched.
struct RenameProjectSheet: View {
    let brand: Brand
    /// Saves the name and returns the revision that holds it.
    let save: (String) async throws -> Int
    let onRenamed: (String, Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var value: String
    @State private var fieldError: String?
    @State private var problem: String?
    @State private var saving = false
    @FocusState private var focused: Bool

    /// The web app's limit for `displayName`.
    private static let maxLength = 160

    init(brand: Brand, save: @escaping (String) async throws -> Int, onRenamed: @escaping (String, Int) -> Void) {
        self.brand = brand
        self.save = save
        self.onRenamed = onRenamed
        _value = State(initialValue: brand.name)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                    EmbelField(label: "Project name", error: fieldError) {
                        TextField("Project name", text: $value)
                            .focused($focused)
                            .nameEntry()
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit(submit)
                            .disabled(saving)
                            .onChange(of: value) { _, next in
                                if next.count > Self.maxLength { value = String(next.prefix(Self.maxLength)) }
                                fieldError = nil
                            }
                    }
                    if let problem { EmbelErrorMessage(text: problem) }
                    Button(action: submit) {
                        if saving {
                            ProgressView().tint(Tokens.Palette.textMuted)
                        } else {
                            Text(problem == nil ? "Save name" : "Try again")
                        }
                    }
                    .buttonStyle(EmbelButtonStyle())
                    .disabled(saving)
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: Tokens.Size.fieldMax, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Tokens.Palette.bgCanvas)
            .navigationTitle("Rename project")
            .inlineBarTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(saving)
        .macSheet("Rename project", width: 460, height: 280)
        .onAppear { focused = true }
    }

    private func submit() {
        guard !saving else { return }
        let next = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty else {
            fieldError = "Enter a name."
            focused = true
            return
        }
        if next == brand.name {
            dismiss()
            return
        }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            do {
                let revision = try await save(next)
                onRenamed(next, revision)
                dismiss()
            } catch let failure as ProjectChangeFailure {
                problem = failure.message
            } catch {
                if !(error is CancellationError) {
                    problem = "The name couldn’t be saved. Check your connection and try again."
                }
            }
        }
    }
}
