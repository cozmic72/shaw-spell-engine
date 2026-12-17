//
//  UserWordLookupTests.swift
//  SpellingCorrectionKitTests
//
//  The user's own words joining a lookup, through the public API alone.
//

import Foundation
import Testing
import SpellingCorrectionKit

struct UserWordLookupTests {

    private struct NoResources: ResourceLoading {
        func url(forResource name: String, withExtension ext: String) -> URL? { nil }
    }

    private let trie: AutocompleteTrie = {
        let trie = AutocompleteTrie(resources: NoResources())
        trie.build(fromEntries: [("bear", 50_000)])
        return trie
    }()

    private let userWords = [UserWord(spelling: "Zorblax", lookupKey: "zorblax")]

    @Test func userWordIsAnExactMatch() {
        let result = trie.lookUp("zorblax", rules: [], reachableLigatures: [:], userWords: userWords)

        #expect(result.isValidWord)
        #expect(result.exactMatches.map(\.word) == ["Zorblax"])
    }

    @Test func prefixCompletesToUserWord() {
        let result = trie.lookUp("zorb", rules: [], reachableLigatures: [:], userWords: userWords)

        #expect(!result.isValidWord)
        #expect(result.corrections.map(\.word) == ["Zorblax"])
        #expect(result.corrections.first?.substitutionCount == 0)
    }

    @Test func withoutUserWordsTheWordIsUnknown() {
        let result = trie.lookUp("zorblax", rules: [], reachableLigatures: [:])

        #expect(!result.isValidWord)
        #expect(result.exactMatches.isEmpty)
        #expect(result.corrections.isEmpty)
    }

    @Test func aStoredWordTheUserAlsoAddedKeepsItsFrequency() {
        let result = trie.lookUp("bear", rules: [], reachableLigatures: [:], userWords: [UserWord(spelling: "bear", lookupKey: "bear")])

        #expect(result.exactMatches.map(\.word) == ["bear"])
        #expect(result.exactMatches.map(\.frequency) == [50_000])
        #expect(result.exactMatches.map(\.isUserWord) == [true])
    }
}
