//
//  ShavianSpellingCorrectionTests.swift
//  SpellingCorrectionKitTests
//
//  The Shavian correction walk, ranked against the competition the shipped
//  dictionary puts up.
//
//  Each vocabulary holds the intended words and the words the shipped
//  dictionary ranked near the top of the pool for the same inputs, at their
//  shipped frequencies: a data change cannot move these, and an engine change
//  still meets the competition that mattered.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct ShavianSpellingCorrectionTests {

    /// `omittedLetterIsRestoredByOneInsertion`.
    private static let insertion = TestTrie.synthetic([
        "𐑛𐑧𐑕𐑐𐑼𐑩𐑑": 19_211, "𐑛𐑧𐑕𐑐𐑼𐑩𐑑𐑤𐑦": 4_973, "𐑛𐑦𐑕𐑐𐑼𐑩𐑑": 153, "𐑤𐑨𐑯𐑛𐑩𐑛": 11_481,
        "𐑯𐑰𐑛𐑩𐑛": 78_973, "𐑚𐑤𐑲𐑯𐑛𐑩𐑛": 2_543, "𐑧𐑯𐑛𐑩𐑛": 29_775, "𐑮𐑦𐑟𐑳𐑤𐑑𐑕": 23_478,
        "𐑮𐑦𐑟𐑳𐑤𐑑": 19_823, "𐑕𐑴": 3_438_798, "𐑚𐑦𐑤𐑳𐑝𐑩𐑛": 16_136, "𐑚𐑤𐑳𐑛": 147_913,
        "𐑚𐑦𐑤𐑛𐑦𐑙": 74_492, "𐑚𐑤𐑳𐑛𐑦": 54_026, "𐑛𐑦𐑮𐑧𐑒𐑖𐑩𐑯": 22_341, "𐑛𐑦𐑐𐑮𐑧𐑖𐑩𐑯": 6_192,
        "𐑛𐑦𐑮𐑧𐑒𐑖𐑩𐑯𐑟": 6_678, "𐑦𐑯𐑑𐑮𐑩𐑛𐑿𐑕": 27_302, "𐑦𐑯𐑑𐑮𐑩𐑛𐑿𐑕𐑑": 8_900, "𐑦𐑑": 13_631_703,
        "𐑮𐑦𐑛𐑿𐑕": 4_943, "𐑮𐑦𐑛𐑿𐑕𐑑": 4_901,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    /// `swappedPairIsRestoredByOneTransposition`.
    private static let transposition = TestTrie.synthetic([
        "𐑥𐑧𐑥𐑼𐑦𐑟": 24_000, "𐑥𐑧𐑥𐑼𐑦": 39_331, "𐑗𐑨𐑥𐑐𐑾𐑯": 13_290, "𐑗𐑨𐑥𐑐𐑾𐑯𐑖𐑦𐑐": 5_803,
        "·𐑗𐑨𐑐𐑥𐑩𐑯": 1_834, "𐑒𐑬𐑯𐑕𐑩𐑤": 28_796, "𐑒𐑬𐑯𐑕𐑩𐑤𐑼": 18_048, "𐑯𐑬": 2_298_830,
        "𐑕𐑩𐑤𐑵𐑖𐑩𐑯": 17_830, "𐑥𐑴𐑕𐑑𐑤𐑦": 19_116, "𐑥𐑴𐑕𐑑": 283_006, "𐑦𐑑": 13_631_703,
        "𐑥𐑧𐑤𐑑𐑦𐑙": 3_029, "𐑦𐑟": 7_400_675, "𐑦𐑯𐑓𐑹𐑥𐑛": 10_853, "𐑿𐑯𐑦𐑓𐑹𐑥𐑛": 449,
        "𐑦𐑯𐑓𐑹𐑥": 12_745, "𐑐𐑮𐑩𐑓𐑧𐑕𐑼": 52_026, "𐑐𐑮𐑩𐑓𐑧𐑕𐑼𐑟": 1_598, "𐑐𐑮𐑩𐑓𐑧𐑕": 441,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    @Test(arguments: [
        ("𐑛𐑕𐑐𐑼𐑩𐑑", "𐑛𐑧𐑕𐑐𐑼𐑩𐑑"),          // desperate
        ("𐑤𐑯𐑛𐑩𐑛", "𐑤𐑨𐑯𐑛𐑩𐑛"),            // landed
        ("𐑮𐑦𐑟𐑳𐑑𐑕", "𐑮𐑦𐑟𐑳𐑤𐑑𐑕"),          // results
        ("𐑚𐑦𐑤𐑳𐑩𐑛", "𐑚𐑦𐑤𐑳𐑝𐑩𐑛"),          // beloved
        ("𐑛𐑦𐑮𐑧𐑖𐑩𐑯", "𐑛𐑦𐑮𐑧𐑒𐑖𐑩𐑯"),        // direction
        ("𐑦𐑑𐑮𐑩𐑛𐑿𐑕", "𐑦𐑯𐑑𐑮𐑩𐑛𐑿𐑕"),        // introduce
    ])
    func omittedLetterIsRestoredByOneInsertion(typed: String, correct: String) {
        let corrections = Self.insertion.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).corrections
        #expect(corrections.first?.word == correct,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(corrections.first?.substitutionCount == 1)
    }

    @Test(arguments: [
        ("𐑥𐑧𐑼𐑥𐑦𐑟", "𐑥𐑧𐑥𐑼𐑦𐑟"),          // memories
        ("𐑗𐑨𐑐𐑥𐑾𐑯", "𐑗𐑨𐑥𐑐𐑾𐑯"),          // champion
        ("𐑒𐑯𐑬𐑕𐑩𐑤", "𐑒𐑬𐑯𐑕𐑩𐑤"),          // counsel
        ("𐑥𐑴𐑕𐑤𐑑𐑦", "𐑥𐑴𐑕𐑑𐑤𐑦"),          // mostly
        ("𐑯𐑦𐑓𐑹𐑥𐑛", "𐑦𐑯𐑓𐑹𐑥𐑛"),          // informed
        ("𐑮𐑐𐑩𐑓𐑧𐑕𐑼", "𐑐𐑮𐑩𐑓𐑧𐑕𐑼"),        // professor
    ])
    func swappedPairIsRestoredByOneTransposition(typed: String, correct: String) {
        let corrections = Self.transposition.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).corrections
        #expect(corrections.first?.word == correct,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(corrections.first?.substitutionCount == 1)
    }

    // MARK: - Voicing confusions the owner reported

    /// Discussed, disgusting and the ex- words.
    private static let voicing = TestTrie.synthetic([
        "𐑛𐑦𐑕𐑒𐑳𐑕𐑑": 7_309, "𐑛𐑦𐑕𐑜𐑳𐑕𐑑𐑦𐑙": 20_786, "𐑛𐑦𐑕𐑜𐑳𐑕𐑑": 2_809, "𐑛𐑦𐑕𐑒𐑳𐑕": 30_922,
        "𐑑": 17_099_834, "𐑑𐑵": 1_787_122, "𐑛𐑦𐑕𐑒𐑳𐑕𐑦𐑙": 6_319, "𐑛𐑦𐑕𐑜𐑳𐑕𐑑𐑦𐑙𐑤𐑦": 270,
        "𐑛𐑦𐑕𐑜𐑳𐑕𐑑𐑩𐑛": 1_861, "𐑦𐑜𐑟𐑨𐑥𐑦𐑯": 6_694, "𐑦𐑜𐑟𐑨𐑥𐑦𐑯𐑛": 4_025, "𐑦𐑜𐑟𐑨𐑥": 11_573,
        "𐑦𐑯": 7_344_636, "𐑦𐑯𐑑𐑵": 655_747, "𐑦𐑜𐑟𐑭𐑥𐑐𐑩𐑤": 31_952, "𐑦𐑜𐑟𐑭𐑥𐑐𐑩𐑤𐑟": 2_584,
        "𐑦𐑜𐑟𐑧𐑥𐑐𐑤𐑼𐑦": 1_059, "𐑦𐑜𐑟𐑧𐑥𐑐𐑤𐑦𐑓𐑲𐑛": 85, "𐑐𐑤𐑰𐑟": 842_687,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    /// The typed plurals and their minimal pairs.
    private static let plural = TestTrie.synthetic([
        "𐑐𐑦𐑜𐑟": 10_566, "𐑐𐑦𐑒𐑕": 5_322, "𐑚𐑨𐑜𐑟": 19_374, "𐑚𐑨𐑒𐑕": 6_569,
        "𐑤𐑪𐑒𐑕": 5_484, "𐑤𐑪𐑜𐑟": 2_970, "𐑐𐑦𐑜𐑕𐑑𐑲": 728, "𐑦𐑜𐑟𐑨𐑒𐑑𐑤𐑦": 189_513,
        "𐑐𐑦𐑜": 26_989, "𐑦𐑜𐑟𐑦𐑕𐑑": 28_526, "𐑚𐑧𐑜𐑟": 1_372, "𐑚𐑨𐑜": 69_186,
        "𐑺𐑚𐑨𐑜𐑟": 240, "𐑚𐑮𐑨𐑜𐑟": 193, "𐑤𐑪𐑒𐑕𐑥𐑦𐑔": 787, "𐑤𐑭𐑒𐑕": 2_715,
        "𐑮𐑪𐑒𐑕": 17_463, "𐑚𐑤𐑪𐑒𐑕": 10_311, "𐑤𐑪𐑕𐑑": 222_398,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    private static func bar(for typed: String, in trie: AutocompleteTrie) -> [String] {
        trie.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).corrections.map(\.word)
    }

    /// `𐑛𐑦𐑕𐑒𐑳𐑕𐑑` is itself a word (discussed), so the bar keeps it and
    /// offers corrections beside it. The owner's ask is relative — disgust
    /// "sooner than stripping off the 𐑑" to reach discuss. Disgusting takes
    /// the first slot: it carries the same voicing edit and is seven times
    /// commoner, so only the completion's length penalty separates them.
    @Test func discussedOffersDisgustAheadOfStrippingTheT() {
        let bar = Self.bar(for: "𐑛𐑦𐑕𐑒𐑳𐑕𐑑", in: Self.voicing)
        let disgust = bar.firstIndex(of: "𐑛𐑦𐑕𐑜𐑳𐑕𐑑")
        #expect(disgust != nil, "disgust must be in the bar; got \(bar)")
        if let disgust, let discuss = bar.firstIndex(of: "𐑛𐑦𐑕𐑒𐑳𐑕") {
            #expect(disgust < discuss, "disgust must outrank discuss; got \(bar)")
        }
    }

    @Test func disgustingTypedWithAKCorrectsToDisgusting() {
        let bar = Self.bar(for: "𐑛𐑦𐑕𐑒𐑳𐑕𐑑𐑦𐑙", in: Self.voicing)
        #expect(bar.first == "𐑛𐑦𐑕𐑜𐑳𐑕𐑑𐑦𐑙", "got \(bar)")
    }

    @Test(arguments: [
        ("𐑦𐑒𐑕𐑨𐑥𐑦𐑯", "𐑦𐑜𐑟𐑨𐑥𐑦𐑯"),          // examine
        ("𐑦𐑒𐑕𐑨𐑥𐑐𐑩𐑤", "𐑦𐑜𐑟𐑭𐑥𐑐𐑩𐑤"),        // example, also across trap/bath
    ])
    func voicelessExIsOfferedTheVoicedExWord(typed: String, intended: String) {
        let bar = Self.bar(for: typed, in: Self.voicing)
        #expect(bar.contains(intended), "\(typed) must offer \(intended); got \(bar)")
    }

    /// Outside the ex- prefix, 𐑒𐑕/𐑜𐑟 is mostly a plural ending, and that
    /// voicing is plainly audible. A correctly typed plural must not lead with
    /// its minimal pair.
    @Test(arguments: [
        ("𐑐𐑦𐑜𐑟", "𐑐𐑦𐑒𐑕"),        // pigs, not picks
        ("𐑚𐑨𐑜𐑟", "𐑚𐑨𐑒𐑕"),        // bags, not backs
        ("𐑤𐑪𐑒𐑕", "𐑤𐑪𐑜𐑟"),        // locks, not logs
    ])
    func aTypedPluralIsNotRevoiced(typed: String, minimalPair: String) {
        let bar = Self.bar(for: typed, in: Self.plural)
        #expect(bar.first != minimalPair, "\(typed) must not lead with \(minimalPair); got \(bar)")
    }

    /// Holds can't, the dropped-consonant rival the pricing has to beat.
    private static let trapBath = TestTrie.synthetic([
        "𐑒𐑨𐑑": 53_187, "𐑒𐑭𐑯𐑑": 1_159_931, "𐑒𐑨𐑑𐑕": 13_076, "𐑒𐑷𐑑": 74_060,
        "·𐑒𐑨𐑑": 2_011, "·𐑒𐑨𐑑𐑕": 1_202, "𐑐𐑤𐑭𐑯𐑑": 23_599, "𐑐𐑤𐑭𐑯𐑑𐑕": 11_419,
        "𐑐𐑤𐑨𐑯𐑛": 23_797, "𐑐𐑤𐑧𐑯𐑑𐑦": 36_941, "𐑐𐑤𐑨𐑯𐑩𐑑": 47_564, "𐑐𐑤𐑨𐑯𐑑𐑱𐑖𐑩𐑯": 1_860,
        "𐑒𐑤𐑭𐑕": 76_489, "𐑒𐑤𐑨𐑕𐑦𐑒": 13_308, "𐑒𐑤𐑭𐑕𐑩𐑟": 11_120, "𐑒𐑤𐑨𐑕𐑦𐑓𐑲𐑛": 5_295,
        "𐑒𐑨𐑤𐑕𐑾𐑥": 1_362,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    /// Trap/bath is one cheap substitution in either direction, priced to beat
    /// a dropped consonant: the owner wants cat for 𐑒𐑭𐑑, not can't.
    @Test(arguments: [
        ("𐑒𐑭𐑑", "𐑒𐑨𐑑"),          // cat, 𐑭 for 𐑨
        ("𐑐𐑤𐑨𐑯𐑑", "𐑐𐑤𐑭𐑯𐑑"),      // plant, 𐑨 for 𐑭
        ("𐑒𐑤𐑨𐑕", "𐑒𐑤𐑭𐑕"),        // class, 𐑨 for 𐑭
    ])
    func aTrapBathSwapIsOneCheapSubstitution(typed: String, intended: String) {
        let corrections = Self.trapBath.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).corrections
        #expect(corrections.first?.word == intended,
                "\(typed) should correct to \(intended); got \(corrections.map(\.word))")
        #expect(corrections.first?.substitutionCount == 1)
    }

    /// The silent-𐑑 cases.
    private static let silentT = TestTrie.synthetic([
        "𐑤𐑦𐑕𐑩𐑯": 365_791, "𐑤𐑦𐑕𐑩𐑯𐑦𐑙": 45_564, "𐑤𐑦𐑕𐑑": 59_557, "𐑩𐑯": 1_449_628,
        "·𐑨𐑤𐑦𐑕𐑩𐑯": 14_286, "𐑤𐑦𐑕𐑑𐑩𐑛": 4_233, "𐑩𐑯𐑳𐑞𐑼": 365_421, "𐑓𐑭𐑕𐑩𐑯": 1_719,
        "𐑓𐑭𐑕𐑩𐑯𐑛": 614, "𐑓𐑭𐑕𐑑": 99_084, "𐑓𐑭𐑕𐑑𐑯𐑩𐑕": 17, "𐑝𐑭𐑕𐑑𐑯𐑩𐑕": 316,
        "𐑓𐑭𐑕𐑑𐑩𐑕𐑑": 4_859, "𐑒𐑭𐑕𐑩𐑤": 25_150, "𐑒𐑪𐑕𐑑𐑤𐑦": 1_331, "𐑒𐑭𐑕𐑩𐑤𐑟": 1_326,
        "𐑒𐑪𐑕𐑑𐑩𐑤": 60, "𐑒𐑨𐑕𐑑𐑦𐑤𐑾𐑯": 117, "𐑣𐑱𐑕𐑩𐑯": 643, "𐑣𐑱𐑕𐑩𐑯𐑛": 156,
        "𐑣𐑱𐑕𐑑𐑦𐑯𐑩𐑕": 20, "𐑣𐑱": 1_153_592, "𐑕𐑑𐑨𐑯𐑛": 155_391, "·𐑕𐑱𐑑𐑩𐑯": 7_164,
        "𐑣𐑱𐑑𐑕": 15_968,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    /// A 𐑑 typed after 𐑕 where the word has none. `𐑕𐑑 → 𐑕` is priced above
    /// baseline so that it cannot strip a real past-tense 𐑑, and fasten is
    /// the first of these to fail if it is priced much higher.
    @Test(arguments: [
        ("𐑤𐑦𐑕𐑑𐑩𐑯", "𐑤𐑦𐑕𐑩𐑯"),        // listen
        ("𐑓𐑭𐑕𐑑𐑩𐑯", "𐑓𐑭𐑕𐑩𐑯"),        // fasten
        ("𐑒𐑭𐑕𐑑𐑩𐑤", "𐑒𐑭𐑕𐑩𐑤"),        // castle
        ("𐑣𐑱𐑕𐑑𐑩𐑯", "𐑣𐑱𐑕𐑩𐑯"),        // hasten
    ])
    func aSilentTAfterSIsDropped(typed: String, intended: String) {
        let bar = Self.bar(for: typed, in: Self.silentT)
        #expect(bar.first == intended, "\(typed) should correct to \(intended); got \(bar)")
    }
}
