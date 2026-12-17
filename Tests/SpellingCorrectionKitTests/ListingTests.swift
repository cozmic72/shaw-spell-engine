//
//  ListingTests.swift
//  SpellingCorrectionKitTests
//
//  `listing(for:)`: the walk's pool for a caller that lists words rather than
//  offering alternatives to them, through the public API alone.
//

import Foundation
import Testing
import SpellingCorrectionKit

struct ListingTests {

    private struct NoResources: ResourceLoading {
        func url(forResource name: String, withExtension ext: String) -> URL? { nil }
    }

    private let ligatures: [Character: Set<Character>] = ["𐑩": ["𐑼"]]

    /// More completions below 𐑐𐑰𐑑 and 𐑐𐑰𐑑𐑼 than a node bakes, so only a
    /// whole-subtree descent finds them all.
    private let trie: AutocompleteTrie = {
        let trie = AutocompleteTrie(resources: NoResources())
        trie.build(fromEntries: [("·𐑐𐑰𐑑𐑼", 87_286), ("𐑐𐑰𐑑𐑼", 30_022), ("𐑐𐑰𐑑𐑼𐑟", 900),
                                 ("𐑐𐑰𐑑𐑼𐑛", 850), ("𐑐𐑰𐑑𐑕𐑩", 800), ("𐑐𐑰𐑑", 700), ("𐑐𐑪𐑑", 5_000)])
        return trie
    }()

    private func listed(_ typed: String) -> [String] {
        trie.listing(for: typed, rules: [], lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
                     reachableLigatures: ligatures).words
            .map(\.word)
    }

    @Test func listsTheTypedWordAndEveryWordStoredBelowIt() {
        #expect(Set(listed("𐑐𐑰𐑑")) == ["·𐑐𐑰𐑑𐑼", "𐑐𐑰𐑑𐑼", "𐑐𐑰𐑑𐑼𐑟", "𐑐𐑰𐑑𐑼𐑛", "𐑐𐑰𐑑𐑕𐑩", "𐑐𐑰𐑑"])
    }

    @Test func aHalfTypedLigatureListsEverythingBelowTheLigature() {
        let belowTheLigature: Set = ["·𐑐𐑰𐑑𐑼", "𐑐𐑰𐑑𐑼", "𐑐𐑰𐑑𐑼𐑟", "𐑐𐑰𐑑𐑼𐑛"]

        #expect(belowTheLigature.isSubset(of: listed("𐑐𐑰𐑑𐑩")))
    }

    @Test func namesTheEditFreePrefixesItListedWhole() {
        let prefixes = trie.listing(for: "𐑐𐑰𐑑𐑩", rules: [],
                                    lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
                                    reachableLigatures: ligatures)
            .editFreePrefixes

        #expect(Set(prefixes) == ["𐑐𐑰𐑑𐑼", "·𐑐𐑰𐑑𐑼"])
    }

    @Test func listsByFrequency() {
        #expect(Array(listed("𐑐𐑰𐑑𐑼").prefix(2)) == ["·𐑐𐑰𐑑𐑼", "𐑐𐑰𐑑𐑼"])
    }

    @Test func aLowercaseTwinWinsAnExactTie() {
        let twins = AutocompleteTrie(resources: NoResources())
        twins.build(fromEntries: [("Lambda", 400), ("lambda", 400)])

        let listed = twins.listing(for: "lamb", rules: [],
                                   lengthPenaltyExponent: AutocompleteTrie.latinLengthPenaltyExponent,
                                   reachableLigatures: [:]).words

        #expect(listed.map(\.word) == ["lambda", "Lambda"])
    }

    /// A word the walk never reached, ranked as the walk would have ranked it.
    @Test func anUneditedWordScoresAsTheWalkScoresItsEditFreeCompletion() {
        let typed = "𐑐𐑰𐑑"
        let frequencies = ["·𐑐𐑰𐑑𐑼": 87_286, "𐑐𐑰𐑑𐑼": 30_022, "𐑐𐑰𐑑𐑼𐑟": 900,
                           "𐑐𐑰𐑑𐑼𐑛": 850, "𐑐𐑰𐑑𐑕𐑩": 800, "𐑐𐑰𐑑": 700]

        for walked in trie.listing(for: typed, rules: [],
                                   lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
                                   reachableLigatures: ligatures).words {
            let unedited = SpellingCorrection.unedited(
                walked.word,
                frequency: frequencies[walked.word]!,
                typedCharacterCount: typed.count,
                lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent
            )
            #expect(walked.score == unedited.score, "\(walked.word)")
        }
    }

    @Test func lookUpStillNeverOffersTheTypedWord() {
        #expect(!trie.lookUp("𐑐𐑰𐑑", rules: [], reachableLigatures: ligatures, maxResults: 10)
                    .corrections.map(\.word).contains("𐑐𐑰𐑑"))
    }
}
