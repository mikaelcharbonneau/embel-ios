import SwiftUI

/// Which AI model answers next, in Home's prompt box and a brand's reply box, as on the web.
struct AIModelMenu: View {
    let models: AIModelChoice

    var body: some View {
        if let chosen = models.chosen {
            Menu {
                ForEach(models.groups) { group in
                    // Embel's default stands alone at the top; the other providers are named.
                    if group.options.first?.id == AIModelOption.defaultId {
                        Section { rows(group.options) }
                    } else {
                        Section(group.provider) { rows(group.options) }
                    }
                }
            } label: {
                HStack(spacing: Tokens.Space.s1) {
                    Text(chosen.name)
                        .font(.embelSmall)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(Tokens.Palette.textMuted)
                .padding(.horizontal, Tokens.Space.s2)
                .frame(height: Tokens.Size.control)
                .contentShape(Rectangle())
            }
            // The reply box sits low, so the menu opens upwards; its order stays as on the web.
            .menuOrder(.fixed)
            .plainMenu()
            .accessibilityLabel("AI model")
            .accessibilityValue(chosen.name)
        }
    }

    /// Each row is a switch, which a menu shows as a tick, with its second text as the subtitle.
    private func rows(_ options: [AIModelOption]) -> some View {
        ForEach(options) { option in
            Toggle(isOn: Binding(
                get: { models.chosen?.id == option.id },
                set: { _ in
                    Haptics.play(.selection)
                    models.choose(option.id)
                }
            )) {
                Text(option.name)
                Text(option.detail)
            }
        }
    }
}
