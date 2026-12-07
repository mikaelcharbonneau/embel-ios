import SwiftUI

/// A brand's page. For now it shows what the list knows; the brand journey (Strategy, Voice,
/// Identity, Assets) comes in later milestones and stays on the web until then.
struct BrandDetailView: View {
    let brand: Brand
    let workspace: Workspace?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    Text(brand.name)
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    if let workspace {
                        Text(workspace.name)
                            .font(.embelSmall)
                            .foregroundStyle(Tokens.Palette.textMuted)
                    }
                }

                VStack(alignment: .leading, spacing: Tokens.Space.s3) {
                    if let createdAt = brand.createdAt {
                        LabeledContent("Created") {
                            Text(createdAt.formatted(date: .long, time: .omitted))
                        }
                        .font(.embelSmall)
                        Divider().overlay(Tokens.Palette.border)
                    }
                    Text("Continue this brand in Embel on the web. Working on a brand from your iPhone is coming next.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                .padding(Tokens.Space.s6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Tokens.Palette.bgPaper,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
                        .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                )
            }
            .padding(Tokens.Space.s6)
            .frame(maxWidth: 792, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle(brand.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
