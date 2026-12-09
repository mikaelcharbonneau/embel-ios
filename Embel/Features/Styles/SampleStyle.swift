import Foundation

/// The stand-in for Build style, the same as the web app's (`src/components/styles/sample-style.ts`):
/// a fixed example rule sheet, a palette taken from the board's own colours and a name from the
/// first pictures. Nothing here reads the pictures, and the Rules step says so. Reading them with AI
/// comes later, on both versions at once.
enum SampleStyle {
    struct Built {
        let name: String
        let palette: [StylePaletteColour]
        let rules: [StyleRule]
    }

    private static let exampleRules: [(StyleRuleHeading, [(StyleRuleLevel, String)])] = [
        (.logo, [
            (.must, "A simple wordmark in a light, classic serif"),
            (.should, "A small rounded symbol that can sit alone"),
            (.never, "Heavy outlines, gradients or shine"),
        ]),
        (.type, [
            (.must, "Classic serif headings at a light weight"),
            (.should, "A plain sans serif for small text"),
            (.never, "Condensed or decorative display faces"),
        ]),
        (.colour, [
            (.must, "A warm off-white ground with earthy browns"),
            (.should, "One muted olive green as an accent"),
            (.never, "Bright, saturated colour or pure black"),
        ]),
        (.layout, [
            (.must, "Generous empty space around one subject"),
            (.should, "Calm, centred compositions"),
            (.never, "Crowded grids or many competing elements"),
        ]),
        (.imagery, [
            (.must, "Soft daylight with gentle shadows"),
            (.should, "Natural materials up close: linen, oak, clay"),
            (.never, "Studio flash, gloss or heavy retouching"),
        ]),
    ]

    private static let fallbackPalette = ["#efe8dc", "#cdbfa6", "#8c6a4a", "#6f7559", "#2e2a25"]
    // In lightness order: the olive green (#6f7559) is a little lighter than the clay brown (#8c6a4a).
    private static let paletteNames = ["Ground", "Sand", "Olive", "Clay", "Ink"]

    /// Small words a photo's description starts with, skipped when naming.
    private static let filler: Set<String> = [
        "the", "and", "with", "for", "from", "that", "this", "some", "two", "three", "photo", "close", "view",
    ]

    /// `labels` are what the pictures show, `colours` their average colours (stock photos have one),
    /// and `hasBranding` whether any came from the person's Library.
    static func build(labels: [String], colours: [String], hasBranding: Bool) -> Built {
        // With no branding picture on the board, Logo and Type can only be guessed from the others.
        let rules = exampleRules.flatMap { heading, list in
            list.map { level, text in
                StyleRule(
                    id: UUID().uuidString.lowercased(), heading: heading, level: level, text: text,
                    inferred: !hasBranding && (heading == .logo || heading == .type)
                )
            }
        }
        return Built(name: name(from: labels), palette: palette(from: colours), rules: rules)
    }

    /// Distinct colours from the board, lightest first, filled up to five from a neutral set.
    private static func palette(from boardColours: [String]) -> [StylePaletteColour] {
        var seen = Set<String>()
        var colours: [String] = []
        for hex in boardColours + fallbackPalette {
            let value = hex.lowercased()
            guard !seen.contains(value), isHex(value) else { continue }
            seen.insert(value)
            colours.append(value)
            if colours.count == 5 { break }
        }
        return colours
            .sorted { lightness($0) > lightness($1) }
            .enumerated()
            .map { index, hex in StylePaletteColour(hex: hex, name: index < paletteNames.count ? paletteNames[index] : nil) }
    }

    private static func name(from labels: [String]) -> String {
        let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",.:;-"))
        let words = labels.compactMap { label in
            label.components(separatedBy: separators)
                .first { $0.count > 2 && !filler.contains($0.lowercased()) }
        }
        var unique: [String] = []
        for word in words.map({ $0.lowercased() }) where !unique.contains(word) { unique.append(word) }
        guard let first = unique.first else { return "Untitled style" }
        let name = unique.count > 1 ? "\(first) and \(unique[1])" : first
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// The style prompt, written from the rules in the style library's order: a mood line, the
    /// logo, what the style has (MUST, then SHOULD), then what it never has.
    static func prompt(name: String, rules: [StyleRule]) -> String {
        let usable = rules.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        func text(_ rule: StyleRule) -> String { rule.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let logo = usable.filter { $0.heading == .logo && $0.level != .never }.map(text)
        let rest = usable.filter { $0.heading != .logo }
        let musts = rest.filter { $0.level == .must }.map(text)
        let shoulds = rest.filter { $0.level == .should }.map(text)
        let nevers = usable.filter { $0.level == .never }.map(text)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = ["A \(lowerFirst(trimmedName.isEmpty ? "custom" : trimmedName)) look."]
        func sentence(_ list: [String]) -> String { list.map(lowerFirst).joined(separator: "; ") }
        if !logo.isEmpty { parts.append("The logo: \(sentence(logo)).") }
        if !musts.isEmpty { parts.append("It has \(sentence(musts)).") }
        if !shoulds.isEmpty { parts.append("Often \(sentence(shoulds)).") }
        if !nevers.isEmpty { parts.append("No \(nevers.map(lowerFirst).joined(separator: "; no ")).") }
        return parts.joined(separator: " ")
    }

    private static func lowerFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    static func isHex(_ value: String) -> Bool {
        value.count == 7 && value.first == "#" && value.dropFirst().allSatisfy(\.isHexDigit)
    }

    static func lightness(_ hex: String) -> Double {
        let (r, g, b) = channels(hex)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Red, green and blue from 0 to 255.
    static func channels(_ hex: String) -> (Double, Double, Double) {
        guard isHex(hex), let value = UInt32(hex.dropFirst(), radix: 16) else { return (0, 0, 0) }
        return (Double((value >> 16) & 0xFF), Double((value >> 8) & 0xFF), Double(value & 0xFF))
    }
}
