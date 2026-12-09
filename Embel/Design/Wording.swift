import Foundation

/// Words built from what people typed, so one rule holds everywhere a name or a count is shown.
/// The website has the same three in `src/components/ui/text.ts`; keep them saying the same thing.
enum Wording {
    /// "1 credit", "0 credits", "12,840 credits": the count with the word that fits it.
    static func counted(_ count: Int, _ one: String, _ many: String) -> String {
        "\(count.formatted(.number.locale(Locale(identifier: "en_US")))) \(count == 1 ? one : many)"
    }

    /// A name quoted inside a sentence: a title or a notice. A brand's name can be 160 characters,
    /// which would push the question off an alert, so only its beginning is quoted. The whole name
    /// is still on the card or row the sentence is about.
    static func shortened(_ text: String, max: Int = 60) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > max else { return trimmed }
        let start = String(trimmed.prefix(max - 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        return start + "…"
    }

    /// The letter on the small square that stands in for a picture: the first letter or digit, so
    /// a name that begins with a quote mark or a dash still gets a letter. A name with neither
    /// (only emoji, say) gives its first character.
    static func initial(of name: String) -> String {
        let first = name.first { $0.isLetter || $0.isNumber } ?? name.first
        return first.map { String($0).uppercased() } ?? ""
    }
}
