import SwiftUI

/// The web app's `.e-button`: 44 points tall, 6-point corners, flat. Primary is ink on paper text.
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
        case .primary: return pressed ? Tokens.Palette.accentHover : Tokens.Palette.accent
        case .secondary: return pressed ? Tokens.Palette.bgCanvas : Tokens.Palette.bgPaper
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
