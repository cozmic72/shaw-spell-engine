//
//  WalkDeterminismTests.swift
//  SpellingCorrectionKitTests
//
//  The same keystrokes give the same suggestions, whatever order the walk
//  happens to visit its transitions in.
//
//  Mostly on the shipped Latin trie, because the collision they guard needs
//  suffix mounts shared by many stems, which no synthetic trie has and the
//  fixture's handful of words cannot reach at equal cost.
//

import Testing
@testable import SpellingCorrectionKit

struct WalkDeterminismTests {

    private static let latin = try! TestTrie.shipped("latin-gb")

    private func pool(
        for typed: String,
        adjacencyNeighbors: [Character: Set<Character>] = LatinKeyboardAdjacency.qwertyNeighbors
    ) -> [SpellingCorrection] {
        Self.latin.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: adjacencyNeighbors,
            reachableLigatures: [:]
        )
    }

    /// The same neighbours in fresh sets. A set's iteration order follows its
    /// storage, so each capacity walks the adjacency transitions in another
    /// order — what a fresh process does with its own hash seed.
    private func qwertyNeighbors(rebuiltWithCapacity capacity: Int) -> [Character: Set<Character>] {
        LatinKeyboardAdjacency.qwertyNeighbors.mapValues { neighbors in
            var rebuilt = Set<Character>(minimumCapacity: capacity)
            rebuilt.formUnion(neighbors)
            return rebuilt
        }
    }

    @Test(arguments: ["Lilyy", "shirtt", "B", "recieve"])
    func theWalkOrderDoesNotChangeThePool(typed: String) {
        let reorderings = [8, 16, 32, 64, 128].map(qwertyNeighbors(rebuiltWithCapacity:))
        let visitOrders = Set(reorderings.map { Array($0["l"]!) })
        #expect(visitOrders.count > 1, "the rebuilt sets must actually visit in another order")

        let expected = pool(for: typed)
        for neighbors in reorderings {
            #expect(pool(for: typed, adjacencyNeighbors: neighbors) == expected)
        }
    }

    /// Two derivations of `teachers` at one cost: transposing `sr` crosses
    /// the plural mount on the `s` the user typed; a rule dropping that `s`
    /// reaches `teacher`, and the walk then supplies the ending itself. The
    /// one whose ending the user typed is kept, whichever the walk reached
    /// first.
    @Test func anEqualCostTieKeepsTheEndingTheUserTyped() throws {
        let dropS = SpellingCorrectionRule(source: "s", replacement: "", position: .any,
                                           symmetric: false,
                                           weight: AutocompleteTrie.transpositionEditWeight)
        let corrections = try TestTrie.fixture("latin-gb")
            .lookUp("teachesr", rules: [dropS], adjacencyNeighbors: [:], reachableLigatures: [:])
            .corrections
        let teachers = try #require(corrections.first { $0.word == "teachers" })

        #expect(teachers.typedEndingCount == 1)
    }

    /// `a lot that` commits the same text, `a lot `, two ways: the entry `a
    /// lot` in one part, or `a` and `lot` in two. They are priced differently,
    /// so each must keep its own price and the better one win.
    @Test func oneTextCommittedTwoWaysKeepsEachPrice() throws {
        let frequencies = ["a": 14_333_787, "lot": 411_660, "that": 6_973_431]
        let trie = TestTrie.synthetic([
            "a": frequencies["a"]!, "lot": frequencies["lot"]!, "a lot": 0, "that": frequencies["that"]!,
        ], corpusTotal: TestTrie.shippedLatinCorpusTotal)
        func logFrequency(_ word: String) -> Double { AutocompleteTrie.logFrequency(frequencies[word] ?? 0) }
        let asEntry = trie.composedLogFrequency(
            sumOfLogFrequencies: AutocompleteTrie.logFrequency(0) + logFrequency("that"), partCount: 2
        ) - AutocompleteTrie.separatorInsertionEditWeight - AutocompleteTrie.rootReentryEditWeight
        let asWords = trie.composedLogFrequency(
            sumOfLogFrequencies: logFrequency("a") + logFrequency("lot") + logFrequency("that"), partCount: 3
        ) - 2 * AutocompleteTrie.rootReentryEditWeight

        let offered = try #require(trie.preTruncationCorrections(for: "alotthat", rules: [], reachableLigatures: [:])
            .first { $0.word == "a lot that" })
        #expect(abs(offered.score - max(asEntry, asWords)) < 1e-9,
                "as entry \(asEntry), as words \(asWords), got \(offered.score)")
    }
}
