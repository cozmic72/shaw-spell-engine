//
//  WholeTrace.swift
//  SpellingCorrectionKitTests
//
//  A trace read once, whole, through the walk a growing trace is read by.
//

@testable import SpellingCorrectionKit

/// A trace that is all there: everything settled, nothing to grow by.
private struct WholeTrace<Base: SpellingTrace>: GrowingSpellingTrace {
    let base: Base

    var start: Base.Position { base.start }
    var settledLength: Int { 1 }

    func completionWeight(at position: Base.Position) -> Double? { base.completionWeight(at: position) }
    func isSettled(_ position: Base.Position) -> Bool { true }

    func letter(spelling character: Character) -> Base.Letter { base.letter(spelling: character) }

    func advances(spelling letter: Base.Letter, from position: Base.Position, within remainingWeight: Double)
        -> [(position: Base.Position, weight: Double)] {
        base.advances(spelling: letter, from: position, within: remainingWeight)
    }

    func advances(spelling letter: Base.Letter, from position: Base.Position, within remainingWeight: Double,
                  beyond earlierLength: Int) -> [(position: Base.Position, weight: Double)] {
        earlierLength == 0 ? base.advances(spelling: letter, from: position, within: remainingWeight) : []
    }

    func leastAdvance(from position: Base.Position, within remainingWeight: Double, beyond earlierLength: Int)
        -> (settled: Double, atEnd: Double) {
        precondition(earlierLength > 0, "A whole trace is read once, and a first reading asks every letter")
        return (.infinity, .infinity)
    }
}

extension AutocompleteTrie {

    /// The words `trace` spells read whole, best first, as
    /// `lookUp(tracing:continuing:)` reads them.
    func lookUp<Trace: SpellingTrace>(
        tracing trace: Trace,
        weightBudget: Double,
        maxResults: Int,
        contextMultiplier: ((String) -> Double)? = nil,
        userWords: [UserWord] = []
    ) -> [SpellingCorrection] {
        var walk = TraceWalk<WholeTrace<Trace>>(weightCeiling: weightBudget, stateLimit: .max)
        return lookUp(tracing: WholeTrace(base: trace), continuing: &walk, weightBudget: weightBudget,
                      maxResults: maxResults, contextMultiplier: contextMultiplier, userWords: userWords)
    }
}
