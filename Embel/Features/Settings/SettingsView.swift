import SwiftUI

/// Settings, as on the web app: Account (profile, sign out, your data), Workspace (switch, name, plan
/// and credits, members and invitations, transfer, delete) and Usage. On iPhone it opens from the
/// Menu; on iPad it is a section of the sidebar.
struct SettingsView: View {
    enum Category: String, CaseIterable, Identifiable {
        case account, workspace, usage
        var id: Self { self }
        var title: String {
            switch self {
            case .account: "Account"
            case .workspace: "Workspace"
            case .usage: "Usage"
            }
        }
    }

    let account: Account
    let shell: ShellModel
    /// On iPad Settings is a section with its own bar; on iPhone it is pushed inside the Menu.
    var standalone = false

    var body: some View {
        if standalone {
            NavigationStack {
                content
                    .toolbar { MenuToolbarItem(shell: shell) }
            }
        } else {
            content
        }
    }

    private var content: some View {
        @Bindable var shell = shell
        return ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                Picker("Settings", selection: $shell.settingsCategory) {
                    ForEach(Category.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                switch shell.settingsCategory {
                case .account: AccountSettingsView(account: account)
                case .workspace: WorkspaceSettingsView(account: account, shell: shell)
                case .usage: UsageSettingsView()
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(Tokens.Space.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { Self.hideKeyboard() }
            }
        }
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle("Settings")
    }

    private static func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

// MARK: Shared parts

/// A settings section: a title, an optional line under it, and its content on one paper panel.
struct SettingsSection<Content: View>: View {
    let title: String
    var hint: String?
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                Text(title)
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                if let hint {
                    Text(hint)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
            }
            content
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
    }
}

/// A short muted line under a control.
struct SettingsNote: View {
    let text: String
    var danger = false

    var body: some View {
        Text(text)
            .font(.embelSmall)
            .foregroundStyle(danger ? Tokens.Palette.textDanger : Tokens.Palette.textMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

enum SettingsDates {
    /// "Dec 8, 2026", in the person's own time zone.
    static func day(_ text: String) -> String {
        guard let date = Timestamps.date(from: text) else { return text }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// A plan's renewal day, in UTC as the website shows it: periods end at midnight UTC, which
    /// the local time zone would show a day early west of UTC.
    static func renewalDay(_ text: String) -> String {
        guard let date = Timestamps.date(from: text) else { return text }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return date.formatted(style)
    }

    static func moment(_ text: String) -> String {
        guard let date = Timestamps.date(from: text) else { return text }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

// MARK: Account

private struct AccountSettingsView: View {
    let account: Account
    @Environment(AppModel.self) private var app
    @State private var profile: AccountProfile?
    @State private var values = AccountProfile.Values(fullName: "", timeZone: "America/Toronto", dateFormat: "friendly")
    @State private var loadFailed = false
    @State private var saveState: SaveState = .idle
    @State private var pending: Task<Void, Never>?
    @State private var exporting = false
    @State private var exportProblem: String?
    @State private var exported: ExportedFile?
    @State private var deletingAccount = false

    enum SaveState: Equatable { case idle, saving, saved, failed(String) }

    private var api: EmbelWebAPI? { app.backend?.webAPI }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s6) {
            SettingsSection(title: "Profile") {
                if loadFailed {
                    EmbelErrorMessage(text: "Your profile couldn’t be loaded. Check your connection and try again.")
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .fixedSize()
                } else {
                    // While the profile is read the form is already there, drawn as placeholders and
                    // switched off, so Sign out and Your data under it stay where they are.
                    VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                        EmbelField(label: "Name") {
                            TextField("Your name", text: $values.fullName)
                                .textContentType(.name)
                        }
                        EmbelGroupRow(title: "Email", value: profile?.email ?? account.email)
                            .padding(.horizontal, -Tokens.Space.s4)
                        // Outside a Form a menu picker shows only its value, so each one carries its label.
                        LabeledContent {
                            Picker("Time zone", selection: $values.timeZone) {
                                ForEach(AccountProfile.timeZones, id: \.self) { Text($0.replacingOccurrences(of: "_", with: " ")).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                        } label: {
                            Text("Time zone").font(.embelBody).foregroundStyle(Tokens.Palette.text)
                        }
                        LabeledContent {
                            Picker("Dates", selection: $values.dateFormat) {
                                Text("Dec 8, 2026").tag("friendly")
                                Text("2026-12-08").tag("iso")
                            }
                            .labelsHidden()
                        } label: {
                            Text("Dates").font(.embelBody).foregroundStyle(Tokens.Palette.text)
                        }
                        saveStatus
                    }
                    .redacted(reason: profile == nil ? .placeholder : [])
                    .disabled(profile == nil)
                    .accessibilityHidden(profile == nil)
                    .overlay {
                        if profile == nil {
                            Color.clear.accessibilityElement().accessibilityLabel("Loading your profile")
                        }
                    }
                }
            }
            SettingsSection(title: "Sign out", hint: "Signs you out on this device.") {
                Button("Sign out") { Task { await app.signOut() } }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
            }
            SettingsSection(title: "Your data", hint: "Download a copy of your brands, files and settings, or delete your account.") {
                HStack(spacing: Tokens.Space.s2) {
                    Button { Task { await export() } } label: {
                        BusyLabel(busy: exporting) { Text("Download my data") }
                    }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .disabled(exporting)
                    .fixedSize()
                    Button("Delete account") { deletingAccount = true }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .foregroundStyle(Tokens.Palette.textDanger)
                        .fixedSize()
                }
                if let exportProblem { SettingsNote(text: exportProblem, danger: true) }
            }
        }
        .task { await load() }
        .onChange(of: values) { _, now in
            guard let profile, now != profile.values else { return }
            scheduleSave()
        }
        .sheet(item: $exported) { file in ShareSheet(items: [file.url]) }
        .fullScreenCover(isPresented: $deletingAccount) { DeleteAccountView(account: account) }
    }

    @ViewBuilder private var saveStatus: some View {
        switch saveState {
        case .idle: EmptyView()
        case .saving: SettingsNote(text: "Saving…")
        case .saved: SettingsNote(text: "Saved")
        case .failed(let message):
            HStack(spacing: Tokens.Space.s2) {
                SettingsNote(text: message, danger: true)
                Button("Try again") { scheduleSave(after: .zero) }
                    .font(.embelSmall)
            }
        }
    }

    private func load() async {
        guard let api else { return }
        loadFailed = false
        do {
            let loaded = try await api.profile()
            profile = loaded
            values = loaded.values
        } catch is CancellationError {
        } catch {
            loadFailed = profile == nil
        }
    }

    /// Profile edits save by themselves after a short pause; "Saved" shows only once the server has them.
    private func scheduleSave(after delay: Duration = .milliseconds(800)) {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let api, let profile else { return }
            var toSave = values
            toSave.fullName = toSave.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard toSave.fullName.count <= 100 else {
                saveState = .failed("Use a name of up to 100 characters.")
                return
            }
            saveState = .saving
            do {
                let saved = try await api.saveProfile(toSave, expectedRevision: profile.revision)
                self.profile = saved
                saveState = .saved
            } catch WebAPIError.busy {
                saveState = .failed("Your profile changed somewhere else. Reload Settings to see it.")
            } catch is CancellationError {
            } catch {
                saveState = .failed("Your changes couldn’t be saved.")
            }
        }
    }

    private func export() async {
        guard let api, !exporting else { return }
        exporting = true
        exportProblem = nil
        defer { exporting = false }
        do {
            let data = try await api.exportData()
            let day = Date().formatted(.iso8601.year().month().day())
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("embel-data-\(day).zip")
            try data.write(to: url, options: .atomic)
            exported = ExportedFile(url: url)
        } catch WebAPIError.tooManyRequests {
            exportProblem = "You can download your data 3 times a day. Try again tomorrow."
        } catch is CancellationError {
        } catch {
            exportProblem = "Your data couldn’t be prepared. Check your connection and try again."
        }
    }
}

struct ExportedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system share sheet, to save a file to Files or send it.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: Usage

private struct UsageSettingsView: View {
    @Environment(AppModel.self) private var app
    @State private var usage: RecordedUsage?
    @State private var failed = false
    @State private var loading = false

    var body: some View {
        SettingsSection(title: "Strategy and Voice requests", hint: "Your latest requests, with the tokens each one used.") {
            if failed {
                EmbelErrorMessage(text: usage == nil
                    ? "Usage couldn’t be loaded. Check your connection, then press Refresh."
                    : "Usage couldn’t be refreshed. The list shows the last results. Check your connection, then press Refresh.")
            }
            if let usage {
                if usage.entries.isEmpty {
                    SettingsNote(text: "No requests yet")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(usage.entries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { EmbelGroupDivider() }
                            EmbelGroupRow(
                                title: entry.title,
                                subtitle: SettingsDates.moment(entry.completedAt),
                                value: entry.tokens.map { "\(($0.totalTokens ?? $0.inputTokens + $0.outputTokens).formatted()) tokens" }
                                    ?? "Not recorded"
                            )
                            .padding(.horizontal, -Tokens.Space.s4)
                        }
                    }
                }
            } else if !failed {
                ProgressView("Loading usage…")
            }
            Button { Task { await load() } } label: {
                BusyLabel(busy: loading) { Label("Refresh", systemImage: "arrow.clockwise") }
            }
            .buttonStyle(EmbelButtonStyle(variant: .secondary))
            .disabled(loading)
            .fixedSize()
        }
        .task { await load() }
    }

    private func load() async {
        guard let api = app.backend?.webAPI, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            usage = try await api.usage()
            failed = false
        } catch is CancellationError {
        } catch {
            failed = true
        }
    }
}
