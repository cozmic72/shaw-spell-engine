//
//  ValidityEquivalenceTests.swift
//  SpellingCorrectionKitTests
//
//  `isValidWord(_:userWords:)` against the verdict it must equal,
//  `lookUp(…).isValidWord`, over the words each shipped trie spells and
//  near-misses built from them. By default a sample; every word in release:
//
//      VALIDITY_EQUIVALENCE_STRIDE=1 swift test -c release -Xswiftc -enable-testing \
//          -Xswiftc -DDEBUG --filter ValidityEquivalenceTests
//
//  With VALIDITY_EQUIVALENCE_WORDS=<path>, every line of that file is checked
//  as well, on every trie: a way to run real text through both calls without
//  committing it.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct ValidityEquivalenceTests {

    struct Script: CustomTestStringConvertible {
        let resourceName: String
        let rules: [SpellingCorrectionRule]
        let adjacencyNeighbors: [Character: Set<Character>]
        let reachableLigatures: [Character: Set<Character>]
        let lengthPenaltyExponent: Double

        var testDescription: String { resourceName }

        static func shavian(_ resourceName: String) -> Script {
            Script(resourceName: resourceName,
                   rules: SpellingCorrectionRules.directedRules,
                   adjacencyNeighbors: [:],
                   reachableLigatures: TestLigatures.igc,
                   lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent)
        }

        static func latin(_ resourceName: String) -> Script {
            Script(resourceName: resourceName,
                   rules: LatinSpellingCorrectionRules.directedRules,
                   adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
                   reachableLigatures: [:],
                   lengthPenaltyExponent: AutocompleteTrie.latinLengthPenaltyExponent)
        }
    }

    static let scripts = [
        Script.shavian("shavian-gb"), Script.shavian("shavian-us"),
        Script.latin("latin-gb"), Script.latin("latin-us"),
    ]

    /// The lookup costs a millisecond or two a word in a release build and
    /// far more in the debug build `make test` runs, so by default every
    /// this-many-th word is checked; VALIDITY_EQUIVALENCE_STRIDE=1 checks
    /// every one.
    static let wordStride = ProcessInfo.processInfo.environment["VALIDITY_EQUIVALENCE_STRIDE"]
        .map { Int($0)! } ?? 1000

    /// Near-misses are made from every this-many-th word checked.
    static let nearMissStride = 25

    @Test(arguments: scripts)
    func theCheckAgreesWithTheLookupOnWordsAndNearMisses(on script: Script) throws {
        let trie = try TestTrie.shipped(script.resourceName)
        var stored: [String] = []
        trie.forEachWord { word, _ in stored.append(word) }
        let words = Swift.stride(from: 0, to: stored.count, by: Self.wordStride).map { stored[$0] }
            + (try Self.wordsFromEnvironment())
        let nearMisses = Swift.stride(from: 0, to: words.count, by: Self.nearMissStride)
            .flatMap { Self.nearMisses(of: words[$0]) }
        let inputs = Array(Set(words + nearMisses)).sorted()

        let disagreements = Self.disagreements(over: inputs, on: trie, script: script)

        #expect(disagreements.isEmpty,
                "\(disagreements.count) of \(inputs.count) disagree; first: \(disagreements.prefix(20).map(Self.escaped))")
        #expect(inputs.count > words.count, "no near-miss was checked")
    }

    /// The inputs on which the two calls disagree.
    ///
    /// One thread a trie: measured, lookups on one trie from every core ran
    /// four times slower in all than the same lookups one after another.
    static func disagreements(over inputs: [String], on trie: AutocompleteTrie, script: Script) -> [String] {
        inputs.filter { input in
            let looked = trie.lookUp(input,
                                     rules: script.rules,
                                     lengthPenaltyExponent: script.lengthPenaltyExponent,
                                     adjacencyNeighbors: script.adjacencyNeighbors,
                                     reachableLigatures: script.reachableLigatures,
                                     maxResults: 1).isValidWord
            return trie.isValidWord(input) != looked
        }
    }

    /// What a word looks like typed a little wrong, or written differently:
    /// a letter dropped, doubled or swapped with its neighbour, a case
    /// changed, an apostrophe curled, an ending or a leading marker added or
    /// taken away.
    static func nearMisses(of word: String) -> [String] {
        let letters = Array(word)
        var variants = [
            word.lowercased(), word.uppercased(), word.prefix(1).uppercased() + word.dropFirst(),
            word + "'s", word + "\u{2019}s", word + "s", word + "'", word + "-",
            String(ShavianCharacters.namerDot) + word,
            word.replacingOccurrences(of: "'", with: "\u{2019}"),
            word.replacingOccurrences(of: "'", with: "\u{02BC}"),
            word.replacingOccurrences(of: String(ShavianCharacters.namerDot), with: ""),
        ]
        for position in letters.indices {
            var dropped = letters
            dropped.remove(at: position)
            var doubled = letters
            doubled.insert(letters[position], at: position)
            variants += [String(dropped), String(doubled)]
            if position + 1 < letters.count {
                var swapped = letters
                swapped.swapAt(position, position + 1)
                variants.append(String(swapped))
            }
        }
        return variants
    }

    static func wordsFromEnvironment() throws -> [String] {
        guard let path = ProcessInfo.processInfo.environment["VALIDITY_EQUIVALENCE_WORDS"] else { return [] }
        return try String(contentsOfFile: path, encoding: .utf8)
            .split(separator: "\n")
            .map(String.init)
    }

    /// `input` with every scalar outside printable ASCII as its code point,
    /// so a failure message neither floods the log with Shavian nor hides an
    /// invisible character.
    static func escaped(_ input: String) -> String {
        input.unicodeScalars.map { scalar in
            (0x20..<0x7F).contains(scalar.value) ? String(scalar) : String(format: "U+%04X", scalar.value)
        }.joined()
    }
}
