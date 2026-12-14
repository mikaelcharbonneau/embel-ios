import SwiftUI

private func colour(_ hex: String) -> Color {
    let (r, g, b) = SampleStyle.channels(hex.lowercased())
    return Color(red: r / 255, green: g / 255, blue: b / 255)
}

/// A panel of the Rules and Preview steps: paper, a hairline border, 8-point corners.
private struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: Tokens.Space.s3) { content }
            .padding(Tokens.Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.Palette.bgPaper, in: shape)
            .overlay(shape.strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
    }
}

private struct InfoNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Tokens.Space.s2) {
            Image(systemName: "info.circle")
                .foregroundStyle(Tokens.Palette.textMuted)
                .accessibilityHidden(true)
            Text(text)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.text)
        }
        .padding(Tokens.Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.bgSunken, in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous))
    }
}

/// The Rules step: the palette, the five rule cards and the style prompt written from them.
struct StyleRulesView: View {
    let model: StyleStudioModel
    let onRebuild: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    Text(model.name)
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("MUST makes the style, SHOULD is typical, NEVER breaks it. \(Platform.tapCapitalized) a label to change it.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                Button(action: onRebuild) { Label("Rebuild from moodboard", systemImage: "arrow.clockwise") }
                    .buttonStyle(EmbelButtonStyle(variant: .secondary))
                    .fixedSize()
                InfoNote(text: "These are example rules: reading your images isn’t connected yet, so every moodboard gets the same ones.")
                Panel {
                    Text("Palette")
                        .font(.embelTitleSmall)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: Tokens.Space.s3, alignment: .top)], alignment: .leading) {
                        ForEach(model.palette, id: \.hex) { swatch in
                            VStack(alignment: .leading, spacing: 2) {
                                Rectangle()
                                    .fill(colour(swatch.hex))
                                    .frame(height: 48)
                                    .overlay(Rectangle().strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
                                if let name = swatch.name {
                                    Text(name).font(.embelSmall).foregroundStyle(Tokens.Palette.text)
                                }
                                Text(swatch.hex).font(.embelCaption.monospaced()).foregroundStyle(Tokens.Palette.textMuted)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                ForEach(StyleRuleHeading.allCases, id: \.self) { heading in
                    RuleCard(model: model, heading: heading)
                }
                Panel {
                    Text("Style prompt")
                        .font(.embelTitleSmall)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("Written from the rules. It changes as you edit them.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                    Text(model.prompt)
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.text)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(Tokens.Space.s4)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Tokens.Palette.bgCanvas)
    }
}

private struct RuleCard: View {
    let model: StyleStudioModel
    let heading: StyleRuleHeading

    var body: some View {
        let rules = model.rules.filter { $0.heading == heading }
        Panel {
            HStack(spacing: Tokens.Space.s2) {
                Text(heading.title)
                    .font(.embelTitleSmall)
                    .foregroundStyle(Tokens.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                if rules.contains(where: \.inferred) {
                    Text("Inferred")
                        .font(.embelCaption)
                        .foregroundStyle(Tokens.Palette.textMuted)
                        .padding(.horizontal, Tokens.Space.s2)
                        .padding(.vertical, 2)
                        .overlay(
                            RoundedRectangle(cornerRadius: Tokens.Radius.inset, style: .continuous)
                                .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                        )
                        .accessibilityLabel("Inferred: guessed from pictures without a logo or lettering")
                }
            }
            ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                HStack(spacing: Tokens.Space.s2) {
                    Button {
                        Haptics.play(.selection)
                        model.cycle(rule.id)
                    } label: {
                        Text(rule.level.label)
                            .font(.embelCaption.weight(.semibold))
                            .foregroundStyle(rule.level == .must ? Tokens.Palette.onAccent : Tokens.Palette.text)
                            .frame(width: 64, height: 28)
                            .background(
                                rule.level == .must ? Tokens.Palette.accent
                                    : rule.level == .never ? Tokens.Palette.bgDangerSoft : Tokens.Palette.bgSunken,
                                in: RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                            )
                            .frame(minHeight: Tokens.Size.control)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(rule.level.label), change level")
                    TextField(
                        "Describe a rule",
                        text: Binding(get: { rule.text }, set: { model.edit(rule.id, text: $0) }),
                        axis: .vertical
                    )
                    .font(.embelBody)
                    .accessibilityLabel("\(heading.title) rule \(index + 1)")
                    Button { model.removeRule(rule.id) } label: {
                        Image(systemName: "xmark")
                            .font(.embelCaption)
                            .foregroundStyle(Tokens.Palette.textMuted)
                            .frame(width: Tokens.Size.control, height: Tokens.Size.control)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove rule")
                }
            }
            if rules.count < StyleLimits.rulesPerHeadingMax {
                Button { model.addRule(heading) } label: {
                    Label("Add rule", systemImage: "plus")
                        .font(.embelLabel)
                        .foregroundStyle(Tokens.Palette.text)
                        .frame(minHeight: Tokens.Size.control)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// The Preview step: three sample layouts in the palette. Generated sample images come once reading
/// the pictures is connected, on both versions.
struct StylePreviewView: View {
    let model: StyleStudioModel

    private struct Sample {
        let caption: String
        let ratio: CGFloat
        let layout: Layout
    }

    private enum Layout { case post, poster, billboard }

    private static let samples = [
        Sample(caption: "Social post", ratio: 1, layout: .post),
        Sample(caption: "Poster", ratio: 4 / 5, layout: .poster),
        Sample(caption: "Billboard", ratio: 16 / 9, layout: .billboard),
    ]
    private static let words = ["Morning", "Open studio", "Made slowly", "New season", "Welcome", "Soft light"]

    private var colours: [String] {
        model.palette.isEmpty ? ["#efe8dc", "#cdbfa6", "#8c6a4a", "#2e2a25"] : model.palette.map(\.hex)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s4) {
                VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                    Text("Preview")
                        .font(.embelTitleLarge)
                        .foregroundStyle(Tokens.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("Three samples drawn with \(model.name). Samples aren’t saved with the style.")
                        .font(.embelSmall)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                HStack(spacing: Tokens.Space.s2) {
                    Button { model.regenerate() } label: { Label("Regenerate samples", systemImage: "arrow.clockwise") }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .fixedSize()
                    Button("Back to rules") { model.step = .rules }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .fixedSize()
                }
                InfoNote(text: "These are layout sketches in your palette. Generated sample images come once reading your images is connected.")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: Tokens.Space.s4, alignment: .top)], spacing: Tokens.Space.s4) {
                    ForEach(Array(Self.samples.enumerated()), id: \.offset) { index, sample in
                        sampleView(sample, index: index)
                    }
                }
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(Tokens.Space.s4)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.Palette.bgCanvas)
    }

    private func pick(_ index: Int) -> String { colours[(index + model.sampleSeed) % colours.count] }

    private func sampleView(_ sample: Sample, index: Int) -> some View {
        let ground = pick(index * 2)
        let accent = pick(index * 2 + 1)
        let ink: Color = SampleStyle.lightness(ground) > 0.55 * 255 ? Tokens.Palette.text : .white
        let word = Self.words[(index + model.sampleSeed) % Self.words.count]
        return VStack(alignment: .leading, spacing: Tokens.Space.s2) {
            GeometryReader { proxy in
                let size = proxy.size
                ZStack(alignment: .topLeading) {
                    colour(ground)
                    switch sample.layout {
                    case .post:
                        Circle().fill(colour(accent))
                            .frame(width: size.width * 0.42, height: size.width * 0.42)
                            .position(x: size.width * 0.5, y: size.height * 0.42)
                    case .poster:
                        Rectangle().fill(colour(accent))
                            .frame(width: size.width * 0.7, height: size.height * 0.5)
                            .position(x: size.width * 0.5, y: size.height * 0.36)
                    case .billboard:
                        Rectangle().fill(colour(accent))
                            .frame(width: size.width * 0.38, height: size.height)
                            .position(x: size.width * 0.81, y: size.height * 0.5)
                    }
                    Text(word)
                        .font(.system(size: max(14, size.width * 0.08), weight: .light, design: .serif))
                        .foregroundStyle(ink)
                        .padding(size.width * 0.06)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .aspectRatio(sample.ratio, contentMode: .fit)
            .overlay(Rectangle().strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border))
            .accessibilityElement()
            .accessibilityLabel("\(sample.caption) sample in \(ground) and \(accent)")
            Text(sample.caption)
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
        }
    }
}
