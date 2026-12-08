import SwiftUI

/// The pictures waiting in a prompt or reply box, each with a button to take it out again.
struct AttachmentChips: View {
    let pictures: [AttachedPicture]
    var enabled = true
    let onRemove: (AttachedPicture) -> Void

    var body: some View {
        if !pictures.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Tokens.Space.s2) {
                    ForEach(pictures) { picture in
                        HStack(spacing: Tokens.Space.s1) {
                            Image(systemName: "photo")
                                .font(.embelCaption)
                                .foregroundStyle(Tokens.Palette.textMuted)
                                .accessibilityHidden(true)
                            Text(picture.name)
                                .font(.embelSmall)
                                .foregroundStyle(Tokens.Palette.text)
                                .lineLimit(1)
                                .frame(maxWidth: 180, alignment: .leading)
                            Button { onRemove(picture) } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Tokens.Palette.textMuted)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!enabled)
                            .accessibilityLabel("Remove \(picture.name)")
                        }
                        .padding(.leading, Tokens.Space.s2)
                        .background(Tokens.Palette.bgSunken, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
                    }
                }
                .padding([.horizontal, .top], Tokens.Space.s2)
            }
            .accessibilityLabel("Attached files")
        }
    }
}
