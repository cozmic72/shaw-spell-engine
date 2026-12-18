//
//  ValidityCheckTests.swift
//  SpellingCorrectionKitTests
//
//  `isValidWord(_:userWords:)`, the accept-or-reject check, on the inputs
//  where its verdict is easiest to get wrong. Each case pins the verdict and
//  that `lookUp(…).isValidWord` gives the same one, so neither call can drift
//  alone. `ValidityEquivalenceTests` compares the two over the shipped tries.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct ValidityCheckTests {

    private static let latin = try! TestTrie.fixture("latin-gb")
    private static let shavian = try! TestTrie.fixture("shavian-gb")

    struct Case: CustomTestStringConvertible, Sendable {
        let typed: String
        let isValid: Bool
        let reason: String
        var testDescription: String { reason }
    }

    private func expectBothCalls(_ testCase: Case, on trie: AutocompleteTrie,
                                 lookUp: (String) -> LookupResult,
                                 userWords: [UserWord] = []) {
        #expect(trie.isValidWord(testCase.typed, userWords: userWords) == testCase.isValid)
        #expect(lookUp(testCase.typed).isValidWord == testCase.isValid)
    }

    private func latinLookUp(userWords: [UserWord] = []) -> (String) -> LookupResult {
        { typed in
            Self.latin.lookUp(typed,
                              rules: LatinSpellingCorrectionRules.directedRules,
                              adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
                              reachableLigatures: [:],
                              userWords: userWords)
        }
    }

    @Test(arguments: [
        Case(typed: "dog", isValid: true, reason: "a stored word"),
        Case(typed: "dog's", isValid: true, reason: "a possessive grafted onto a stored stem"),
        Case(typed: "dog\u{2019}s", isValid: true, reason: "the possessive with a right single quotation mark"),
        Case(typed: "dog\u{02BC}s", isValid: true, reason: "the possessive with a modifier-letter apostrophe"),
        Case(typed: "dogs'", isValid: true, reason: "a plural possessive"),
        Case(typed: "dog'", isValid: false, reason: "a plural possessive on a stem that is not plural"),
        Case(typed: "boss's", isValid: true, reason: "a singular possessive on an s-final stem"),
        Case(typed: "Rose", isValid: true, reason: "a capitalised entry"),
        Case(typed: "rose", isValid: true, reason: "its lowercase twin, also stored"),
        Case(typed: "Dog", isValid: false, reason: "a capital the entry does not have"),
        Case(typed: "ROSE", isValid: false, reason: "capitals neither twin has"),
        Case(typed: "dgo", isValid: false, reason: "a transposition the lookup would correct"),
        Case(typed: "do", isValid: false, reason: "a prefix of a word that is no word"),
        Case(typed: "", isValid: false, reason: "nothing typed"),
    ])
    func latin(_ testCase: Case) {
        expectBothCalls(testCase, on: Self.latin, lookUp: latinLookUp())
    }

    @Test(arguments: [
        Case(typed: "𐑛𐑪𐑜", isValid: true, reason: "a stored word"),
        Case(typed: "𐑛𐑪𐑜'𐑟", isValid: true, reason: "a grafted possessive"),
        Case(typed: "𐑛𐑪𐑜\u{2019}𐑟", isValid: true, reason: "the possessive with a curly apostrophe"),
        Case(typed: "𐑛𐑪𐑜'", isValid: false, reason: "a plural possessive on a stem that is not plural"),
        Case(typed: "·𐑐𐑰𐑑𐑼", isValid: true, reason: "a name with its namer dot"),
        Case(typed: "𐑐𐑰𐑑𐑩", isValid: false, reason: "a word ending in the first half of its ligature"),
        Case(typed: "𐑛𐑪", isValid: false, reason: "a prefix of a word that is no word"),
    ])
    func shavian(_ testCase: Case) {
        expectBothCalls(testCase, on: Self.shavian, lookUp: { typed in
            Self.shavian.lookUp(typed,
                                rules: SpellingCorrectionRules.directedRules,
                                lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
                                reachableLigatures: TestLigatures.igc)
        })
    }

    @Test func aNameStoredOnlyWithItsDotIsNotValidWithoutIt() {
        let trie = TestTrie.synthetic(["·𐑡𐑪𐑯": 100, "𐑛𐑪𐑜": 100])
        let lookUp = { (typed: String) in
            trie.lookUp(typed,
                        rules: SpellingCorrectionRules.directedRules,
                        lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
                        reachableLigatures: TestLigatures.igc)
        }
        expectBothCalls(Case(typed: "·𐑡𐑪𐑯", isValid: true, reason: "dotted"), on: trie, lookUp: lookUp)
        expectBothCalls(Case(typed: "𐑡𐑪𐑯", isValid: false, reason: "dotless"), on: trie, lookUp: lookUp)
    }

    /// A trie not yet built answers as an empty one, as its lookup does.
    @Test func aTrieNotYetBuiltKnowsOnlyTheUsersWords() {
        let unbuilt = AutocompleteTrie(resources: RepositoryResourceLoader())
        let userWords = [UserWord(spelling: "dgo", lookupKey: "dgo")]
        let lookUp = { (typed: String) in
            unbuilt.lookUp(typed, rules: LatinSpellingCorrectionRules.directedRules,
                           reachableLigatures: [:], userWords: userWords)
        }
        expectBothCalls(Case(typed: "dog", isValid: false, reason: "stored nowhere yet"), on: unbuilt,
                        lookUp: lookUp, userWords: userWords)
        expectBothCalls(Case(typed: "dgo", isValid: true, reason: "the user's"), on: unbuilt,
                        lookUp: lookUp, userWords: userWords)
    }

    @Test func aUserWordIsValidByItsLookupKey() {
        let userWords = [UserWord(spelling: "Dgo", lookupKey: "dgo")]
        expectBothCalls(Case(typed: "dgo", isValid: true, reason: "the key"), on: Self.latin,
                        lookUp: latinLookUp(userWords: userWords), userWords: userWords)
        expectBothCalls(Case(typed: "dgo\u{2019}", isValid: false, reason: "not the key"), on: Self.latin,
                        lookUp: latinLookUp(userWords: userWords), userWords: userWords)
    }

    /// The dictionary's `Rose` and `rose` are what `ROSE` spells
    /// case-insensitively, and the user keeps `Rose` as their own word. The
    /// lookup counts that although `ROSE` is no key of theirs; whether it
    /// should is not settled, so only the agreement is pinned.
    @Test func aStoredEntryTheUserAlsoKeepsIsJudgedAlike() {
        let userWords = [UserWord(spelling: "Rose", lookupKey: "Rose")]
        #expect(Self.latin.isValidWord("ROSE", userWords: userWords)
                == latinLookUp(userWords: userWords)("ROSE").isValidWord)
    }
}
