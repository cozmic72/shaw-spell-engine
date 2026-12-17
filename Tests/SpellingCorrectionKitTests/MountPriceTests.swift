//
//  MountPriceTests.swift
//  SpellingCorrectionKitTests
//
//  A grafted form is scored by the price its mount edge carries, which the
//  build computes from the stem readings that license it
//  (tools/test_mount_price.py checks that arithmetic). What these assert is the
//  runtime half: the walk crosses a mount because it is priced, and scores the
//  form at exactly that price.
//
//  On the fixture trie, which mounts the plural, possessive and `--like`
//  records on a handful of stems carrying their shipped frequencies.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct MountPriceTests {

    private static let latinTrie = try! TestTrie.fixture("latin-gb")

    private var trie: AutocompleteTrie { Self.latinTrie }

    private func score(of word: String, completing typed: String) -> Double? {
        trie.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).first { $0.word == word }?.score
    }

    private func node(spelling word: String, in trie: AutocompleteTrie = Self.latinTrie) throws -> UInt32 {
        var index = trie.rootIndex
        for character in word {
            index = try #require(trie.childIndex(of: index, matching: character))
        }
        return index
    }

    /// The mount off the node spelling `prefix` whose ending opens with
    /// `ending`, and its price in nats.
    private func mountPrice(off prefix: String, opening ending: Character,
                            in trie: AutocompleteTrie = Self.latinTrie) throws -> Double {
        let stem = try node(spelling: prefix, in: trie)
        let graftRoot = try #require(trie.children(of: stem).first {
            trie.graftRootIndices.contains($0) && trie.nodes[Int($0)].char == ending
        })
        let stored = try #require(trie.mountLogPrices[.init(stem: stem, graftRoot: graftRoot)])
        return Double(stored) / AutocompleteTrie.mountLogPriceScale
    }

    private func completionPenalty(_ characters: Int) -> Double {
        AutocompleteTrie.lengthPenalty(for: characters,
                                       exponent: AutocompleteTrie.latinLengthPenaltyExponent)
    }

    /// `acidities` hangs off `acidit`, which spells no word. The mount is
    /// priced, and that is what licenses crossing it.
    @Test func aMountOffANodeThatIsNoWordIsReachable() throws {
        #expect(!trie.nodes[Int(try node(spelling: "acidit"))].isWord)
        #expect(score(of: "acidities", completing: "acidit") != nil)
    }

    @Test func aGraftedFormScoresAtItsMountsPrice() throws {
        let price = try mountPrice(off: "acidit", opening: "i")
        let scored = try #require(score(of: "acidities", completing: "acidit"))
        #expect(abs(scored - (price - completionPenalty(3))) < 1e-9)
    }

    /// A corrected letter can open an ending as well as a typed one can, and
    /// pays the same mount price: `aciditues` reaches `acidities` by turning
    /// the `u` into the ending's `i`, by an adjacent key or by a rule.
    @Test func aCorrectionOpeningAnEndingPaysTheMountsPrice() throws {
        let price = try mountPrice(off: "acidit", opening: "i")
        let uToI = SpellingCorrectionRule(source: "u", replacement: "i", position: .any,
                                          symmetric: false, weight: 1.0)
        let byAdjacentKey = trie.preTruncationCorrections(
            for: "aciditues", rules: [],
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).first { $0.word == "acidities" }
        let byRule = trie.preTruncationCorrections(
            for: "aciditues", rules: [uToI], reachableLigatures: [:]
        ).first { $0.word == "acidities" }

        let adjacent = try #require(byAdjacentKey)
        #expect(abs(adjacent.score - (price - AutocompleteTrie.adjacencyEditWeight)) < 1e-9)
        let ruled = try #require(byRule)
        #expect(abs(ruled.score - (price - uToI.weight)) < 1e-9)
    }

    /// A word ending in the bare first half of a ligature is a ligature in
    /// progress, and the ligature may open an ending: `𐑐𐑤𐑨𐑕𐑑𐑦𐑒𐑩` reaches
    /// `𐑐𐑤𐑨𐑕𐑑𐑦𐑒𐑼` across the `-𐑼` mount, at that mount's price.
    @Test func aLigatureInProgressOpensAnEndingAtTheMountsPrice() throws {
        let shavian = try TestTrie.shipped("shavian-gb")
        let price = try mountPrice(off: "𐑐𐑤𐑨𐑕𐑑𐑦𐑒", opening: "𐑼", in: shavian)

        let completed = try #require(shavian.preTruncationCorrections(for: "𐑐𐑤𐑨𐑕𐑑𐑦𐑒𐑩", rules: [],
                                                                      reachableLigatures: ["𐑩": ["𐑼"]])
            .first { $0.word == "𐑐𐑤𐑨𐑕𐑑𐑦𐑒𐑼" })
        #expect(abs(completed.score - price) < 1e-9)
    }

    /// A corrected letter may open only an ending the dialect prices, as a
    /// typed one may: GB does not price `𐑯𐑵𐑟`'s plural, so neither an
    /// adjacent key nor a rule turning `𐑪` into its `𐑩` reaches `𐑯𐑵𐑟𐑩𐑟`.
    @Test(arguments: [("shavian-us", true), ("shavian-gb", false)])
    func aCorrectionOpensOnlyAMountTheDialectPrices(resourceName: String, reachable: Bool) throws {
        let trie = try TestTrie.fixture(resourceName)
        let oToSchwa = SpellingCorrectionRule(source: "𐑪", replacement: "𐑩", position: .any,
                                              symmetric: false)
        let byAdjacentKey = trie.preTruncationCorrections(
            for: "𐑯𐑵𐑟𐑪𐑟", rules: [], adjacencyNeighbors: ["𐑪": ["𐑩"]], reachableLigatures: [:]
        ).map(\.word)
        let byRule = trie.preTruncationCorrections(for: "𐑯𐑵𐑟𐑪𐑟", rules: [oToSchwa], reachableLigatures: [:]).map(\.word)

        #expect(byAdjacentKey.contains("𐑯𐑵𐑟𐑩𐑟") == reachable)
        #expect(byRule.contains("𐑯𐑵𐑟𐑩𐑟") == reachable)
    }

    /// A composed word committed as the first part of a split is priced by its
    /// mount there too, not by the shared node it finished at.
    @Test func aComposedFirstPartIsPricedByItsMount() throws {
        let teachers = try mountPrice(off: "teacher", opening: "s")
        let cat = log(Double(trie.nodes[Int(try node(spelling: "cat"))].frequency))
        let expected = trie.composedLogFrequency(sumOfLogFrequencies: teachers + cat, partCount: 2)
            - AutocompleteTrie.rootReentryEditWeight

        let split = try #require(trie.preTruncationCorrections(for: "teacherscat", rules: [], reachableLigatures: [:])
            .first { $0.word == "teachers cat" })
        #expect(abs(split.score - expected) < 1e-9)
    }

    /// `booties` hangs off `boot`, a word in its own right and the wrong one to
    /// price it by. Two NN1-only stems taking one plural sit the same distance
    /// above their mounts' prices, which holds only if `booty` is the stem.
    @Test func aMountOffAnotherWordIsPricedByItsOwnStem() throws {
        let price = try mountPrice(off: "boot", opening: "i")
        let scored = try #require(score(of: "booties", completing: "boot"))
        #expect(abs(scored - (price - completionPenalty(3))) < 1e-9)

        func frequency(_ word: String) throws -> Double {
            Double(trie.nodes[Int(try node(spelling: word))].frequency)
        }
        let bootyOffset = price - log(try frequency("booty"))
        let acidityOffset = try mountPrice(off: "acidit", opening: "i") - log(try frequency("acidity"))
        #expect(abs(bootyOffset - acidityOffset) < 2e-3)
    }

    /// "Those forms are usually less common than the stem alone": a generated
    /// possessive must not be offered ahead of the plural the corpus counted.
    @Test(arguments: ["house", "night", "world"])
    func anAttestedPluralLeadsTheGeneratedPossessive(stem: String) {
        let offered = trie.lookUp(
            stem,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections.map { $0.word }
        #expect(trie.suggestions(for: stem + "s").isValidWord)
        let plural = offered.firstIndex(of: stem + "s")
        #expect(plural != nil, "\(stem): got \(offered)")
        if let plural, let possessive = offered.firstIndex(of: stem + "'s") {
            #expect(plural < possessive, "\(stem): got \(offered)")
        }
    }

    /// `𐑯𐑵𐑟` is spelled in both dialects, but only US reads it as the noun
    /// `news` (NN1) that takes a plural; GB's is NN2. The mount is priced in US
    /// alone, so a GB walk must not cross it — not even at no price.
    @Test(arguments: [("shavian-us", true), ("shavian-gb", false)])
    func aMountExistsOnlyInTheDialectsThatPriceIt(resourceName: String, reachable: Bool) throws {
        let trie = try TestTrie.fixture(resourceName)
        let pool = trie.preTruncationCorrections(
            for: "𐑯𐑵𐑟𐑩",
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains("𐑯𐑵𐑟𐑩𐑟") == reachable)
        let typedInFull = trie.lookUp(
            "𐑯𐑵𐑟𐑩𐑟",
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        )
        #expect(typedInFull.isValidWord == reachable)
    }
}
