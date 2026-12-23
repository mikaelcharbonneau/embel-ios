import SwiftUI

/// The web app's `.e-button`: 44 points tall, 6-point corners, flat. Primary is ink on paper text.
/// Pressed, it changes colour at once and keeps its size (`docs/motion.md` in the web app's repository).
struct EmbelButtonStyle: ButtonStyle {
    enum Variant { case primary, secondary }
    var variant: Variant = .primary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
        configuration.label
            .font(.embelLabel)
            .lineLimit(1)
            .padding(.horizontal, Tokens.Space.s4)
            .frame(maxWidth: .infinity, minHeight: Tokens.Size.control)
            .foregroundStyle(foreground)
            .background(background(pressed: configuration.isPressed), in: shape)
            .overlay(shape.strokeBorder(border, lineWidth: Tokens.Size.border))
            .contentShape(shape)
    }

    private var foreground: Color {
        guard isEnabled else { return Tokens.Palette.textMuted }
        return variant == .primary ? Tokens.Palette.onAccent : Tokens.Palette.text
    }

    private func background(pressed: Bool) -> Color {
        // Disabled buttons stay readable: a muted fill, not a faded control.
        guard isEnabled else { return Tokens.Palette.bgSunken }
        switch variant {
        case .primary: return pressed ? Tokens.Palette.accentPressed : Tokens.Palette.accent
        case .secondary: return pressed ? Tokens.Palette.bgPressed : Tokens.Palette.bgPaper
        }
    }

    private var border: Color {
        isEnabled && variant == .secondary ? Tokens.Palette.border : .clear
    }
}

/// A labelled text field (`.e-field`): the label above, a 1-point control border, 6-point corners.
struct EmbelField<Content: View>: View {
    let label: String
    var error: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s2) {
            Text(label)
                .font(.embelLabel)
                .foregroundStyle(Tokens.Palette.text)
            content
                .font(.embelBody)
                .foregroundStyle(Tokens.Palette.text)
                .padding(.horizontal, Tokens.Space.s3)
                .frame(minHeight: Tokens.Size.control)
                .background(
                    Tokens.Palette.bgPaper,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                        .strokeBorder(
                            error == nil ? Tokens.Palette.borderControl : Tokens.Palette.textDanger,
                            lineWidth: Tokens.Size.border
                        )
                )
            if let error {
                Text(error)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textDanger)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// The prompt box: a growing text field with its Send button, on one bordered surface. Anything
/// placed in `above` (choices to send, for example) sits on the same surface, over the field. Where
/// the person can choose an AI model, the buttons get a row of their own under the field.
struct EmbelComposer<Above: View>: View {
    @Binding var text: String
    let placeholder: String
    let label: String
    /// Send is off while the field is empty, and whenever this is false.
    var enabled = true
    var focused: FocusState<Bool>.Binding
    /// Shows the "Add from your Library" button before the field when set.
    var onAttach: (() -> Void)? = nil
    /// The attach button is off, for example when the box is full.
    var attachEnabled = true
    /// Offers the AI model that answers, once the server lists more than Embel's default.
    var models: AIModelChoice? = nil
    var onSend: () -> Void
    @ViewBuilder var above: Above

    private var canSend: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return enabled && !trimmed.isEmpty && trimmed.count <= 12_000
    }

    /// The buttons sit under the field instead of beside it.
    private var stacked: Bool { models?.hasChoice == true }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            above
            // The field keeps its place in both layouts, so it keeps the keyboard when the model
            // list arrives while someone is typing.
            HStack(alignment: .bottom, spacing: Tokens.Space.s2) {
                if !stacked { attachButton }
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .font(.embelBody)
                    .foregroundStyle(Tokens.Palette.text)
                    .focused(focused)
                    .padding(.vertical, Tokens.Space.s3)
                    .accessibilityLabel(label)
                    #if os(macOS)
                    // On a Mac keyboard Return sends, as in the web app; Option-Return starts a new line.
                    .onSubmit(send)
                    #endif
                if !stacked { sendButton }
            }
            .padding(.leading, stacked || onAttach == nil ? Tokens.Space.s4 : Tokens.Space.s1)
            .padding(.trailing, stacked ? Tokens.Space.s4 : Tokens.Space.s1)
            if stacked, let models {
                HStack(spacing: 0) {
                    attachButton
                    AIModelMenu(models: models)
                    Spacer(minLength: Tokens.Space.s2)
                    sendButton
                }
                .padding(.horizontal, Tokens.Space.s1)
            }
        }
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(Tokens.Palette.borderControl, lineWidth: Tokens.Size.border))
    }

    @ViewBuilder private var attachButton: some View {
        if let onAttach {
            Button(action: onAttach) {
                Image(systemName: "photo.on.rectangle")
                    .font(.embelLabel)
                    .foregroundStyle(enabled && attachEnabled ? Tokens.Palette.text : Tokens.Palette.textDisabled)
                    .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!enabled || !attachEnabled)
            .accessibilityLabel("Add from your Library")
        }
    }

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.embelLabel)
                .frame(width: 36, height: 36)
                .foregroundStyle(canSend ? Tokens.Palette.onAccent : Tokens.Palette.textMuted)
                .background(
                    canSend ? Tokens.Palette.accent : Tokens.Palette.bgSunken,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                )
                .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .accessibilityLabel("Send")
    }

    private func send() {
        guard canSend else { return }
        Haptics.play(.send)
        onSend()
    }
}

extension EmbelComposer where Above == EmptyView {
    init(
        text: Binding<String>, placeholder: String, label: String, enabled: Bool = true,
        focused: FocusState<Bool>.Binding, onSend: @escaping () -> Void
    ) {
        self.init(text: text, placeholder: placeholder, label: label, enabled: enabled, focused: focused, onSend: onSend) {
            EmptyView()
        }
    }
}

/// A titled group of rows on one paper surface, with hairlines between the rows: Embel's flat take
/// on an inset grouped list. Rows are `EmbelGroupRow`s or anything 44 points tall, with an
/// `EmbelGroupDivider` between each two (written out, as the app still supports iOS 17).
struct EmbelGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Tokens.Space.s2) {
            Text(title)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .padding(.horizontal, Tokens.Space.s4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(Tokens.Palette.bgPaper, in: shape)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
        }
    }
}

/// A tappable row in an `EmbelGroup`: no chrome of its own, the pressed fill while pressed.
struct EmbelRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Tokens.Palette.bgPressed : .clear)
    }
}

/// The hairline between two rows of an `EmbelGroup`, inset to the rows' text.
struct EmbelGroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(Tokens.Palette.border)
            .frame(height: Tokens.Size.border)
            .padding(.leading, Tokens.Space.s4)
            .accessibilityHidden(true)
    }
}

/// One row of an `EmbelGroup`: a title, an optional line under it, an optional value on the right,
/// and a chevron when tapping it goes somewhere.
struct EmbelGroupRow: View {
    enum Role { case normal, destructive }

    let title: String
    var subtitle: String?
    var value: String?
    var role: Role = .normal
    var showsChevron = false

    var body: some View {
        HStack(spacing: Tokens.Space.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.embelBody)
                    .foregroundStyle(role == .destructive ? Tokens.Palette.textDanger : Tokens.Palette.text)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Tokens.Space.s2)
            if let value {
                Text(value)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
                    .lineLimit(1)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.embelSmall.weight(.semibold))
                    .foregroundStyle(Tokens.Palette.borderStrong)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Tokens.Space.s4)
        .padding(.vertical, Tokens.Space.s3)
        .frame(minHeight: Tokens.Size.control)
        .contentShape(Rectangle())
    }
}

/// A button's label that keeps its size while the button is busy: the words stay in the layout,
/// unseen, with the spinner over them. Swapping the words for a spinner made a button that hugs its
/// label shrink, and the controls beside it move.
struct BusyLabel<Label: View>: View {
    let busy: Bool
    var tint: Color?
    @ViewBuilder var label: Label

    var body: some View {
        label
            .opacity(busy ? 0 : 1)
            .accessibilityHidden(busy)
            .overlay {
                if busy { ProgressView().tint(tint) }
            }
    }
}

/// Rows that hold a section's place while it loads: the shape of the real rows, their text drawn as
/// grey bars. A lone spinner is shorter than the rows that replace it, so everything under it moved
/// when they arrived.
struct EmbelLoadingRows: View {
    /// What VoiceOver says for the whole block ("Loading the plan").
    let label: String
    var count = 3
    var subtitles = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<max(count, 1), id: \.self) { index in
                if index > 0 { EmbelGroupDivider() }
                EmbelGroupRow(title: "Loading this row", subtitle: subtitles ? "Loading" : nil, value: "Loading")
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

/// An inline error message (`.form-error`).
struct EmbelErrorMessage: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.embelSmall)
            .foregroundStyle(Tokens.Palette.textDanger)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.vertical, Tokens.Space.s3)
            .background(
                Tokens.Palette.bgDangerSoft,
                in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
            )
    }
}

extension View {
    /// Says over a scrolling list that it couldn't be read again, with a way to try. It is pinned at the
    /// bottom: seen from anywhere in the list, and nothing moves under the finger when it comes or goes.
    func refreshNotice(_ text: String, shown: Bool, retry: @escaping @MainActor () async -> Void) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if shown { RefreshNotice(text: text, retry: retry) }
        }
    }
}

private struct RefreshNotice: View {
    let text: String
    let retry: @MainActor () async -> Void
    @State private var trying = false

    var body: some View {
        HStack(spacing: Tokens.Space.s3) {
            Text(text)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textDanger)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                Task {
                    trying = true
                    await retry()
                    trying = false
                }
            } label: {
                BusyLabel(busy: trying) { Text("Try again").underline() }
                    .font(.embelLabel)
                    .foregroundStyle(Tokens.Palette.text)
                    .frame(minHeight: Tokens.Size.control)
            }
            .disabled(trying)
        }
        .padding(.horizontal, Tokens.Space.s4)
        .background(
            Tokens.Palette.bgDangerSoft,
            in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
        )
        .padding(.horizontal, Tokens.Space.s4)
        .padding(.vertical, Tokens.Space.s2)
        .background(Tokens.Palette.bgCanvas)
        // VoiceOver reads it last, after the whole list, so it is said when it comes.
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// A neutral inline message (`.inline-message`): a bordered box for information, not an error.
struct EmbelNotice: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.embelSmall)
            .foregroundStyle(Tokens.Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Space.s4)
            .padding(.vertical, Tokens.Space.s3)
            .overlay(
                RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                    .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
            )
    }
}

/// The page empty state: a small visual, a title, a sentence and an optional action.
struct EmbelEmptyState<Action: View>: View {
    let systemImage: String
    let title: String
    let message: String
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: Tokens.Space.s3) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Tokens.Palette.textMuted)
                .frame(width: Tokens.Size.emptyVisual, height: Tokens.Size.emptyVisual)
                .background(
                    Tokens.Palette.bgSunken,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                )
                .accessibilityHidden(true)
            Text(title)
                .font(.embelTitleMedium)
                .foregroundStyle(Tokens.Palette.text)
            Text(message)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
                .multilineTextAlignment(.center)
            action
                .padding(.top, Tokens.Space.s2)
        }
        .frame(maxWidth: 360)
        .padding(Tokens.Space.s6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension EmbelEmptyState where Action == EmptyView {
    init(systemImage: String, title: String, message: String) {
        self.init(systemImage: systemImage, title: title, message: message) { EmptyView() }
    }
}

/// Leaves the bar's own title out when the page already shows it (iOS 18 and later; earlier
/// versions keep the title in the bar). A Mac window keeps its title.
struct HidesBarTitle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content
        #else
        if #available(iOS 18.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
        #endif
    }
}
