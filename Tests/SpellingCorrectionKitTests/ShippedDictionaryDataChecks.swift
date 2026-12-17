//
//  ShippedDictionaryDataChecks.swift
//  SpellingCorrectionKitTests
//
//  DATA CHECKS: what the shipped dictionaries must deliver.
//
//  Every other suite runs the engine on vocabularies it states itself. A
//  failure here is a report on the data, not on the engine: read it as "the
//  dictionary changed", and decide whether the data or the expectation is
//  wrong.
//
//  Known failures are listed in README.md, each with its reason on the test.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct ShippedDictionaryDataChecks {

    private static let latin = try! TestTrie.shipped("latin-gb")
    private static let latinUS = try! TestTrie.shipped("latin-us")
    private static let shavianGB = try! TestTrie.shipped("shavian-gb")

    private func latinOffered(for typed: String) -> [SpellingCorrection] {
        Self.latin.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections
    }

    private func latinPool(for typed: String) -> [String] {
        Self.latin.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map(\.word)
    }

    // MARK: - Latin

    /// The omitted `r` is restored onto the month: the capitalised `February`
    /// (6023) far outranks the lowercase `february` entry (4).
    @Test func febuaryIsCorrectedToTheMonth() {
        let corrections = latinOffered(for: "febuary")
        #expect(corrections.first?.word == "February",
                "got \(corrections.map(\.word))")
        #expect(corrections.first?.substitutionCount == 1)
    }

    /// Typing `i` must reach the pronoun `I`, and nothing else.
    ///
    /// The strip no longer depends on this — the provider promotes `I` over a
    /// far rarer lowercase entry — so this pins the data, not the behaviour.
    ///
    /// KNOWN FAILURE (data): the Latin dictionaries carry a lowercase `i`
    /// entry of its own, read CRD at frequency 0.
    @Test func theLettersISpellOnlyTheCapitalisedPronoun() {
        #expect(Self.latin.exactMatchEntries(for: "i").map(\.word) == ["I"],
                "The pronoun must be the only entry these letters spell")
    }

    /// The other single-letter words are unaffected: `a` is genuinely lowercase
    /// in the source and must stay that way.
    @Test func theArticleStaysLowercase() {
        #expect(Self.latin.exactMatchEntries(for: "a").map(\.word).contains("a"),
                "The article is lowercase in readlex and stays so")
    }

    /// The retired baked misspelling rows made `tha` and `recieve` words, so
    /// they never auto-corrected on space. The clean dictionary must reject
    /// them.
    @Test func formerBakedMisspellingsAreNoLongerValidWords() {
        #expect(!Self.latin.suggestions(for: "tha").isValidWord)
        #expect(!Self.latin.suggestions(for: "recieve").isValidWord)
    }

    /// Inflected forms are stored WHOLE, so ordinary prefix descent reaches
    /// them. This is the premise of not grafting derivations: if these stop
    /// being valid, the dictionary lost entries and that premise needs
    /// re-examining.
    @Test(arguments: [
        "walking", "walked", "quickly", "teachers",
        "helpless", "unhappy", "kindness", "helpfully",
    ])
    func inflectedFormIsAWholeEntryNotAGraft(word: String) {
        #expect(Self.latin.suggestions(for: word).isValidWord,
                "\(word) must be a whole dictionary entry — grafting is unnecessary precisely because it is")
    }

    /// Real words one adjacency slip from a far commoner word stay valid:
    /// validity is what gates auto-correction, so a word that is in the
    /// dictionary is never auto-"corrected" by the QWERTY map.
    @Test func validWordIsStillValid() {
        #expect(Self.latin.suggestions(for: "the").isValidWord)
        #expect(Self.latin.suggestions(for: "receive").isValidWord)
        #expect(Self.latin.suggestions(for: "cord").isValidWord)  // one slip from "word"
        #expect(Self.latin.suggestions(for: "fir").isValidWord)   // one slip from "for"
    }

    /// "were", "wet", "wine" and "wales" all have wh- twins, and validity is
    /// what gates auto-apply: the wh- rule must never make them correctable.
    @Test(arguments: ["were", "wet", "wine", "wales"])
    func wWordWithAWhTwinStaysValid(typed: String) {
        #expect(Self.latin.suggestions(for: typed).isValidWord,
                "\(typed) is a real word and must stay valid")
    }

    /// Several apostrophe-less forms are themselves real words — "cant" (a
    /// slope/jargon), "wont" (accustomed), "were", "shell", "ill". Offering
    /// "we're" for "were" is helpful; silently rewriting it is the corruption
    /// the user reported, so these must stay valid.
    @Test(arguments: ["cant", "wont", "were", "shell", "ill", "well", "hell", "its", "lets"])
    func typedWordThatIsItselfValidStaysValid(typed: String) {
        #expect(Self.latin.suggestions(for: typed).isValidWord,
                "\(typed) is a real word and must stay valid, so it is never auto-corrected")
    }

    /// Both halves of each compound the re-entry tests split must be real
    /// entries with real frequencies — what distinguishes root re-entry from
    /// the rejected affix grafting, where the second frequency would have had
    /// to be invented.
    @Test(arguments: [
        ("blue", "green"), ("open", "access"), ("cat", "lover"),
        ("coffee", "shop"), ("desk", "chair"), ("tree", "house"),
    ])
    func bothHalvesOfAComposedCompoundAreRealEntries(first: String, second: String) {
        #expect(Self.latin.suggestions(for: first).isValidWord,
                "\(first) must be a real entry — root re-entry composes two MEASURED frequencies")
        #expect(Self.latin.suggestions(for: second).isValidWord,
                "\(second) must be a real entry — root re-entry composes two MEASURED frequencies")
    }

    /// The omitted apostrophe reaches the contraction against everything else
    /// the "don" prefix spells.
    @Test func typingDontReachesTheContraction() {
        let corrections = latinOffered(for: "dont").map(\.word)
        #expect(corrections.contains("don't"),
                "dont must offer don't; got \(corrections)")
    }

    /// Mid-typed: the apostrophe has landed but its final letters have not.
    /// The strip must still have something to show, which means the prefix
    /// walk must survive a trailing apostrophe rather than dead-ending on it.
    @Test func aTrailingApostropheStillCompletes() {
        let completions = Self.latin.suggestions(for: "don'").suggestions
        #expect(completions.contains("don't"),
                "don' must complete to don't; got \(completions)")
    }

    /// An unknown word carrying an apostrophe spells no dictionary word, which
    /// is what puts slot 1 on its quoted-literal path.
    @Test func anUnknownContractionIsNotAValidWord() {
        #expect(!Self.latin.suggestions(for: "zyx'q").isValidWord)
        #expect(Self.latin.exactMatchEntries(for: "zyx'q").map(\.word).isEmpty,
                "No dictionary word may resolve these letters")
    }

    /// A noun is offered its plural, its possessive and `-like`, which the
    /// owner wants productive, but not an adjective in `-y`.
    @Test func aNounIsNotOfferedAnAdjectiveInY() {
        #expect(!latinPool(for: "teacher").contains("teachery"),
                "got \(latinPool(for: "teacher").filter { $0.hasPrefix("teacher") })")
    }

    @Test(.disabled("Over-generation is unresolved — the readlex POS column tags `the`, `cannot` and `today` NN1 among their other readings, so the build licenses `thes`, `cannots` and `todays`, and one weight cannot separate those from `dogs`. Awaiting the owner's ruling; see the report."))
    func anInventedPluralNeverLeadsTheOfferedWindow() {
        // What the graft must eventually satisfy, recorded as the requirement
        // rather than as the behaviour.
        for stem in ["sheep", "fish", "the", "beautiful", "woman", "information"] {
            #expect(latinOffered(for: stem).first?.word != stem + "s")
        }
    }

    // MARK: - Latin dialects

    /// The owner: "If I'm doing GB, I want colour not color, just like in the
    /// dictionary."
    @Test(arguments: [
        ("colour", "color"), ("colours", "colors"), ("centre", "center"),
        ("grey", "gray"), ("organise", "organize"), ("greyed", "grayed"),
        ("greys", "grays"), ("ploughed", "plowed"), ("enrolment", "enrollment"),
    ])
    func eachDialectKnowsOnlyItsOwnSpelling(british: String, american: String) {
        #expect(Self.latin.suggestions(for: british).isValidWord, "GB must know \(british)")
        #expect(!Self.latin.suggestions(for: american).isValidWord, "GB must not know \(american)")
        #expect(Self.latinUS.suggestions(for: american).isValidWord, "US must know \(american)")
        #expect(!Self.latinUS.suggestions(for: british).isValidWord, "US must not know \(british)")
    }

    /// `practice` the noun and `program` are British too, so only the British
    /// spelling is one-sided.
    @Test(arguments: [
        ("practise", "practice"), ("practised", "practiced"), ("programmes", "programs"),
    ])
    func onlyTheBritishSpellingIsForeignInUS(british: String, american: String) {
        #expect(Self.latin.suggestions(for: british).isValidWord, "GB must know \(british)")
        #expect(Self.latinUS.suggestions(for: american).isValidWord, "US must know \(american)")
        #expect(!Self.latinUS.suggestions(for: british).isValidWord, "US must not know \(british)")
    }

    @Test(arguments: ["the", "receive", "practice", "program", "meter",
                      "demons", "timbers", "timbres", "meters", "enrolled", "appalling"])
    func aSpellingStandardInBothDialectsIsKnownInBoth(word: String) {
        #expect(Self.latin.suggestions(for: word).isValidWord)
        #expect(Self.latinUS.suggestions(for: word).isValidWord)
    }

    @Test(arguments: [("gb", "colou"), ("us", "colore")])
    func onlyTheDialectWhoseSpellingItIsCompletesAPrefix(dialect: String, prefix: String) {
        let (home, foreign) = dialect == "gb" ? (Self.latin, Self.latinUS) : (Self.latinUS, Self.latin)
        let completions = home.suggestions(for: prefix).suggestions
        #expect(completions.contains { $0.hasPrefix(prefix) }, "\(dialect) completed \(prefix) to \(completions)")
        let foreignCompletions = foreign.suggestions(for: prefix).suggestions
        #expect(!foreignCompletions.contains { $0.hasPrefix(prefix) },
                "the other dialect completed \(prefix) to \(foreignCompletions)")
    }

    // MARK: - Shavian

    /// One letter swapped for the one it is confusable with, in a word common
    /// enough that nothing should outrank it. The engine half is gated on a
    /// stated vocabulary in `ShavianCompoundReachabilityTests`; this checks
    /// that nothing ELSE in the dictionary has come to outrank them.
    ///
    /// KNOWN FAILURE (data), `𐑞𐑺𐑩𐑓`: the intended `𐑞𐑺𐑩𐑝` is there've, and
    /// the dictionary now stores it as `𐑞𐑺'𐑩𐑝`, so no entry spells the
    /// apostrophe-free form any more.
    @Test(arguments: [
        ("𐑛𐑴𐑥𐑑", "𐑛𐑴𐑯𐑑"),        // don't, 𐑥 for 𐑯
        ("𐑝𐑨𐑮𐑦", "𐑝𐑧𐑮𐑦"),        // very, 𐑨 for 𐑧
        ("𐑔𐑧𐑙𐑒", "𐑔𐑨𐑙𐑒"),        // thank, 𐑧 for 𐑨
        ("𐑚𐑤𐑰𐑟", "𐑐𐑤𐑰𐑟"),        // please, 𐑚 for 𐑐
        ("𐑩𐑐𐑬𐑑", "𐑩𐑚𐑬𐑑"),        // about, 𐑐 for 𐑚
        ("𐑝𐑬𐑯𐑛", "𐑓𐑬𐑯𐑛"),        // found, 𐑝 for 𐑓
        ("𐑞𐑺𐑩𐑓", "𐑞𐑺𐑩𐑝"),        // there've, 𐑓 for 𐑝
        ("𐑴𐑯𐑮𐑦", "𐑴𐑯𐑤𐑦"),        // only, 𐑮 for 𐑤
        ("𐑤𐑵𐑒𐑦𐑙", "𐑤𐑫𐑒𐑦𐑙"),      // looking, 𐑵 for 𐑫
        ("𐑑𐑮𐑫𐑔", "𐑑𐑮𐑵𐑔"),        // truth, 𐑫 for 𐑵
    ])
    func aConfusableLetterSwapIsCorrectedToTheIntendedWord(typed: String, intended: String) {
        #expect(!Self.shavianGB.suggestions(for: typed).isValidWord,
                "\(typed) must NOT itself be an entry, or there is nothing to correct")

        let top = Self.shavianGB.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            reachableLigatures: [:],
            maxResults: 5
        ).corrections.map(\.word)
        #expect(top.first == intended,
                "\(typed) must correct to \(intended); got \(top)")
    }

    /// Once confusable swaps (sorry, 𐑤 for 𐑮; most, 𐑯 for 𐑥), these now lead
    /// with a nearer entry, as the owner ruled on 2026-12-01: `𐑕𐑪𐑤𐑦` completes
    /// to solid, and `𐑯𐑴𐑕𐑑` transposes to notes. They no longer exercise a
    /// confusable pair; they record what the data ranks first.
    @Test(arguments: [
        ("𐑕𐑪𐑤𐑦", "𐑕𐑪𐑤𐑦𐑛"),       // solid
        ("𐑯𐑴𐑕𐑑", "𐑯𐑴𐑑𐑕"),        // notes
    ])
    func aSlipLeadsWithTheNearerEntryTheDataRanksFirst(typed: String, leading: String) {
        let top = Self.shavianGB.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            reachableLigatures: [:],
            maxResults: 5
        ).corrections.map(\.word)
        #expect(top.first == leading, "\(typed) must lead with \(leading); got \(top)")
    }
}
