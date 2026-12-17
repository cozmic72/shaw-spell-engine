//
//  CorrectionContextMultiplierTests.swift
//  SpellingCorrectionKitTests
//
//  The correction walk's context-multiplier hook: what it lifts, and what it
//  refuses to.
//
//  The multiplier is supplied by the host — in Shaw Keys it is a bigram
//  table, which stays outside the library because predicting the NEXT word is a
//  keyboard concern, not a spell-checking one. What belongs to the engine, and
//  is pinned here, is the policy: the lift reaches zero-edit COMPLETIONS and
//  never a penalized correction, however large the multiplier.
//

import XCTest
@testable import SpellingCorrectionKit

final class CorrectionContextMultiplierTests: XCTestCase {

    /// The walk pool's log-frequency scores gain log(multiplier) FOR
    /// COMPLETIONS: a boosted rarer completion overtakes a commoner one.
    func testCompletionRankingHonorsContextMultiplier() throws {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: [
            (word: "𐑕𐑱𐑤", frequency: 1000),
            (word: "𐑕𐑱𐑥", frequency: 100),
        ])

        let baseline = trie.lookUp("𐑕𐑱", rules: SpellingCorrectionRules.directedRules, reachableLigatures: [:]).corrections
        XCTAssertEqual(baseline.map { $0.word }, ["𐑕𐑱𐑤", "𐑕𐑱𐑥"])

        let lifted = trie.lookUp(
            "𐑕𐑱",
            rules: SpellingCorrectionRules.directedRules,
            reachableLigatures: [:],
            contextMultiplier: { word in word == "𐑕𐑱𐑥" ? 152.7 : 1.0 }
        ).corrections
        XCTAssertEqual(lifted.map { $0.word }, ["𐑕𐑱𐑥", "𐑕𐑱𐑤"])
    }

    /// COMPLETIONS-ONLY guard (the study's `_walk_completions_only`): a
    /// penalized correction (editCount > 0) must NOT receive the lift, even
    /// when the context multiplier names it. Here the DELETION edit is the
    /// correction: the typed 𐑞𐑞 (doubled 𐑞) corrects by one deletion to the
    /// completion pool of 𐑞, reaching 𐑞𐑨𐑑; that candidate is a correction
    /// (editCount == 1), so a huge multiplier on it must not lift it above
    /// the zero-edit completion 𐑞𐑦.
    func testCorrectionCandidateDoesNotReceiveLift() throws {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: [
            (word: "𐑞𐑦", frequency: 100),    // completion of typed 𐑞
            (word: "𐑞𐑨𐑑", frequency: 100),   // reached only via a deletion
        ])

        // Confirm 𐑞𐑨𐑑 really is reached as a >0-edit correction of "𐑞𐑞"
        // (deleting the doubled 𐑞 lands on 𐑞, whose completions include it).
        let unlifted = trie.lookUp("𐑞𐑞", rules: SpellingCorrectionRules.directedRules, reachableLigatures: [:], maxResults: 10).corrections
        let deletionCandidate = try XCTUnwrap(unlifted.first { $0.word == "𐑞𐑨𐑑" })
        XCTAssertGreaterThan(deletionCandidate.substitutionCount, 0, "𐑞𐑨𐑑 must be a penalized correction here")

        // A multiplier that would dominate IF it were applied to the correction.
        let lifted = trie.lookUp(
            "𐑞𐑞",
            rules: SpellingCorrectionRules.directedRules,
            reachableLigatures: [:],
            maxResults: 10,
            contextMultiplier: { word in word == "𐑞𐑨𐑑" ? 480.0 : 1.0 }
        ).corrections
        // The correction's rank is unchanged by the multiplier — the guard
        // suppressed its lift (editCount > 0).
        XCTAssertEqual(
            lifted.map { $0.word },
            unlifted.map { $0.word },
            "lifting a correction candidate must be a no-op"
        )

        // The SAME-shape multiplier applied to the zero-edit COMPLETION 𐑞𐑦
        // DOES lift it to the top — proving the guard is completion-specific,
        // not a blanket no-op.
        let liftedCompletion = trie.lookUp(
            "𐑞",
            rules: SpellingCorrectionRules.directedRules,
            reachableLigatures: [:],
            maxResults: 10,
            contextMultiplier: { word in word == "𐑞𐑦" ? 480.0 : 1.0 }
        ).corrections
        XCTAssertEqual(liftedCompletion.first?.word, "𐑞𐑦")
    }
}
