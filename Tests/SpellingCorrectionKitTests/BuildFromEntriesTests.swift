//
//  BuildFromEntriesTests.swift
//  SpellingCorrectionKitTests
//
//  The file-free build path: what a host with its own vocabulary gets.
//

import Foundation
import Testing
@testable import SpellingCorrectionKit

/// `build(fromEntries:)` is how a caller that holds its own word list gets a
/// working trie. The package ships no dictionary data, so for any host other
/// than Shaw Keys it is the ONLY way in.
struct BuildFromEntriesTests {

    /// A loader that finds nothing, proving these tests touch no file. A trie
    /// needs one to be constructed; this path must never consult it.
    private struct NoResources: ResourceLoading {
        func url(forResource name: String, withExtension ext: String) -> URL? { nil }
    }

    private func trie(_ entries: [(word: String, frequency: Int)]) -> AutocompleteTrie {
        let trie = AutocompleteTrie(resources: NoResources())
        trie.build(fromEntries: entries)
        return trie
    }

    /// Only the top `maxSuggestions` completions come back per node, so this
    /// asserts the two the frequencies earn rather than the whole vocabulary.
    @Test func suppliedVocabularyIsQueryable() {
        let built = trie([("the", 6187267), ("there", 100000), ("their", 90000)])

        let result = built.suggestions(for: "the")

        #expect(result.suggestions.contains("the"))
        #expect(result.suggestions.contains("there"),
                "The higher-frequency completion must survive the cap; got \(result.suggestions)")
    }

    /// Frequency is the ranking currency, and the caller sets it. Same prefix,
    /// same length, so only the supplied numbers can decide the order.
    @Test func frequencyOrdersCompletions() {
        let built = trie([("bat", 10), ("bad", 900), ("bay", 500)])

        let ranked = built.suggestions(for: "ba").suggestions

        #expect(ranked.first == "bad", "The most frequent completion leads; got \(ranked)")
    }

    /// The trie must be usable, not merely populated: a build that skipped
    /// `finishBuilding` would leave `suggestions` answering nothing.
    @Test func buildingMarksTheTrieReady() {
        let built = trie([("word", 1)])

        #expect(built.isBuilt)
        #expect(built.cachedTotalWordFrequency != nil, "The compound-score normalizer must be derived")
    }

    /// Documented behaviour: the last frequency wins, so a caller can append
    /// overrides to a base list without deduplicating it first.
    @Test func laterDuplicateWins() {
        let built = trie([("cat", 5), ("catch", 900), ("cat", 10_000)])

        #expect(built.suggestions(for: "cat").suggestions.first == "cat",
                "The override frequency must be the one that ranks")
    }

    /// Documented behaviour: building REPLACES, it does not merge. A host
    /// swapping vocabularies must not be left serving words from the old one.
    @Test func buildingAgainReplacesTheVocabulary() {
        let built = trie([("first", 100)])
        built.build(fromEntries: [("second", 100)])

        #expect(built.suggestions(for: "fir").suggestions.isEmpty,
                "The previous vocabulary must be gone")
        #expect(built.suggestions(for: "sec").suggestions.contains("second"))
    }

    /// An empty vocabulary is a legitimate starting state, not an error: it
    /// must answer nothing rather than trap on a missing root.
    @Test func emptyVocabularyAnswersNothing() {
        let built = trie([])

        #expect(built.isBuilt)
        #expect(built.suggestions(for: "any").suggestions.isEmpty)
    }

    /// Non-Latin scripts are the package's reason for existing, and a Shavian
    /// letter is a surrogate pair — so a trie keyed by Character, not by UTF-16
    /// unit, is what keeps a word reconstructable.
    @Test func shavianVocabularyRoundTrips() {
        let built = trie([("𐑣𐑧𐑤𐑴", 500), ("𐑣𐑧𐑤𐑐", 400)])

        let ranked = built.suggestions(for: "𐑣𐑧𐑤").suggestions

        #expect(ranked.contains("𐑣𐑧𐑤𐑴"))
        #expect(ranked.first == "𐑣𐑧𐑤𐑴", "Frequency still orders non-BMP words; got \(ranked)")
    }
}

/// Two tries, two ligature closures, alive at once.
///
/// The case a process-wide closure forbids, and the reason each query carries
/// its own: a host checking two scripts or dialects concurrently holds two
/// tries, and with a global the second install silently rewrote the first.
struct PerTrieLigatureClosureTests {

    private struct NoResources: ResourceLoading {
        func url(forResource name: String, withExtension ext: String) -> URL? { nil }
    }

    private func trie(_ entries: [(word: String, frequency: Int)]) -> AutocompleteTrie {
        let trie = AutocompleteTrie(resources: NoResources())
        trie.build(fromEntries: entries)
        return trie
    }

    @Test func twoTriesKeepTheirOwnClosures() {
        // Typing the bare first half 𐑩 must reach the ligature-spelled word
        // through the free half-ligature edge — but only where the closure says
        // that edge exists.
        let withClosure = trie([("𐑐𐑼", 900)])
        let withoutClosure = trie([("𐑐𐑼", 900)])

        // The half-ligature edge is FREE — an alternate spelling in progress,
        // not an error — so the closure shows up as a zero-substitution
        // landing. Without it the word is still reachable, but only as a
        // penalized correction, which is a different candidate entirely.
        #expect(withClosure.lookUp("𐑐𐑩", rules: [], reachableLigatures: ["𐑩": ["𐑼"]])
                    .corrections.first?.substitutionCount == 0,
                "the trie holding the closure descends its ligature edge for free")
        #expect(withoutClosure.lookUp("𐑐𐑩", rules: [], reachableLigatures: [:])
                    .corrections.first?.substitutionCount == 1,
                "a trie given no closure has no free edge and must pay for the edit")
    }

    /// Order-independence: constructing the second must not disturb the first,
    /// which is exactly what the global got wrong.
    @Test func aLaterTrieDoesNotDisturbAnEarlierOne() {
        let first = trie([("𐑐𐑼", 900)])
        _ = trie([("𐑐𐑼", 900)])

        #expect(first.lookUp("𐑐𐑩", rules: [], reachableLigatures: ["𐑩": ["𐑼"]])
                    .corrections.first?.substitutionCount == 0,
                "the first trie's closure survives the second's construction")
    }

    /// A layout switch keeps the trie, so the closure in force is the one the
    /// query brings, not one the trie remembers.
    @Test func oneTrieFollowsTheClosureOfEachQuery() {
        let kept = trie([("𐑐𐑼", 900)])

        #expect(kept.lookUp("𐑐𐑩", rules: [], reachableLigatures: ["𐑩": ["𐑼"]])
                    .corrections.first?.substitutionCount == 0)
        #expect(kept.lookUp("𐑐𐑩", rules: [], reachableLigatures: [:])
                    .corrections.first?.substitutionCount == 1,
                "a closure from an earlier query must not linger")
    }
}
