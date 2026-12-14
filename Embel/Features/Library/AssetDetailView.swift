import SwiftUI

/// One file: its picture at full size, what it is, and a way to save or share it.
struct AssetDetailView: View {
    let entry: LibraryEntry
    @Environment(AppModel.self) private var app
    @State private var file: URL?
    @State private var preparing = false
    @State private var error: String?

    private var version: AssetVersion? { entry.item.displayedVersion }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s5) {
                AssetPicture(version: version, side: 2048)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 240, maxHeight: 520)
                    .background(
                        Tokens.Palette.bgSunken,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    Text(entry.name)
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(entry.brandName)
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                VStack(alignment: .leading, spacing: 0) {
                    if let step = entry.section.step { fact("Made in", step) }
                    if let made = Timestamps.date(from: version?.createdAt ?? entry.item.asset.createdAt) {
                        fact("Made on", made.formatted(date: .abbreviated, time: .omitted))
                    }
                    if let version { fact("File type", version.formatName) }
                    if entry.item.asset.chosen { fact("Status", "Chosen for this brand") }
                }
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.Palette.bgCanvas)
        // Always in reach, whatever the picture's height.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: Tokens.Space.s2) { share }
                .frame(maxWidth: 640 - 2 * Tokens.Space.s6, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Tokens.Space.s6)
                .padding(.vertical, Tokens.Space.s3)
                .background(Tokens.Palette.bgCanvas)
        }
    }

    /// Getting the file is one tap; sharing it is the next, once it is on the device.
    @ViewBuilder private var share: some View {
        if let error { EmbelErrorMessage(text: error) }
        if let file {
            #if os(macOS)
            // A Mac saves a file where the person chooses; sending it is the system's Share menu.
            HStack(spacing: Tokens.Space.s2) {
                Button { MacShare.save(file) } label: {
                    Label("Save…", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(EmbelButtonStyle())
                ShareLink(item: file) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
            }
            #else
            ShareLink(item: file) {
                Label("Save or share", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(EmbelButtonStyle())
            #endif
        } else if let version, version.canRead {
            Button {
                Task { await prepare(version) }
            } label: {
                HStack(spacing: Tokens.Space.s2) {
                    if preparing { ProgressView() }
                    Text(preparing ? "Getting the file…" : "Get this file")
                }
            }
            .buttonStyle(EmbelButtonStyle())
            .disabled(preparing)
        } else {
            Text("This file isn’t available to download.")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
        }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Space.s3) {
            Text(label)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.embelBody)
                .foregroundStyle(Tokens.Palette.text)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
    }

    /// Reads the file, checked against its hash, into a temporary file named for people.
    private func prepare(_ version: AssetVersion) async {
        guard let api = app.backend?.webAPI, !preparing else { return }
        preparing = true
        error = nil
        defer { preparing = false }
        do {
            let data = try await api.file(of: version)
            let name = "\(entry.brandName) \(entry.name)"
                .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines))
                .joined(separator: " ")
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("library-\(version.versionId)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("\(name).\(version.fileExtension)")
            try data.write(to: url, options: .completeFileProtection)
            file = url
        } catch is CancellationError {
            return
        } catch let failure as WebAPIError {
            error = failure.message
        } catch {
            self.error = "The file couldn’t be saved on this \(Platform.deviceName). Free some space and try again."
        }
    }
}
