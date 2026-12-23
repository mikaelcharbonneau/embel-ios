import SwiftUI

/// Settings, Workspace: switch or create a workspace, its name, plan and credits, members and
/// invitations, transfer and delete, with the web app's words and confirmations.
struct WorkspaceSettingsView: View {
    let account: Account
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @State private var list: WorkspaceList?
    @State private var members: WorkspaceMembers?
    @State private var billing: BillingSummary?
    @State private var candidates: [TransferCandidate] = []
    /// Counts the readings of the page, so a slow one can't put back what a newer one replaced.
    @State private var readings = 0
    @State private var loadFailed = false
    @State private var problem: String?
    @State private var busy = false
    @State private var name = ""
    @State private var nameNote: String?
    @State private var inviteEmail = ""
    @State private var inviteNote: String?
    @State private var linkURL: URL?
    @State private var creating = false
    @State private var newName = ""
    @State private var confirm: Confirm?
    @State private var transferTo: String?

    /// Something to confirm, with the workspace it was asked about: the page can turn to another one
    /// while the question is open, and the answer must never reach that one.
    struct Confirm: Identifiable {
        enum Action {
            case remove(WorkspaceMember), leave, newLink, turnOffLink(InviteLink), transfer(TransferCandidate), delete
        }

        let action: Action
        let workspace: WorkspaceSummary

        var id: String {
            switch action {
            case .remove(let member): "\(workspace.id)-remove-\(member.id)"
            case .leave: "\(workspace.id)-leave"
            case .newLink: "\(workspace.id)-new-link"
            case .turnOffLink: "\(workspace.id)-turn-off-link"
            case .transfer(let candidate): "\(workspace.id)-transfer-\(candidate.id)"
            case .delete: "\(workspace.id)-delete"
            }
        }
    }

    private var api: EmbelWebAPI? { app.backend?.webAPI }
    private var current: WorkspaceSummary? { list?.current }
    private var isOwner: Bool { current?.isOwner == true }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s6) {
            if let problem { EmbelErrorMessage(text: problem) }
            if loadFailed, list == nil {
                EmbelErrorMessage(text: "Your workspaces couldn’t be loaded. Check your connection and try again.")
                Button("Try again") { Task { await load() } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            } else if let list, let current {
                switcher(list)
                nameSection(current)
                planSection
                membersSection(current)
                if isOwner { ownerSections(current) }
            } else {
                ProgressView("Loading your workspace…")
            }
        }
        .disabled(busy)
        // Also after the Plans sheet of iPad and Mac, which leaves this page on screen behind it.
        .visitTask(id: shell.plansOpen) { await load() }
        .alert("New workspace", isPresented: $creating) {
            TextField("Workspace name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") { Task { await create() } }
        } message: {
            Text("Brands, credits and a plan of their own. You can rename it later.")
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible, presenting: confirm) { item in
            Button(confirmAction(item), role: .destructive) { Task { await run(item) } }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(confirmBody(item))
        }
        .sharing(Binding(get: { linkURL.map(ExportedFile.init(url:)) }, set: { if $0 == nil { linkURL = nil } }))
    }

    // MARK: Sections

    private func switcher(_ list: WorkspaceList) -> some View {
        SettingsSection(title: "Your workspaces", hint: "Brands, credits and the plan belong to a workspace. Switching changes it on the website too.") {
            VStack(spacing: 0) {
                ForEach(Array(list.workspaces.enumerated()), id: \.element.id) { index, workspace in
                    if index > 0 { EmbelGroupDivider() }
                    let chosen = workspace.id.lowercased() == list.workspaceId.lowercased()
                    Button { Task { await switchTo(workspace) } } label: {
                        HStack {
                            EmbelGroupRow(
                                title: workspace.name,
                                subtitle: "\(workspace.isOwner ? "Owner" : "Member") · \(workspace.memberCount == 1 ? "1 person" : "\(workspace.memberCount) people")"
                            )
                            if chosen {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Tokens.Palette.text)
                                    .padding(.trailing, Tokens.Space.s4)
                            }
                        }
                    }
                    .buttonStyle(EmbelRowButtonStyle())
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .disabled(chosen)
                }
            }
            .padding(.horizontal, -Tokens.Space.s4)
            Button {
                newName = ""
                creating = true
            } label: { Label("New workspace", systemImage: "plus") }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .fixedSize()
        }
    }

    private func nameSection(_ workspace: WorkspaceSummary) -> some View {
        SettingsSection(
            title: "Workspace name",
            hint: workspace.first ? "Your first workspace. It receives the Free plan’s monthly credits." : "Everyone in the workspace sees this name."
        ) {
            if workspace.isOwner {
                EmbelField(label: "Name", error: nameNote) {
                    TextField("Workspace name", text: $name)
                        .submitLabel(.done)
                        .onSubmit { Task { await rename(workspace) } }
                }
                Button("Save name") { Task { await rename(workspace) } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines) == workspace.name)
                    .fixedSize()
            } else {
                Text(workspace.name).font(.embelBody).foregroundStyle(Tokens.Palette.text)
                SettingsNote(text: "Only the workspace’s owner can rename it.")
            }
        }
    }

    @ViewBuilder private var planSection: some View {
        SettingsSection(title: "Plan and credits") {
            if let billing {
                VStack(spacing: 0) {
                    EmbelGroupRow(title: "Plan", value: billing.planName)
                    EmbelGroupDivider()
                    EmbelGroupRow(title: "Credits left this month", value: credits(billing))
                    if let workspace = billing.workspace {
                        EmbelGroupDivider()
                        EmbelGroupRow(title: "People", value: "\(workspace.memberCount) of \(workspace.maxMembers)")
                    }
                }
                .padding(.horizontal, -Tokens.Space.s4)
                if let renewal = renewal(billing) { SettingsNote(text: renewal) }
            } else {
                // The three rows hold their place while the plan is read, so Members and the owner's
                // buttons under this section do not move when it arrives.
                EmbelLoadingRows(label: "Loading the plan")
                    .padding(.horizontal, -Tokens.Space.s4)
            }
            // Neither depends on what is being read, so both are in place from the start.
            if !isOwner { SettingsNote(text: "Only the workspace owner can change the plan.") }
            NavigationLink("See plans") { PlansView(shell: shell) }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .fixedSize()
        }
    }

    private func membersSection(_ workspace: WorkspaceSummary) -> some View {
        SettingsSection(
            title: "Members",
            hint: members.map { overview in
                let used = overview.seats.members + overview.seats.pending
                let pending = overview.seats.pending
                return "\(used) of \(overview.seats.limit) \(overview.seats.limit == 1 ? "person" : "people") on the \(overview.plan.name) plan"
                    + (pending > 0 ? ", including \(pending) pending \(pending == 1 ? "invitation" : "invitations")" : "")
            }
        ) {
            if let members {
                VStack(spacing: 0) {
                    ForEach(Array(members.members.enumerated()), id: \.element.id) { index, member in
                        if index > 0 { EmbelGroupDivider() }
                        HStack {
                            EmbelGroupRow(
                                title: member.label,
                                subtitle: member.email != nil && member.label != member.email ? member.email : nil,
                                value: member.role == "owner" ? "Owner" : nil
                            )
                            if workspace.isOwner, member.role != "owner" {
                                Button("Remove") { confirm = Confirm(action: .remove(member), workspace: workspace) }
                                    .font(.embelSmall)
                                    .foregroundStyle(Tokens.Palette.textDanger)
                                    .padding(.trailing, Tokens.Space.s4)
                            }
                        }
                    }
                }
                .padding(.horizontal, -Tokens.Space.s4)
                if workspace.isOwner {
                    invitations(members, workspace: workspace)
                } else {
                    Button("Leave workspace") { confirm = Confirm(action: .leave, workspace: workspace) }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .foregroundStyle(Tokens.Palette.textDanger)
                        .fixedSize()
                }
            } else {
                // One row for each person the workspace is already known to have.
                EmbelLoadingRows(label: "Loading members", count: workspace.memberCount, subtitles: true)
                    .padding(.horizontal, -Tokens.Space.s4)
            }
        }
    }

    /// Why nobody can be invited right now, as the web's Members section says it.
    private func planRoom(_ seats: WorkspaceMembers.Seats) -> String? {
        if seats.members > seats.limit {
            return "This workspace has more people than its plan includes. Nobody is removed, but you can’t invite anyone until it fits."
        }
        if seats.limit == 1 { return "Your plan is for one person. To invite people, choose a plan with more places." }
        if seats.members + seats.pending >= seats.limit {
            return "Every place on your plan is taken, counting pending invitations. Remove someone or cancel an invitation to invite someone else, or choose a plan with more places."
        }
        return nil
    }

    @ViewBuilder private func invitations(_ members: WorkspaceMembers, workspace: WorkspaceSummary) -> some View {
        let full = members.seats.members + members.seats.pending >= members.seats.limit
        if let room = planRoom(members.seats) { SettingsNote(text: room) }
        if let pending = members.invitations, !pending.isEmpty {
            Text("Pending invitations").font(.embelLabel).foregroundStyle(Tokens.Palette.text)
            VStack(spacing: 0) {
                ForEach(Array(pending.enumerated()), id: \.element.id) { index, invitation in
                    if index > 0 { EmbelGroupDivider() }
                    HStack {
                        EmbelGroupRow(
                            title: invitation.email,
                            subtitle: invitation.expired ? "Expired" : "Expires \(SettingsDates.day(invitation.expiresAt))"
                        )
                        Button("Cancel invitation") { Task { await revoke(invitation.id, workspace: workspace) } }
                            .font(.embelSmall)
                            .padding(.trailing, Tokens.Space.s4)
                    }
                }
            }
            .padding(.horizontal, -Tokens.Space.s4)
        }
        Text("Invite by email").font(.embelLabel).foregroundStyle(Tokens.Palette.text).padding(.top, Tokens.Space.s2)
        EmbelField(label: "Email address", error: inviteNote) {
            TextField("name@example.com", text: $inviteEmail)
                .emailEntry()
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                .submitLabel(.send)
                .onSubmit { Task { await invite(workspace) } }
                .disabled(full)
        }
        Button("Send invitation") { Task { await invite(workspace) } }
            .buttonStyle(EmbelButtonStyle())
            .disabled(full || inviteEmail.trimmingCharacters(in: .whitespaces).isEmpty)
            .fixedSize()
        Text("Invite link").font(.embelLabel).foregroundStyle(Tokens.Palette.text).padding(.top, Tokens.Space.s2)
        SettingsNote(text: members.link.map { $0.expired ? "The last invite link expired on \(SettingsDates.day($0.expiresAt))." : "Anyone with the link can join until \(SettingsDates.day($0.expiresAt))." }
            ?? "Anyone with the link can join until it expires, 7 days after it’s made.")
        HStack(spacing: Tokens.Space.s2) {
            Button(members.link == nil ? "Make an invite link" : "Make a new link") {
                if members.link == nil {
                    Task { await makeLink(workspace) }
                } else {
                    confirm = Confirm(action: .newLink, workspace: workspace)
                }
            }
            .buttonStyle(EmbelButtonStyle(variant: .secondary))
            .disabled(full)
            .fixedSize()
            if let link = members.link, !link.expired {
                Button("Turn off link") { confirm = Confirm(action: .turnOffLink(link), workspace: workspace) }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
        }
    }

    @ViewBuilder private func ownerSections(_ workspace: WorkspaceSummary) -> some View {
        SettingsSection(title: "Transfer ownership", hint: "The new owner takes over billing, members and deleting. You stay a member.") {
            if candidates.isEmpty {
                SettingsNote(text: "Invite someone to this workspace first. You can then hand it over to them.")
            } else {
                Picker("New owner", selection: $transferTo) {
                    Text("Choose a member").tag(String?.none)
                    ForEach(candidates) { Text($0.label).tag(String?.some($0.id)) }
                }
                Button("Transfer workspace") {
                    if let candidate = candidates.first(where: { $0.id == transferTo }) {
                        confirm = Confirm(action: .transfer(candidate), workspace: workspace)
                    }
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .disabled(transferTo == nil)
                .fixedSize()
            }
        }
        SettingsSection(title: "Delete workspace", hint: "Deletes this workspace with its brands, files, credits and plan.") {
            if workspace.first {
                SettingsNote(text: "Your first workspace can only be deleted together with your account.")
            } else {
                Button("Delete workspace") { confirm = Confirm(action: .delete, workspace: workspace) }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .foregroundStyle(Tokens.Palette.textDanger)
                    .fixedSize()
            }
        }
    }

    // MARK: Words

    private func credits(_ billing: BillingSummary) -> String {
        let left = max(0, billing.balance)
        guard let monthly = billing.workspace?.monthlyCredits, monthly > 0 else { return "\(left)" }
        return "\(left) of \(monthly)"
    }

    private func renewal(_ billing: BillingSummary) -> String? {
        let date = SettingsDates.renewalDay(billing.subscription?.currentPeriodEnd ?? billing.periodEnd)
        if let subscription = billing.subscription {
            // While a payment is failing, the month is over already.
            if subscription.status == "past_due" { return nil }
            return subscription.cancelAtPeriodEnd
                ? "The plan ends on \(date). The workspace returns to Free after that."
                : "The plan renews on \(date)."
        }
        if billing.workspace?.monthlyCredits == 0 { return "Free monthly credits go to each person’s first workspace only." }
        return "New credits arrive on \(date)."
    }

    private var confirmTitle: String {
        switch confirm?.action {
        case .remove(let member): "Remove \(Wording.shortened(member.label))?"
        case .leave: "Leave this workspace?"
        case .newLink: "Make a new invite link?"
        case .turnOffLink: "Turn off the invite link?"
        case .transfer(let candidate): "Make \(Wording.shortened(candidate.label)) the owner?"
        case .delete: "Delete \(confirm.map { Wording.shortened($0.workspace.name) } ?? "this workspace")?"
        case nil: ""
        }
    }

    private func confirmBody(_ item: Confirm) -> String {
        switch item.action {
        case .remove: "They lose access to this workspace’s brands and credits right away. Brands and files they made stay in the workspace."
        case .leave: "You lose access to its brands and credits right away. Brands and files you made stay in the workspace. To come back, you’ll need a new invitation."
        case .newLink: "The current link stops working. People who already joined stay."
        case .turnOffLink: "Nobody can join with it anymore. People who already joined stay."
        case .transfer:
            "They take over billing, members and deleting the workspace. You stay a member."
                + (paidThroughApple ? " Apple goes on charging a plan paid through Apple to the account that bought it, until it’s cancelled there." : "")
        case .delete:
            "Its brands, files, credits and plan are deleted for everyone. This can’t be undone."
                + (paidThroughApple ? " A plan paid through Apple isn’t cancelled by this. If you bought it, cancel it first in \(Platform.subscriptionSettings)." : "")
        }
    }

    /// Apple's plans are only cancelled by the person who pays. While the plan isn't known, it may be one.
    private var paidThroughApple: Bool { billing.map { $0.store == "apple" } ?? true }

    private func confirmAction(_ item: Confirm) -> String {
        switch item.action {
        case .remove: "Remove"
        case .leave: "Leave workspace"
        case .newLink: "Make a new link"
        case .turnOffLink: "Turn off link"
        case .transfer: "Transfer workspace"
        case .delete: "Delete workspace"
        }
    }

    private func message(_ error: Error, fallback: String) -> String {
        switch (error as? WebAPIError)?.code {
        case "workspace_limit": "You already own 5 workspaces, the most one person can have."
        case "first_workspace": "Your first workspace can only be deleted together with your account."
        case "workspace_unavailable": "This workspace isn’t available to you anymore."
        case "workspace_full": "Every place on this workspace’s plan is taken, counting pending invitations. Remove someone or cancel an invitation first."
        case "already_member": "This person is already in the workspace."
        case "owner_cannot_leave": "The owner can’t leave the workspace. Transfer it to someone else first."
        case "last_workspace": "You can’t leave your only workspace. Create another workspace first, or ask the owner to remove you."
        case "transfer_owner_limit": "That person already owns 5 workspaces, the most anyone can own. Choose someone else."
        case "invitation_limit": "This workspace has sent as many invitations as it can today. Try again tomorrow."
        case "bot_detected", "app_attest_required": "Invitations can’t be sent from the app yet. Use the website for now."
        default:
            if case .signedOut = error as? WebAPIError { "Your session has ended. Sign in again to continue." } else { fallback }
        }
    }

    // MARK: Actions

    private func load() async {
        guard let api else { return }
        readings += 1
        let mine = readings
        do {
            let loaded = try await api.workspaces()
            guard mine == readings else { return }
            show(loaded)
            loadFailed = false
            if problem == Self.incompleteProblem { problem = nil }
            if let current = loaded.current {
                // Switched on the website or on another device: the rest of the app goes along.
                Task { await shell.follow(current.id, using: app.backend) }
                async let members = api.members(of: current.id)
                async let billing = api.billing(of: current.id)
                async let candidates: [TransferCandidate] = current.isOwner ? api.transferCandidates(for: current.id) : []
                // Each part is read by itself: one that fails keeps what it showed, and the page says so.
                var incomplete = false
                do {
                    let read = try await members
                    if mine == readings {
                        self.members = read
                        if problem == Self.staleMembersProblem { problem = nil }
                    }
                } catch { incomplete = true }
                do {
                    let read = try await billing
                    if mine == readings { self.billing = read }
                } catch { incomplete = true }
                do {
                    let read = try await candidates
                    if mine == readings { self.candidates = read }
                } catch { incomplete = true }
                if incomplete, mine == readings, !Task.isCancelled { problem = Self.incompleteProblem }
            }
        } catch is CancellationError {
        } catch {
            guard mine == readings else { return }
            loadFailed = true
            // With a workspace already on screen the failure has no place of its own: it is said here.
            if list != nil { problem = Self.incompleteProblem }
        }
    }

    /// Shows the workspaces as the server has them. When the person is in another one than before, all
    /// that was read and typed for the last one goes.
    private func show(_ new: WorkspaceList) {
        let turned = new.current?.id != current?.id
        if turned {
            problem = nil
            members = nil
            billing = nil
            candidates = []
            confirm = nil
            transferTo = nil
            nameNote = nil
            inviteEmail = ""
            inviteNote = nil
        }
        // A new name that was typed and not saved yet stays when the page is read again.
        if turned || name == current?.name { name = new.current?.name ?? "" }
        list = new
    }

    private static let incompleteProblem =
        "Some of this workspace’s details couldn’t be loaded. Check your connection, then open Settings again."
    private static let staleMembersProblem =
        "Your change was saved, but the list couldn’t be refreshed. Open Settings again to see it."

    /// Reads the members again after a change that was saved. If that fails, the list on screen
    /// stays as it was and the page says so, instead of the list going blank.
    private func refreshMembers(of workspace: WorkspaceSummary, using api: EmbelWebAPI) async {
        do {
            let read = try await api.members(of: workspace.id)
            // The page may have turned to another workspace meanwhile.
            if workspace.id == current?.id { members = read }
        } catch is CancellationError {
        } catch {
            if workspace.id == current?.id { problem = Self.staleMembersProblem }
        }
    }

    private func perform(_ fallback: String, _ work: () async throws -> Void) async {
        busy = true
        problem = nil
        defer { busy = false }
        do {
            try await work()
        } catch is CancellationError {
        } catch {
            problem = message(error, fallback: fallback)
        }
    }

    private func switchTo(_ workspace: WorkspaceSummary) async {
        guard let api else { return }
        let left = current
        await perform("The workspace couldn’t be switched. Check your connection and try again.") {
            await moved(from: left, to: try await api.switchWorkspace(id: workspace.id))
        }
    }

    /// Follows the person to another workspace, here and in the rest of the app. After leaving one the
    /// server chooses the next, so there is no list yet: the reading tells which it is.
    private func moved(from left: WorkspaceSummary?, to new: WorkspaceList?) async {
        if let new { show(new) } else { list = nil }
        shell.moved(from: left?.id, to: new?.current.map { Workspace(id: $0.id, name: $0.name, role: $0.role) })
        async let brands: Void = shell.reload(using: app.backend)
        await load()
        await brands
    }

    private func create() async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, !trimmed.isEmpty, trimmed.count <= 80 else {
            problem = "Use a name of 1 to 80 characters, without line breaks."
            return
        }
        let left = current
        await perform("The workspace couldn’t be created. Check your connection and try again.") {
            // The new workspace becomes the current one straight away, as on the website.
            await moved(from: left, to: try await api.createWorkspace(name: trimmed))
        }
    }

    private func rename(_ workspace: WorkspaceSummary) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, trimmed != workspace.name else { return }
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            nameNote = trimmed.isEmpty ? "Enter a name." : "Use up to 80 characters, without line breaks."
            return
        }
        nameNote = nil
        await perform("The name couldn’t be saved. Check your connection and try again.") {
            show(try await api.renameWorkspace(id: workspace.id, name: trimmed))
            // The answer names the current workspace, which may have been switched on the website.
            if members == nil { await load() }
            await shell.reload(using: app.backend)
        }
    }

    private func invite(_ workspace: WorkspaceSummary) async {
        let email = inviteEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let api, !email.isEmpty else { return }
        guard email.contains("@"), email.split(separator: "@").last?.contains(".") == true, !email.contains(" ") else {
            inviteNote = "Enter a valid email address, like name@example.com."
            return
        }
        inviteNote = nil
        await perform("The invitation couldn’t be created. Try again.") {
            let answer = try await api.invite(email: email, to: workspace.id)
            inviteEmail = ""
            if answer.delivery != "sent" {
                // No email went out: share the invitation's own link instead.
                if let url = answer.url { linkURL = url }
                inviteNote = answer.delivery == "unavailable"
                    ? "Embel can’t send email here. Copy this invitation link and send it to \(email) yourself."
                    : "The email couldn’t be sent. Copy this invitation link and send it to \(email) yourself, or send the invitation again."
            }
            await refreshMembers(of: workspace, using: api)
        }
    }

    private func makeLink(_ workspace: WorkspaceSummary) async {
        guard let api else { return }
        await perform("The invite link couldn’t be changed. Try again.") {
            let answer = try await api.inviteLink(for: workspace.id)
            linkURL = answer.url
            await refreshMembers(of: workspace, using: api)
        }
    }

    private func revoke(_ invitationId: String, workspace: WorkspaceSummary) async {
        guard let api else { return }
        await perform("The invitation couldn’t be cancelled. Try again.") {
            try await api.revokeInvitation(invitationId, in: workspace.id)
            await refreshMembers(of: workspace, using: api)
        }
    }

    private func run(_ item: Confirm) async {
        guard let api else { return }
        let workspace = item.workspace
        switch item.action {
        case .remove(let member):
            await perform("This person couldn’t be removed. Try again.") {
                try await api.removeMember(workspaceId: workspace.id, userId: member.userId)
                await load()
            }
        case .leave:
            guard let me = members?.members.first(where: { $0.email?.lowercased() == account.email.lowercased() }) else {
                problem = "You couldn’t leave the workspace. Try again."
                return
            }
            await perform("You couldn’t leave the workspace. Try again.") {
                try await api.removeMember(workspaceId: workspace.id, userId: me.userId)
                await moved(from: workspace, to: nil)
            }
        case .newLink:
            await makeLink(workspace)
        case .turnOffLink(let link):
            await revoke(link.id, workspace: workspace)
        case .transfer(let candidate):
            await perform("The workspace couldn’t be transferred right now. Nothing was changed. Try again in a moment.") {
                try await api.transfer(workspaceId: workspace.id, to: candidate.userId)
                transferTo = nil
                await load()
            }
        case .delete:
            await perform("The workspace couldn’t be deleted. Check your connection and try again.") {
                await moved(from: workspace, to: try await api.deleteWorkspace(id: workspace.id))
            }
        }
    }
}
