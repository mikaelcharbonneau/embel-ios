import Testing
@testable import Embel

@Suite("Words built from names and counts")
struct WordingTests {
    @Test("A count takes the word that fits it")
    func counted() {
        #expect(Wording.counted(1, "credit", "credits") == "1 credit")
        #expect(Wording.counted(0, "credit", "credits") == "0 credits")
        #expect(Wording.counted(2, "credit", "credits") == "2 credits")
        #expect(Wording.counted(12_840, "credit", "credits") == "12,840 credits")
    }

    @Test("A short name is quoted whole and a long one by its beginning")
    func shortened() {
        #expect(Wording.shortened("Old Harbor Coffee") == "Old Harbor Coffee")
        #expect(Wording.shortened("  Old Harbor Coffee \n") == "Old Harbor Coffee")
        let exact = String(repeating: "a", count: 60)
        #expect(Wording.shortened(exact) == exact)
        let long = "Aleksandra Wiśniewska-Kowalczyk & Daughters Specialty Coffee Roasters and Bakery of Old Harbor"
        let cut = Wording.shortened(long)
        #expect(cut.count <= 60)
        #expect(cut.hasSuffix("…"))
        #expect(long.hasPrefix(String(cut.dropLast())))
        // The cut never leaves a space before the ellipsis.
        #expect(Wording.shortened("abcd efgh", max: 6) == "abcd…")
    }

    @Test("A long name is cut between characters, never inside one")
    func shortenedKeepsCharactersWhole() {
        let family = String(repeating: "👩‍👩‍👧‍👦", count: 70)
        let cut = Wording.shortened(family)
        #expect(cut == String(repeating: "👩‍👩‍👧‍👦", count: 59) + "…")
    }

    @Test("The square shows the first letter or digit of a name")
    func initial() {
        #expect(Wording.initial(of: "old harbor") == "O")
        #expect(Wording.initial(of: "“Quiet” Hours") == "Q")
        #expect(Wording.initial(of: "- 42 Studio") == "4")
        #expect(Wording.initial(of: "élan") == "É")
        #expect(Wording.initial(of: "☕️") == "☕️")
        #expect(Wording.initial(of: "") == "")
    }
}
