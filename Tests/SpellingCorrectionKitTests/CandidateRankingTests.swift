//
//  CandidateRankingTests.swift
//  SpellingCorrectionKitTests
//
//  The scoring half of the correction walk, driven with hand-made candidates
//  rather than a typed word, so it is pinned down for any walk that feeds it.
//

import Foundation
import Testing
@testable import SpellingCorrectionKit

struct CandidateRankingTests {

    private let trie: AutocompleteTrie = {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: [
            ("a", 2000), ("a lot", 0), ("lot", 400), ("Lot", 400),
            ("blue", 1000), ("green", 500), ("cat", 300), ("bat", 300), ("dog", 50),
        ])
        return trie
    }()

    private func stored(_ word: String) throws -> Landing {
        Landing(nodeIndex: try #require(trie.wordNodeIndex(for: word)), spelling: word)
    }

    private func compound(_ first: String, _ second: String) throws -> Landing {
        Landing(
            nodeIndex: try #require(trie.wordNodeIndex(for: second)),
            spelling: second,
            extending: Landing(nodeIndex: trie.rootIndex),
            committedWord: first,
            separator: " ",
            committedWordLogFrequency: trie.logFrequency(ofStoredWordAt: try #require(trie.wordNodeIndex(for: first)))
        )
    }

    private func rank(
        _ candidates: [Landing: EditCost],
        userWordCompletions: [UserWord] = [],
        lengthPenalty: (String) -> Double = { _ in 0 },
        contextMultiplier: ((String) -> Double)? = nil
    ) -> [SpellingCorrection] {
        trie.rank(candidates,
                  userWordCompletions: userWordCompletions.map { ($0, .free) },
                  lengthPenalty: lengthPenalty,
                  contextMultiplier: contextMultiplier)
    }

    private static let oneEdit = EditCost.free.addingEdit(weight: 0.5)

    @Test func aStoredWordScoresItsFrequencyLessItsEditWeightAndItsLengthPenalty() throws {
        let ranked = rank([try stored("cat"): Self.oneEdit],
                          lengthPenalty: { $0 == "cat" ? 0.25 : 99 })

        #expect(ranked == [SpellingCorrection(word: "cat", substitutionCount: 1,
                                              typedEndingCount: 0, score: log(300) - 0.5 - 0.25)])
    }

    @Test func aCompoundScoresTheJointProbabilityOfItsParts() throws {
        let ranked = rank([try compound("blue", "green"): .free])

        #expect(ranked.map(\.word) == ["blue green"])
        #expect(ranked.first?.score
                == trie.composedLogFrequency(sumOfLogFrequencies: log(1000) + log(500), partCount: 2))
    }

    @Test func aCompoundWhoseFinalPartIsTooShortIsNoCandidate() {
        let emptyFinalPart = Landing(
            nodeIndex: trie.rootIndex,
            spelling: "",
            extending: Landing(nodeIndex: trie.rootIndex),
            committedWord: "blue",
            separator: " ",
            committedWordLogFrequency: AutocompleteTrie.logFrequency(1000)
        )
        #expect(!emptyFinalPart.finalPartIsLongEnough)

        #expect(rank([emptyFinalPart: .free]).isEmpty)
    }

    @Test func aSurfaceComposedThroughAMountScoresTheMountsPrice() throws {
        let stem = try stored("cat")
        let mount = AutocompleteTrie.Mount(stem: stem.nodeIndex,
                                           graftRoot: try #require(trie.wordNodeIndex(for: "dog")))
        let composed = Landing(crossing: mount, pricedAt: 2.5, spelling: "s", from: stem)

        let ranked = rank([composed: .free])

        #expect(ranked.map(\.word) == ["cats"])
        #expect(ranked.first?.score == 2.5)
    }

    @Test func theContextLiftReachesOnlyCandidatesWithNoEdits() throws {
        let ranked = rank(
            [try stored("cat"): .free, try stored("dog"): EditCost.free.addingEdit(weight: 0)],
            contextMultiplier: { _ in exp(1) }
        )

        #expect(ranked.first { $0.word == "cat" }?.score == log(300) + 1)
        #expect(ranked.first { $0.word == "dog" }?.score == log(50))
    }

    @Test func aUserWordCompletionIsPricedAtTheUserWordFrequencyAndPenalisedOnItsLookupKey() {
        let ranked = rank([:],
                          userWordCompletions: [UserWord(spelling: "Catnip", lookupKey: "catnip")],
                          lengthPenalty: { $0 == "catnip" ? 0.5 : 99 })

        #expect(ranked == [SpellingCorrection(word: "Catnip", substitutionCount: 0, typedEndingCount: 0,
                                              score: log(Double(AutocompleteTrie.userWordFrequency)) - 0.5)])
    }

    @Test func aSpellingReachedTwiceKeepsItsHighestScoreNotItsCheapestDerivation() throws {
        let ranked = rank([
            try stored("a lot"): .free,
            try compound("a", "lot"): Self.oneEdit,
        ])

        #expect(ranked.count == 1)
        #expect(ranked.first?.substitutionCount == 1)
    }

    @Test func aUserWordOutscoringTheDictionarysSpellingReplacesIt() throws {
        let ranked = rank([try stored("dog"): .free],
                          userWordCompletions: [UserWord(spelling: "dog", lookupKey: "dog")])

        #expect(ranked.map(\.score) == [log(Double(AutocompleteTrie.userWordFrequency))])
    }

    @Test func anExactTieGoesToFewerEditsThenLowercaseThenCodePoint() throws {
        let ranked = rank([
            try stored("cat"): .free,
            try stored("bat"): .free,
            try stored("Lot"): .free,
            try stored("lot"): .free,
        ])
        #expect(ranked.map(\.word) == ["lot", "Lot", "bat", "cat"])

        let fewerEditsFirst = rank([
            try stored("Lot"): .free,
            try stored("lot"): EditCost.free.addingEdit(weight: 0),
        ])
        #expect(fewerEditsFirst.map(\.word) == ["Lot", "lot"])
    }
}
