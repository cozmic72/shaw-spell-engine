//
//  TrieQueryMeasurement.swift
//  SpellingCorrectionKitTests
//
//  What a keystroke costs on the shipped tries: completions and a correction
//  lookup for every prefix of a few thousand words as typed, a slip in each;
//  and what checking a whole word costs, against the lookup it answers for.
//  Not a specification: it prints a report and asserts nothing. Runs only when
//  asked for, in release:
//
//      TRIE_QUERY_MEASUREMENT=1 swift test -c release -Xswiftc -enable-testing \
//          -Xswiftc -DDEBUG --filter TrieQueryMeasurement
//
//  `-DDEBUG` because other suites in the target call test hooks compiled only
//  under DEBUG.
//
//  With TRIE_QUERY_TRANSCRIPT=<path> it also writes every answer, so two
//  builds can be diffed for identical behaviour.
//
//  Lines of the report begin `TRIEQUERY `.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct TrieQueryMeasurement {

    static let environment = ProcessInfo.processInfo.environment
    static let isRequested = environment["TRIE_QUERY_MEASUREMENT"] != nil

    static let commonestWordCount = 1500
    static let sampledRarerWordCount = 1500
    static let slipSeed: UInt64 = 0x5EED

    struct Script: CustomTestStringConvertible {
        let resourceName: String
        let rules: [SpellingCorrectionRule]
        let adjacencyNeighbors: [Character: Set<Character>]
        let reachableLigatures: [Character: Set<Character>]
        let lengthPenaltyExponent: Double

        var testDescription: String { resourceName }
    }

    static let scripts = [
        Script(resourceName: "shavian-gb",
               rules: SpellingCorrectionRules.directedRules,
               adjacencyNeighbors: [:],
               reachableLigatures: TestLigatures.igc,
               lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent),
        Script(resourceName: "latin-gb",
               rules: LatinSpellingCorrectionRules.directedRules,
               adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
               reachableLigatures: [:],
               lengthPenaltyExponent: AutocompleteTrie.latinLengthPenaltyExponent),
    ]

    @Test(.enabled(if: isRequested), .serialized, arguments: scripts)
    func measureKeystrokes(on script: Script) throws {
        let trie = try TestTrie.shipped(script.resourceName)
        let typed = Self.typedWords(from: trie)
        var transcript = ""
        var completionTime = Duration.zero
        var correctionTime = Duration.zero
        var keystrokes = 0
        let clock = ContinuousClock()

        for word in typed {
            for length in 1...word.count {
                let prefix = String(word.prefix(length))
                keystrokes += 1
                var completions: (suggestions: [String], isValidWord: Bool)!
                completionTime += clock.measure { completions = trie.suggestions(for: prefix) }
                var result: LookupResult!
                correctionTime += clock.measure {
                    result = trie.lookUp(prefix,
                                         rules: script.rules,
                                         lengthPenaltyExponent: script.lengthPenaltyExponent,
                                         adjacencyNeighbors: script.adjacencyNeighbors,
                                         reachableLigatures: script.reachableLigatures)
                }
                transcript += Self.line(prefix, completions, result)
            }
        }

        print("TRIEQUERY \(script.resourceName): " + String(format: "%d nodes of %d bytes; %d words, %d keystrokes; completions %.1f µs/keystroke, corrections %.1f µs/keystroke",
                     trie.nodes.count, MemoryLayout<TrieNode>.stride, typed.count, keystrokes,
                     Self.microseconds(completionTime) / Double(keystrokes),
                     Self.microseconds(correctionTime) / Double(keystrokes)))
        if let directory = Self.environment["TRIE_QUERY_TRANSCRIPT"] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(script.resourceName).txt")
            try transcript.write(to: url, atomically: true, encoding: .utf8)
            try Self.capitalisedTranscript(of: typed, on: trie, script: script)
                .write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(script.resourceName)-capitalised.txt"),
                       atomically: true, encoding: .utf8)
        }
    }

    /// What accepting or rejecting a whole word costs: the check against the
    /// lookup it answers for, on the same words as typed and as stored.
    @Test(.enabled(if: isRequested), .serialized, arguments: scripts)
    func measureValidityChecks(on script: Script) throws {
        let trie = try TestTrie.shipped(script.resourceName)
        let typed = Self.typedWords(from: trie)
        var stored: [String] = []
        trie.forEachWord { word, _ in stored.append(word) }
        let words = typed + Swift.stride(from: 0, to: stored.count, by: max(1, stored.count / max(1, typed.count)))
            .map { stored[$0] }
        let clock = ContinuousClock()
        let checkTime = clock.measure {
            for word in words { _ = trie.isValidWord(word) }
        }
        let lookupTime = clock.measure {
            for word in words {
                _ = trie.lookUp(word,
                                rules: script.rules,
                                lengthPenaltyExponent: script.lengthPenaltyExponent,
                                adjacencyNeighbors: script.adjacencyNeighbors,
                                reachableLigatures: script.reachableLigatures).isValidWord
            }
        }
        print("TRIEQUERY \(script.resourceName): " + String(format: "%d words, half slipped; isValidWord %.1f µs/word, lookUp %.1f µs/word",
                     words.count,
                     Self.microseconds(checkTime) / Double(words.count),
                     Self.microseconds(lookupTime) / Double(words.count)))
    }

    /// Every answer again with each prefix's first letter capitalised, so the
    /// walk's case-swapped matching is in the transcript too.
    static func capitalisedTranscript(of typed: [String], on trie: AutocompleteTrie, script: Script) -> String {
        var transcript = ""
        for word in typed {
            for length in 1...word.count {
                let prefix = word.prefix(1).uppercased() + word.prefix(length).dropFirst()
                transcript += line(prefix,
                                   trie.suggestions(for: prefix),
                                   trie.lookUp(prefix,
                                               rules: script.rules,
                                               lengthPenaltyExponent: script.lengthPenaltyExponent,
                                               adjacencyNeighbors: script.adjacencyNeighbors,
                                               reachableLigatures: script.reachableLigatures))
            }
        }
        return transcript
    }

    /// The commonest words, then an even sample of the rest, each with one
    /// slip: a letter replaced by another of the word's own, dropped, or
    /// swapped with its neighbour.
    static func typedWords(from trie: AutocompleteTrie) -> [String] {
        var words: [(word: String, logFrequency: Double)] = []
        trie.forEachWord { words.append(($0, $1)) }
        words.sort { $0.logFrequency != $1.logFrequency ? $0.logFrequency > $1.logFrequency : $0.word < $1.word }
        let rarer = words.dropFirst(commonestWordCount)
        let stride = max(1, rarer.count / sampledRarerWordCount)
        let chosen = words.prefix(commonestWordCount).map(\.word)
            + Swift.stride(from: rarer.startIndex, to: rarer.endIndex, by: stride).map { words[$0].word }

        var random = SplitMix64(seed: slipSeed)
        return chosen.map { slipping(Array($0), using: &random) }
    }

    static func slipping(_ letters: [Character], using random: inout SplitMix64) -> String {
        guard letters.count > 1 else { return String(letters) }
        var slipped = letters
        let at = Int(random.next() % UInt64(letters.count - 1))
        switch random.next() % 3 {
        case 0: slipped[at] = letters[Int(random.next() % UInt64(letters.count))]
        case 1: slipped.remove(at: at)
        default: slipped.swapAt(at, at + 1)
        }
        return String(slipped)
    }

    static func line(_ prefix: String,
                     _ completions: (suggestions: [String], isValidWord: Bool),
                     _ result: LookupResult) -> String {
        let corrections = result.corrections
            .map { "\($0.word)/\($0.substitutionCount)/\($0.typedEndingCount)/\($0.score)" }
        let exact = result.exactMatches.map { "\($0.word)/\($0.frequency)" }
        let composed = result.composedStem.map { "\($0.endingLength):\($0.composedWords)" } ?? "-"
        return "\(prefix)\t\(completions.suggestions) \(completions.isValidWord)\t\(corrections) \(result.isValidWord)\t\(exact)\t\(composed)\n"
    }

    static func microseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1e6 + Double(duration.components.attoseconds) / 1e12
    }

    /// A seeded generator, so every run slips the same words the same way.
    struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }
}
