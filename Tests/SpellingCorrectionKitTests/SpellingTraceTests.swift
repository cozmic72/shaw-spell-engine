//
//  SpellingTraceTests.swift
//  SpellingCorrectionKitTests
//
//  The traced walk, driven by a scripted trace with no geometry: what it
//  reaches and how it prices what it reaches.
//

import Foundation
import Testing
@testable import SpellingCorrectionKit

/// Reads a scripted run of keys: each letter at the next key showing it,
/// absorbing the keys passed on the way, or skipped where it stands. It
/// ignores `remainingWeight`, so the walk's own budget is what gets tested.
/// A word may end before the last key only at `earlyEndingPrice` per key left.
private struct ScriptedTrace: SpellingTrace {
    let keys: [Character]
    let skipPrice = 2.0
    let absorbPrice = 1.0
    let earlyEndingPrice: Double?

    init(_ keys: String, earlyEndingPrice: Double? = nil) {
        self.keys = Array(keys)
        self.earlyEndingPrice = earlyEndingPrice
    }

    var start: Int { 0 }

    func completionWeight(at position: Int) -> Double? {
        scriptedCompletionWeight(at: position, keyCount: keys.count, earlyEndingPrice: earlyEndingPrice)
    }

    func letter(spelling character: Character) -> Character { character }

    func advances(spelling letter: Character, from position: Int, within remainingWeight: Double)
        -> [(position: Int, weight: Double)] {
        var steps = [(position: position, weight: skipPrice)]
        for index in position..<keys.count where keys[index] == letter {
            steps.append((index + 1, absorbPrice * Double(index - position)))
        }
        return steps
    }
}

struct SpellingTraceTests {

    private static let smallTrie: AutocompleteTrie = {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: [
            ("cat", 300), ("cart", 100), ("don't", 100),
            ("a", 2000), ("lot", 400), ("a lot", 500), ("·ann", 50),
        ])
        return trie
    }()

    private static let latinTrie: AutocompleteTrie = {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        let selection = try! TrieSelection(resourceName: "latin-gb")
        try! trie.build(from: selection.script, dialect: selection.dialect)
        return trie
    }()

    private func traced(
        _ keys: String,
        in trie: AutocompleteTrie = Self.smallTrie,
        budget: Double,
        contextMultiplier: ((String) -> Double)? = nil,
        userWords: [UserWord] = []
    ) -> [String: Double] {
        let found = trie.lookUp(tracing: ScriptedTrace(keys),
                                weightBudget: budget,
                                maxResults: .max,
                                contextMultiplier: contextMultiplier,
                                userWords: userWords)
        return Dictionary(uniqueKeysWithValues: found.map { ($0.word, $0.score) })
    }

    @Test func aSkippedLetterIsPricedByTheTrace() {
        #expect(traced("ct", budget: 2)["cat"] == log(300) - 2)
    }

    @Test func lettersPassedThroughAreAbsorbedAtTheTracesPrice() {
        #expect(traced("cxat", budget: 1)["cat"] == log(300) - 1)
    }

    @Test func aWordCostingMoreThanTheBudgetIsNotReached() {
        #expect(traced("ct", budget: 1.9)["cat"] == nil)
    }

    @Test func everyTracedWordTakesTheContextLiftHoweverLooselyItWasRead() {
        let lifted = traced("ct", budget: 2, contextMultiplier: { _ in exp(1) })
        #expect(lifted["cat"] == log(300) - 2 + log(exp(1)))
    }

    @Test func aSeparatorIsInsertedAtWhatACorrectionPaysForIt() {
        #expect(traced("dont", budget: 1)["don't"]
                == log(100) - AutocompleteTrie.separatorInsertionEditWeight)
    }

    @Test func aTraceNeverCrossesASpace() {
        #expect(traced("alot", budget: 1)["a lot"] == nil)
    }

    @Test func aWordBehindALeadingMarkerIsReachedWithoutTracingIt() {
        #expect(traced("ann", budget: 0)["·ann"] == log(50))
    }

    @Test func aUserWordIsTracedAndPricedLikeADictionaryWord() {
        let userWords = [UserWord(spelling: "zyx", lookupKey: "zyx")]
        let userWordLogFrequency = log(Double(AutocompleteTrie.userWordFrequency))

        #expect(traced("zyx", budget: 0, userWords: userWords)["zyx"] == userWordLogFrequency)
        #expect(traced("zx", budget: 2, userWords: userWords)["zyx"] == userWordLogFrequency - 2)
    }

    @Test func aWordEndingBeforeTheTraceDoesPaysTheTracesPriceForEndingThere() {
        func read(budget: Double, earlyEndingPrice: Double?) -> Double? {
            Self.smallTrie.lookUp(tracing: ScriptedTrace("axy", earlyEndingPrice: earlyEndingPrice),
                                  weightBudget: budget, maxResults: .max)
                .first { $0.word == "a" }?.score
        }

        #expect(read(budget: 2, earlyEndingPrice: 1) == log(2000) - 2)
        #expect(read(budget: 1.9, earlyEndingPrice: 1) == nil)
        #expect(read(budget: 2, earlyEndingPrice: nil) == nil)
    }

    @Test func aComposedFormScoresAtItsMountsPrice() throws {
        let trie = Self.latinTrie
        var stem = trie.rootIndex
        for character in "acidit" {
            stem = try #require(trie.childIndex(of: stem, matching: character))
        }
        let graftRoot = try #require(trie.children(of: stem).first {
            trie.graftRootIndices.contains($0) && trie.nodes[Int($0)].char == "i"
        })
        let price = try #require(trie.logPrice(of: .init(stem: stem, graftRoot: graftRoot)))

        #expect(traced("acidities", in: trie, budget: 0)["acidities"] == price)
    }

    // MARK: - A trace still being drawn

    private struct Reading: Equatable {
        let word: String
        let score: Double
    }

    private static let growingBudgetCeiling = 4.0

    /// A budget that grows with the trace, as a gesture's does with its length.
    private static func budget(forLength length: Int) -> Double {
        min(Double(length), growingBudgetCeiling)
    }

    private static func read(
        _ trace: GrowingScriptedTrace,
        continuing walk: inout TraceWalk<GrowingScriptedTrace>,
        in trie: AutocompleteTrie,
        completingPrefixes: Bool
    ) -> [Reading] {
        trie.lookUp(tracing: trace, continuing: &walk, weightBudget: budget(forLength: trace.keys.count),
                    maxResults: .max, completingPrefixes: completingPrefixes)
            .map { Reading(word: $0.word, score: $0.score) }
    }

    /// What `keys` spell after each one arrives, read by one walk carried
    /// through them all, and that walk.
    private static func readingsAsItGrows(
        _ keys: String,
        in trie: AutocompleteTrie,
        completingPrefixes: Bool,
        earlyEndingPrice: Double? = nil,
        stateLimit: Int = .max
    ) -> (readings: [[Reading]], walk: TraceWalk<GrowingScriptedTrace>) {
        var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: growingBudgetCeiling, stateLimit: stateLimit)
        var trace = GrowingScriptedTrace(keys.prefix(1), earlyEndingPrice: earlyEndingPrice)
        var readings = [read(trace, continuing: &walk, in: trie, completingPrefixes: completingPrefixes)]
        for key in keys.dropFirst() {
            trace.append(key)
            readings.append(read(trace, continuing: &walk, in: trie, completingPrefixes: completingPrefixes))
        }
        return (readings, walk)
    }

    private static let growingScripts: [(keys: String, trie: AutocompleteTrie)] = [
        ("cxart", smallTrie), ("ct", smallTrie), ("dont", smallTrie), ("ann", smallTrie),
        ("acidities", latinTrie), ("strawbery", latinTrie), ("thequick", latinTrie),
    ]

    @Test func aTraceReadAsItGrowsSpellsWhatItWouldReadWhole() {
        for (keys, trie) in Self.growingScripts {
            let grown = Self.readingsAsItGrows(keys, in: trie, completingPrefixes: false).readings
            for length in 1...keys.count {
                let whole = trie.lookUp(tracing: ScriptedTrace(String(keys.prefix(length))),
                                        weightBudget: Self.budget(forLength: length), maxResults: .max)
                    .map { Reading(word: $0.word, score: $0.score) }
                #expect(grown[length - 1] == whole, "\(keys) read to \(length) keys")
            }
        }
    }

    @Test func aGrowingTraceCompletesWhatItWouldCompleteReadWhole() {
        for (keys, trie) in Self.growingScripts {
            let grown = Self.readingsAsItGrows(keys, in: trie, completingPrefixes: true).readings
            for length in 1...keys.count {
                var freshWalk = TraceWalk<GrowingScriptedTrace>(weightCeiling: Self.growingBudgetCeiling, stateLimit: .max)
                let whole = Self.read(GrowingScriptedTrace(keys.prefix(length)), continuing: &freshWalk,
                                      in: trie, completingPrefixes: true)
                #expect(grown[length - 1] == whole, "\(keys) read to \(length) keys")
            }
        }
    }

    @Test func oneWalkReadsAGrowingTraceBothWaysAsTwoWalksDo() {
        for (keys, trie) in Self.growingScripts {
            var bothWalk = TraceWalk<GrowingScriptedTrace>(weightCeiling: Self.growingBudgetCeiling, stateLimit: .max)
            var trace = GrowingScriptedTrace(keys.prefix(1))
            for length in 1...keys.count {
                if length > 1 { trace.append(keys[keys.index(keys.startIndex, offsetBy: length - 1)]) }
                let both = trie.lookUpFinishedAndUnfinished(
                    tracing: trace, continuing: &bothWalk, weightBudget: Self.budget(forLength: length), maxResults: .max)
                for completingPrefixes in [false, true] {
                    var freshWalk = TraceWalk<GrowingScriptedTrace>(weightCeiling: Self.growingBudgetCeiling, stateLimit: .max)
                    let alone = Self.read(GrowingScriptedTrace(keys.prefix(length)), continuing: &freshWalk,
                                          in: trie, completingPrefixes: completingPrefixes)
                    let fromBoth = completingPrefixes ? both.unfinished : both.finished
                    #expect(fromBoth.map { Reading(word: $0.word, score: $0.score) } == alone,
                            "\(keys) read to \(length) keys, completing prefixes: \(completingPrefixes)")
                }
            }
        }
    }

    /// `a` settles once `x` arrives and is never walked to again: only what
    /// the walk kept can end it before the trace, at the price the trace has
    /// grown to.
    @Test func aWordEndingBeforeAGrowingTraceIsPricedAsTheTraceWouldBeReadWhole() {
        let keys = "axyz"
        let grown = Self.readingsAsItGrows(keys, in: Self.smallTrie, completingPrefixes: false,
                                           earlyEndingPrice: 1).readings
        for length in 1...keys.count {
            let whole = Self.smallTrie.lookUp(tracing: ScriptedTrace(String(keys.prefix(length)), earlyEndingPrice: 1),
                                              weightBudget: Self.budget(forLength: length), maxResults: .max)
                .map { Reading(word: $0.word, score: $0.score) }
            #expect(grown[length - 1] == whole, "\(keys) read to \(length) keys")
        }
        #expect(grown[2].contains(Reading(word: "a", score: log(2000) - 2)))
    }

    private static let wordAndItsContinuation: AutocompleteTrie = {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: [("a", 2000), ("ant", 100)])
        return trie
    }()

    @Test func onlyAWordEndingWhereAGrowingTraceEndsIsContinued() {
        func readUnfinished(_ keys: Substring) -> [String] {
            var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: 1, stateLimit: .max)
            return Self.wordAndItsContinuation.lookUp(tracing: GrowingScriptedTrace(keys, earlyEndingPrice: 1),
                                                      continuing: &walk, weightBudget: 1, maxResults: .max,
                                                      completingPrefixes: true)
                .map(\.word)
        }

        #expect(readUnfinished("a") == ["a", "ant"])
        #expect(readUnfinished("ax") == ["a"])
    }

    @Test func aCarriedWalkKeepsEachSettledStateOnce() {
        for (keys, trie) in Self.growingScripts {
            let carried = Self.readingsAsItGrows(keys, in: trie, completingPrefixes: false).walk
            var freshWalk = TraceWalk<GrowingScriptedTrace>(weightCeiling: Self.growingBudgetCeiling, stateLimit: .max)
            _ = Self.read(GrowingScriptedTrace(keys[...]), continuing: &freshWalk, in: trie, completingPrefixes: false)
            #expect(carried.stateCount == freshWalk.stateCount, "\(keys)")
        }
    }

    /// `cart` is also one of the user's words, which are traced without the
    /// walk's states: a walk given up must not offer it either.
    @Test func aWalkOverItsStateLimitIsGivenUpForGood() {
        let statesToReadTwoKeys = Self.readingsAsItGrows("ca", in: Self.smallTrie, completingPrefixes: false)
            .walk.largestReadingStateCount
        var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: Self.growingBudgetCeiling, stateLimit: statesToReadTwoKeys + 1)
        var trace = GrowingScriptedTrace("c")
        func read() -> [String] {
            Self.smallTrie.lookUp(tracing: trace, continuing: &walk,
                                  weightBudget: Self.budget(forLength: trace.keys.count), maxResults: .max,
                                  userWords: [UserWord(spelling: "cart", lookupKey: "cart")])
                .map(\.word)
        }

        _ = read()
        trace.append("a")
        #expect(read().contains("cat"))
        #expect(!walk.hasGivenUp)

        trace.append("r")
        _ = read()
        trace.append("t")
        #expect(read() == [])
        #expect(walk.hasGivenUp)
        #expect(walk.stateCount == 0)

        trace.append("s")
        #expect(read() == [])
        #expect(walk.hasGivenUp)
    }

    @Test func aWalkWithinItsStateLimitHasNotGivenUp() {
        let unbounded = Self.readingsAsItGrows("cart", in: Self.smallTrie, completingPrefixes: false)

        #expect(unbounded.readings.last?.contains { $0.word == "cart" } == true)
        #expect(!unbounded.walk.hasGivenUp)
    }

    /// At a tenth of a nat per key absorbed, `a` costs 0.1 and the `b` nine
    /// keys on 0.9: exactly the ceiling, which `1.0 - 0.9` rounds to just
    /// under 0.1. The kept `a` must still be walked on to the `b` that
    /// settles when the last key arrives.
    @Test func aKeptStateWhoseLeastAdvanceJustFitsTheCeilingIsWalkedOn() {
        let keys = "xa" + String(repeating: "y", count: 9) + "by"
        let trie = TestTrie.synthetic(["ab": 100])
        var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: 1, stateLimit: .max)
        var trace = GrowingScriptedTrace(keys.prefix(1), earlyEndingPrice: 0, absorbPrice: 0.1)
        func read(continuing walk: inout TraceWalk<GrowingScriptedTrace>, _ trace: GrowingScriptedTrace) -> [Reading] {
            trie.lookUp(tracing: trace, continuing: &walk, weightBudget: 1, maxResults: .max)
                .map { Reading(word: $0.word, score: $0.score) }
        }

        var carried = read(continuing: &walk, trace)
        for key in keys.dropFirst() {
            trace.append(key)
            carried = read(continuing: &walk, trace)
        }

        var freshWalk = TraceWalk<GrowingScriptedTrace>(weightCeiling: 1, stateLimit: .max)
        let fresh = read(continuing: &freshWalk, GrowingScriptedTrace(keys[...], earlyEndingPrice: 0, absorbPrice: 0.1))
        #expect(fresh == [Reading(word: "ab", score: log(100) - 1)], "Precondition: read whole, the trace spells ab")
        #expect(carried == fresh)
    }

    /// Every word ends at both of `TwoEndingsTrace`'s ends; the walk meets
    /// them in hash order, so twenty words leave a reading that kept
    /// whichever came last no chance of scoring them all right.
    @Test func aWordReachedAtTwoEndsOfTheInputScoresAtTheCheaperEnd() {
        let letters = "abcdefghijklmnopqrst"
        let trie = TestTrie.synthetic([
            "a": 100, "b": 100, "c": 100, "d": 100, "e": 100, "f": 100, "g": 100, "h": 100, "i": 100, "j": 100,
            "k": 100, "l": 100, "m": 100, "n": 100, "o": 100, "p": 100, "q": 100, "r": 100, "s": 100, "t": 100,
        ])
        var walk = TraceWalk<TwoEndingsTrace>(weightCeiling: 5, stateLimit: .max)

        let found = trie.lookUp(tracing: TwoEndingsTrace(), continuing: &walk, weightBudget: 5, maxResults: .max)

        #expect(Set(found.map(\.word)) == Set(letters.map(String.init)))
        #expect(found.allSatisfy { $0.score == log(100) - TwoEndingsTrace.cheaperEnd.weight })
    }

    @Test func anUnfinishedTraceOffersTheWordsThatContinueIt() {
        var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: 0, stateLimit: .max)
        let unfinished = Self.smallTrie.lookUp(tracing: GrowingScriptedTrace("ca"), continuing: &walk,
                                               weightBudget: 0, maxResults: .max, completingPrefixes: true)

        #expect(unfinished.map(\.word) == ["cat", "cart"])
        #expect(unfinished.map(\.score) == [log(300), log(100)])
    }

    @Test func aFinishedTraceIsNotCompleted() {
        var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: 0, stateLimit: .max)
        let finished = Self.smallTrie.lookUp(tracing: GrowingScriptedTrace("a"), continuing: &walk,
                                             weightBudget: 0, maxResults: .max)

        #expect(finished.map(\.word) == ["a"])
    }

    @Test func aFinishedTraceThatSpellsNoWordOffersNoneItCouldGoOnTo() {
        var walk = TraceWalk<GrowingScriptedTrace>(weightCeiling: 0, stateLimit: .max)
        let finished = Self.smallTrie.lookUp(tracing: GrowingScriptedTrace("ca"), continuing: &walk,
                                             weightBudget: 0, maxResults: .max)

        #expect(finished.isEmpty)
    }
}

/// Reads any one letter to either of two ends, neither settled, and nothing
/// after it.
private struct TwoEndingsTrace: GrowingSpellingTrace {
    static let cheaperEnd = (position: 1, weight: 1.0)
    static let dearerEnd = (position: 2, weight: 2.0)

    var start: Int { 0 }
    var settledLength: Int { 1 }

    func completionWeight(at position: Int) -> Double? { position == start ? nil : 0 }
    func isSettled(_ position: Int) -> Bool { position == start }

    func letter(spelling character: Character) -> Character { character }

    func advances(spelling letter: Character, from position: Int, within remainingWeight: Double)
        -> [(position: Int, weight: Double)] {
        position == start ? [Self.dearerEnd, Self.cheaperEnd] : []
    }

    func advances(spelling letter: Character, from position: Int, within remainingWeight: Double,
                  beyond earlierLength: Int) -> [(position: Int, weight: Double)] {
        earlierLength == 0 ? advances(spelling: letter, from: position, within: remainingWeight) : []
    }

    func leastAdvance(from position: Int, within remainingWeight: Double, beyond earlierLength: Int)
        -> (settled: Double, atEnd: Double) {
        (.infinity, .infinity)
    }
}

private func scriptedCompletionWeight(at position: Int, keyCount: Int, earlyEndingPrice: Double?) -> Double? {
    position == keyCount ? 0 : earlyEndingPrice.map { $0 * Double(keyCount - position) }
}

/// A `ScriptedTrace` whose keys are still arriving. A reading that takes the
/// last key ends where the input ends now, and is taken back when another
/// arrives; one that stops short of it is settled.
private struct GrowingScriptedTrace: GrowingSpellingTrace {
    private(set) var keys: [Character]
    let skipPrice = 2.0
    let absorbPrice: Double
    let earlyEndingPrice: Double?

    init(_ keys: Substring, earlyEndingPrice: Double? = nil, absorbPrice: Double = 1.0) {
        self.keys = Array(keys)
        self.earlyEndingPrice = earlyEndingPrice
        self.absorbPrice = absorbPrice
    }

    mutating func append(_ key: Character) { keys.append(key) }

    var start: Int { 0 }
    var settledLength: Int { keys.count }

    func completionWeight(at position: Int) -> Double? {
        scriptedCompletionWeight(at: position, keyCount: keys.count, earlyEndingPrice: earlyEndingPrice)
    }
    func isSettled(_ position: Int) -> Bool { position < keys.count }

    func letter(spelling character: Character) -> Character { character }

    func advances(spelling letter: Character, from position: Int, within remainingWeight: Double)
        -> [(position: Int, weight: Double)] {
        advances(spelling: letter, from: position, within: remainingWeight, beyond: 0)
    }

    func advances(spelling letter: Character, from position: Int, within remainingWeight: Double,
                  beyond earlierLength: Int) -> [(position: Int, weight: Double)] {
        var steps = earlierLength == 0 ? [(position: position, weight: skipPrice)] : []
        // The key that was last when the trace was `earlierLength` long was
        // read then only as its end.
        for index in max(position, earlierLength - 1)..<keys.count where keys[index] == letter {
            steps.append((index + 1, absorbPrice * Double(index - position)))
        }
        return steps
    }

    func leastAdvance(from position: Int, within remainingWeight: Double, beyond earlierLength: Int)
        -> (settled: Double, atEnd: Double) {
        let firstNewKey = max(position, earlierLength - 1)
        let lastKey = keys.count - 1
        return (settled: firstNewKey < lastKey ? absorbPrice * Double(firstNewKey - position) : .infinity,
                atEnd: absorbPrice * Double(lastKey - position))
    }
}
