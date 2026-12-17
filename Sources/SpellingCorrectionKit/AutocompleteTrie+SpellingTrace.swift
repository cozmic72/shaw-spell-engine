//
//  AutocompleteTrie+SpellingTrace.swift
//  SpellingCorrectionKit
//
//  The second walk over the trie: the letters come from an input that is read
//  rather than typed — a swipe, say — and the input prices each reading. It
//  shares the correction walk's landings, edges, seeds and scoring; only the
//  question asked at each edge differs.
//

/// An input that spells one word a letter at a time, without the walk knowing
/// what kind of input it is. The walk offers each letter the trie could spell
/// next; the trace answers where reading that letter leaves it and what the
/// reading costs.
///
/// Every price is the trace's own, in nats on the scale `rank` subtracts from
/// log frequency, and that includes the loose readings a gesture needs:
///  - a letter the input SKIPPED is an advance that stays where it is;
///  - letters the input passed through but did not mean are ABSORBED by
///    advancing past them, their price included in the step's weight.
public protocol SpellingTrace {
    associatedtype Position: Hashable
    /// A letter as the trace reads it: what it compares, worked out once per
    /// letter rather than at every step that offers it.
    associatedtype Letter

    var start: Position { get }

    /// What completing a word at `position` costs (≥ 0), or nil where none
    /// may end. A trace still growing may price a settled position anew each
    /// time it grows, so a walk keeps no completion price from one reading to
    /// the next.
    func completionWeight(at position: Position) -> Double?

    /// How the trace reads `character`. A walk asks once per character and
    /// keeps the answer for every reading of the input.
    func letter(spelling character: Character) -> Letter

    /// Every way reading `letter` at `position` can advance, each with what
    /// that reading costs (≥ 0). Matching case is the trace's to decide.
    /// `remainingWeight` is what the walk can still afford: a step costing
    /// more may be left out, and is discarded if it is not.
    func advances(spelling letter: Letter, from position: Position, within remainingWeight: Double)
        -> [(position: Position, weight: Double)]
}

/// A trace still being drawn, read again each time it has grown. What it has
/// SETTLED it reads the same however much longer it grows, so a walk keeps
/// those readings; a reading that ends where the input ends now is taken back
/// when the input moves on.
public protocol GrowingSpellingTrace: SpellingTrace {
    /// How much of the input is settled. It only grows, and from 1: 0 stands
    /// for a trace not yet read.
    var settledLength: Int { get }

    func isSettled(_ position: Position) -> Bool

    /// The readings `advances(spelling:from:within:)` gives now and did not
    /// give when `settledLength` was `earlierLength`: those settled since,
    /// and those ending where the input ends now.
    ///
    /// A settled reading among them leads to a position no reading had
    /// reached then: positions settle in order, which is what lets a walk
    /// keep each settled state without ever meeting it again.
    func advances(
        spelling letter: Letter,
        from position: Position,
        within remainingWeight: Double,
        beyond earlierLength: Int
    ) -> [(position: Position, weight: Double)]

    /// No more than the least any of those readings costs, whatever the
    /// letter, among the ones costing no more than `remainingWeight`: the
    /// settled ones, and the ones ending where the input ends now. Infinite
    /// where there is none.
    ///
    /// Asked once for all the states a walk has kept at `position` since the
    /// trace was `earlierLength` long (so never 0), to pass over the ones
    /// that can afford neither without offering them a letter.
    func leastAdvance(from position: Position, within remainingWeight: Double, beyond earlierLength: Int)
        -> (settled: Double, atEnd: Double)
}

/// A character of a spelling as a traced walk reads it.
private enum TracedLetter<Letter> {
    /// ASCII whitespace, which a trace never reads since it spells one word;
    /// or the root's code, which spells nothing.
    case unread
    case separator
    case letter(Letter)
}

/// A walk state: where in the spelling, and where in the trace.
private struct TraceState<Place: Hashable, Position: Hashable>: Hashable {
    let place: Place
    let position: Position
}

/// Where a traced descent is in the trie: a node, and the mount it came
/// through. A `Landing` less its compound prefix, which a trace never has.
private struct TrieSpot: Hashable {
    let nodeIndex: UInt32
    let mount: AutocompleteTrie.Mount?
}

extension Dictionary where Value == Double {
    /// Records `weight` under `key` unless no lower; true when it was recorded.
    /// One hash for the common outcome, a first visit.
    fileprivate mutating func recordIfLower(_ weight: Double, at key: Key) -> Bool {
        guard let previous = updateValue(weight, forKey: key) else { return true }
        guard previous > weight else {
            self[key] = previous
            return false
        }
        return true
    }
}

/// What a traced walk keeps of an input between readings: every state it
/// reached at a settled position, each at its lowest weight. Reading the
/// trace again once it has grown starts from these. Every kept position is
/// still asked what it has gained, but only a state that can afford a new
/// reading is walked on from.
///
/// The states name one trie's nodes, so one trie reads it from first to last.
public struct TraceWalk<Trace: GrowingSpellingTrace> {
    fileprivate typealias Position = Trace.Position

    fileprivate struct SettledState {
        let spot: TrieSpot
        let weight: Double
    }

    /// The states settled at one position. A position settles once, so one
    /// reading gathers them all.
    fileprivate struct SettledPosition {
        let position: Position
        var states: [SettledState] = []
        var leastWeight = Double.infinity
    }

    /// Whether a reading of the input came to `stateLimit` states in hand.
    /// It is given up for good: what was kept is gone, so no later reading
    /// has a state to go on from, and every one spells nothing.
    public fileprivate(set) var hasGivenUp = false

    fileprivate var settled: [SettledPosition] = []
    fileprivate var settledStateCount = 0
    #if DEBUG
    fileprivate var mostStatesInHand = 0
    #endif
    fileprivate var readLength = 0
    /// How the trace reads each trie code, indexed by code: worked out at the
    /// first reading, so no edge decodes its code.
    fileprivate var letters: [TracedLetter<Trace.Letter>] = []
    fileprivate weak var trie: AutocompleteTrie?
    fileprivate let weightCeiling: Double
    fileprivate let stateLimit: Int

    /// - Parameters:
    ///   - weightCeiling: the most any reading of the input will be given as
    ///     its budget. A settled state is kept up to this weight, since an
    ///     input's budget may grow with it.
    ///   - stateLimit: how many states in hand, the settled ones a reading
    ///     began with included, give the input up.
    public init(weightCeiling: Double, stateLimit: Int) {
        self.weightCeiling = weightCeiling
        self.stateLimit = stateLimit
    }
}

#if DEBUG
extension TraceWalk {
    /// NOT SUPPORTED API — MEASUREMENT HOOKS: the settled states held between
    /// readings and the bytes they take, and the most states any one reading
    /// had in hand, kept and new together.
    public var stateCount: Int { settledStateCount }
    public var largestReadingStateCount: Int { mostStatesInHand }
    public var byteCount: Int {
        settled.capacity * MemoryLayout<SettledPosition>.stride
            + settled.reduce(0) { $0 + $1.states.capacity } * MemoryLayout<SettledState>.stride
    }
}
#endif

extension AutocompleteTrie {

    /// The words `trace` spells as it stands, best first — dictionary words,
    /// the forms their mounts compose, and `userWords` — scored exactly as
    /// corrections are, with the trace's prices as the edit weight. `walk`
    /// carries what earlier readings of the trace settled. Nothing once
    /// `walk` has given up.
    ///
    /// One word only: no space is ever crossed and no word is split. A word
    /// costing more than `weightBudget` is not reached.
    ///
    /// - Parameter completingPrefixes: also offers the words that CONTINUE
    ///   what the trace spells so far, for an input not yet finished. The
    ///   letters a completion adds were never traced and cost nothing, so a
    ///   finished input is better read without them.
    public func lookUp<Trace: GrowingSpellingTrace>(
        tracing trace: Trace,
        continuing walk: inout TraceWalk<Trace>,
        weightBudget: Double,
        maxResults: Int,
        completingPrefixes: Bool = false,
        contextMultiplier: ((String) -> Double)? = nil,
        userWords: [UserWord] = []
    ) -> [SpellingCorrection] {
        guard let reached = reach(trace, continuing: &walk, weightBudget: weightBudget) else { return [] }
        return ranked(reached, completingPrefixes: completingPrefixes, maxResults: maxResults,
                      contextMultiplier: contextMultiplier,
                      tracedUserWords: traced(userWords, along: trace, weightBudget: weightBudget))
    }

    /// `lookUp(tracing:continuing:)` both ways from one walk: `finished` as
    /// without `completingPrefixes`, `unfinished` as with it.
    public func lookUpFinishedAndUnfinished<Trace: GrowingSpellingTrace>(
        tracing trace: Trace,
        continuing walk: inout TraceWalk<Trace>,
        weightBudget: Double,
        maxResults: Int,
        contextMultiplier: ((String) -> Double)? = nil,
        userWords: [UserWord] = []
    ) -> (finished: [SpellingCorrection], unfinished: [SpellingCorrection]) {
        guard let reached = reach(trace, continuing: &walk, weightBudget: weightBudget) else { return ([], []) }
        let tracedUserWords = traced(userWords, along: trace, weightBudget: weightBudget)
        func ranked(completingPrefixes: Bool) -> [SpellingCorrection] {
            self.ranked(reached, completingPrefixes: completingPrefixes, maxResults: maxResults,
                        contextMultiplier: contextMultiplier, tracedUserWords: tracedUserWords)
        }
        return (ranked(completingPrefixes: false), ranked(completingPrefixes: true))
    }

    /// Nil once `walk` has given up.
    private func reach<Trace: GrowingSpellingTrace>(
        _ trace: Trace,
        continuing walk: inout TraceWalk<Trace>,
        weightBudget: Double
    ) -> (unsettled: [TrieSpot: Double], settled: [TrieSpot: Double])? {
        precondition(isBuilt, "A trace was looked up in a trie that has not finished building")
        let reached = spotsReached(by: trace, continuing: &walk, weightBudget: weightBudget)
        return walk.hasGivenUp ? nil : reached
    }

    private func traced<Trace: GrowingSpellingTrace>(
        _ userWords: [UserWord], along trace: Trace, weightBudget: Double
    ) -> [(userWord: UserWord, cost: EditCost)] {
        userWords.compactMap { userWord in
            tracedCost(of: userWord.lookupKey, along: trace, weightBudget: weightBudget)
                .map { cost in (userWord: userWord, cost: cost) }
        }
    }

    private func ranked(
        _ reached: (unsettled: [TrieSpot: Double], settled: [TrieSpot: Double]),
        completingPrefixes: Bool,
        maxResults: Int,
        contextMultiplier: ((String) -> Double)?,
        tracedUserWords: [(userWord: UserWord, cost: EditCost)]
    ) -> [SpellingCorrection] {
        func landings(at spots: [TrieSpot: Double], includingPrefixes: Bool) -> [Landing: EditCost] {
            var landings: [Landing: EditCost] = [:]
            for (spot, weight) in spots where includingPrefixes || nodes[Int(spot.nodeIndex)].isWord {
                landings[landing(at: spot, spelling: spelling(of: spot))] = EditCost.free.addingTraceWeight(weight)
            }
            return landings
        }
        // A finished trace goes straight to `rank`, not through
        // `wordCandidates`: it prices every letter of a word, skipped ones
        // included, and a baked completion would add letters it was never
        // asked about at no price. For the same reason length needs no price
        // of its own. An unfinished one continues only a reading ending where
        // the input ends now: one ending at a settled position leaves input
        // after it that a continuation's free letters would never be read from.
        let endingNow = landings(at: reached.unsettled, includingPrefixes: completingPrefixes)
        var candidates = completingPrefixes ? wordCandidates(reachedFrom: endingNow, reach: .alternatives) : endingNow
        for (landing, cost) in landings(at: reached.settled, includingPrefixes: false) {
            cost.recordAsBest(in: &candidates, at: landing)
        }
        let ranked = rank(candidates,
                          userWordCompletions: tracedUserWords,
                          lengthPenalty: { _ in 0 },
                          contextMultiplier: contextMultiplier)
        return Array(ranked.prefix(maxResults))
    }

    /// Every spot `trace` can end at as it stands, at its lowest weight
    /// including the completion price, split by whether it ends at a settled
    /// position.
    /// What this reading settles is kept; what it reaches at the trace's end
    /// does not outlive it.
    private func spotsReached<Trace: GrowingSpellingTrace>(
        by trace: Trace,
        continuing walk: inout TraceWalk<Trace>,
        weightBudget: Double
    ) -> (unsettled: [TrieSpot: Double], settled: [TrieSpot: Double]) {
        precondition(weightBudget <= walk.weightCeiling,
                     "A reading's budget is over the ceiling its walk settled states under")
        var bestWeights: [TraceState<TrieSpot, Trace.Position>: Double] = [:]
        bestWeights.reserveCapacity(4096)
        let stateRoom = walk.stateLimit - walk.settledStateCount
        func walkOn(from spot: TrieSpot, at position: Trace.Position, weight: Double, beyond earlierLength: Int) {
            walkTrace(trace, at: position, landing: landing(at: spot, spelling: ""), weight: weight,
                      beyond: earlierLength, letters: walk.letters, weightBudget: weightBudget,
                      weightCeiling: walk.weightCeiling, stateRoom: stateRoom, bestWeights: &bestWeights)
        }
        precondition(trace.settledLength > 0, "A trace is read once it has settled where it starts")
        if walk.readLength == 0 {
            walk.trie = self
            walk.letters = (0..<TrieAlphabet.codeCount).map { code in
                TrieAlphabet.character(of: UInt8(code)).map { Self.tracedLetter($0, along: trace) } ?? .unread
            }
            for seed in descentStarts() {
                let spot = TrieSpot(nodeIndex: seed.index, mount: nil)
                bestWeights[TraceState(place: spot, position: trace.start)] = 0
                walkOn(from: spot, at: trace.start, weight: 0, beyond: 0)
            }
        } else {
            precondition(walk.trie === self,
                         "A walk is continued by the trie that began it: its states are that trie's nodes")
            for held in walk.settled {
                let least = trace.leastAdvance(from: held.position, within: walk.weightCeiling - held.leastWeight,
                                               beyond: walk.readLength)
                // Added, not subtracted from the limit: the walk adds a step
                // to its weight, and a subtraction can round the other way.
                for state in held.states where state.weight + least.settled <= walk.weightCeiling
                    || state.weight + least.atEnd <= weightBudget {
                    walkOn(from: state.spot, at: held.position, weight: state.weight, beyond: walk.readLength)
                }
            }
        }
        walk.readLength = trace.settledLength
        #if DEBUG
        walk.mostStatesInHand = max(walk.mostStatesInHand, walk.settledStateCount + bestWeights.count)
        #endif
        guard bestWeights.count < stateRoom else {
            walk.hasGivenUp = true
            walk.settled = []
            walk.settledStateCount = 0
            return ([:], [:])
        }

        var unsettled: [TrieSpot: Double] = [:]
        var newlySettled: [Trace.Position: Int] = [:]
        for (state, weight) in bestWeights {
            if trace.isSettled(state.position) {
                let index = newlySettled[state.position] ?? walk.settled.count
                if index == walk.settled.count {
                    newlySettled[state.position] = index
                    walk.settled.append(.init(position: state.position))
                }
                walk.settled[index].states.append(.init(spot: state.place, weight: weight))
                walk.settledStateCount += 1
                walk.settled[index].leastWeight = min(walk.settled[index].leastWeight, weight)
            } else if let completion = affordableCompletionWeight(of: trace, at: state.position, after: weight,
                                                                  within: weightBudget) {
                unsettled[state.place] = min(weight + completion, unsettled[state.place] ?? .infinity)
            }
        }
        // Every settled state, kept from earlier readings or settled by this
        // one: its completion is priced again each time the input grows.
        var settled: [TrieSpot: Double] = [:]
        for held in walk.settled {
            guard let completion = affordableCompletionWeight(of: trace, at: held.position, after: held.leastWeight,
                                                              within: weightBudget) else { continue }
            for state in held.states where state.weight + completion <= weightBudget {
                settled[state.spot] = min(state.weight + completion, settled[state.spot] ?? .infinity)
            }
        }
        return (unsettled, settled)
    }

    /// What completing a word at `position` costs, if a reading that cost
    /// `weight` to get there can still afford it.
    private func affordableCompletionWeight<Trace: SpellingTrace>(
        of trace: Trace,
        at position: Trace.Position,
        after weight: Double,
        within weightBudget: Double
    ) -> Double? {
        guard let completion = trace.completionWeight(at: position) else { return nil }
        precondition(completion >= 0,
                     "Completing a word costs nothing or more; a negative price would score it over its frequency")
        return weight + completion <= weightBudget ? completion : nil
    }

    /// Depth-first from one state over (spot, trace position), through the
    /// readings the trace gives beyond `earlierLength`. Each step descends one
    /// trie edge, so the walk is bounded by the trie's depth; `bestWeights`
    /// cuts a state another descent reached at no higher weight.
    ///
    /// Endings are crossed only as far as the trace spells them — mounts are
    /// edges like any other.
    ///
    /// The landings it walks carry no spelling, and a state none at all: a
    /// `String` is made only for a spot the trace ends at, since one per edge
    /// would cost more than the walk.
    private func walkTrace<Trace: GrowingSpellingTrace>(
        _ trace: Trace,
        at position: Trace.Position,
        landing: Landing,
        weight: Double,
        beyond earlierLength: Int,
        letters: [TracedLetter<Trace.Letter>],
        weightBudget: Double,
        weightCeiling: Double,
        stateRoom: Int,
        bestWeights: inout [TraceState<TrieSpot, Trace.Position>: Double]
    ) {
        for child in children(of: landing.nodeIndex) {
            let steps = traceSteps(spelling: letters[Int(nodes[Int(child)].code)], from: position, along: trace,
                                   within: weightCeiling - weight, beyond: earlierLength)
            guard !steps.isEmpty, let entered = entering(child, from: landing) else { continue }
            let next = Landing(nodeIndex: entered.nodeIndex, spelling: "", carryingReentryStateOf: entered)
            let spot = TrieSpot(nodeIndex: next.nodeIndex, mount: next.mount)
            for step in steps {
                let stepped = weight + step.weight
                guard stepped <= (trace.isSettled(step.position) ? weightCeiling : weightBudget),
                      bestWeights.count < stateRoom,
                      bestWeights.recordIfLower(stepped, at: TraceState(place: spot, position: step.position))
                else { continue }
                walkTrace(trace, at: step.position, landing: next, weight: stepped, beyond: 0, letters: letters,
                          weightBudget: weightBudget, weightCeiling: weightCeiling, stateRoom: stateRoom,
                          bestWeights: &bestWeights)
            }
        }
    }

    /// The landing a traced descent stands on at `spot`. A spot is all a kept
    /// state holds, and it is enough: a trace never commits a compound prefix,
    /// and a mount's price is the mount's alone.
    private func landing(at spot: TrieSpot, spelling: String) -> Landing {
        guard let mount = spot.mount else { return Landing(nodeIndex: spot.nodeIndex, spelling: spelling) }
        guard let crossed = entering(mount.graftRoot, from: Landing(nodeIndex: mount.stem)) else {
            preconditionFailure("A traced descent crossed a mount this trie does not price")
        }
        return Landing(nodeIndex: spot.nodeIndex, spelling: spelling, carryingReentryStateOf: crossed)
    }

    /// What a descent to `spot` spelled. Recovered, where the correction walk
    /// carries it, because a spot has one spelling: its node's from the root,
    /// or its mount's stem's and then the ending's from the graft root.
    private func spelling(of spot: TrieSpot) -> String {
        guard let mount = spot.mount else { return reconstructWord(from: spot.nodeIndex) }
        let ending = nodes[Int(mount.graftRoot)].char.map(String.init) ?? ""
        return surface(of: spot.nodeIndex, below: mount.graftRoot,
                       spelling: reconstructWord(from: mount.stem) + ending)
    }

    /// The cheapest way `trace` spells `spelling` from start to a complete
    /// position, or nil when it cannot within `weightBudget`. The walk a
    /// user word takes, since the trie does not hold it: the same steps over
    /// one spelling instead of a tree of them.
    private func tracedCost<Trace: GrowingSpellingTrace>(
        of spelling: String,
        along trace: Trace,
        weightBudget: Double
    ) -> EditCost? {
        let letters = spelling.map { Self.tracedLetter($0, along: trace) }
        var best: EditCost?
        var bestWeights: [TraceState<Int, Trace.Position>: Double] = [:]
        func walk(_ index: Int, _ position: Trace.Position, _ cost: EditCost) {
            guard bestWeights.recordIfLower(cost.weight, at: TraceState(place: index, position: position)) else { return }

            guard index < letters.count else {
                guard let completion = affordableCompletionWeight(of: trace, at: position, after: cost.weight,
                                                                  within: weightBudget) else { return }
                let ended = cost.addingTraceWeight(completion)
                if best.map({ ended.isBetter(than: $0) }) ?? true { best = ended }
                return
            }
            let steps = traceSteps(spelling: letters[index], from: position, along: trace,
                                   within: weightBudget - cost.weight, beyond: 0)
            for step in steps {
                let stepped = cost.addingTraceWeight(step.weight)
                guard stepped.weight <= weightBudget else { continue }
                walk(index + 1, step.position, stepped)
            }
        }
        walk(0, trace.start, .free)
        return best
    }

    /// How a walk reads `character` along `trace`: ASCII whitespace not at
    /// all, an insertable separator itself, and anything else as the trace
    /// reads it.
    private static func tracedLetter<Trace: SpellingTrace>(
        _ character: Character,
        along trace: Trace
    ) -> TracedLetter<Trace.Letter> {
        if character.isASCII {
            if character.isWhitespace { return .unread }
            if insertableSeparators.contains(character) { return .separator }
        }
        return .letter(trace.letter(spelling: character))
    }

    /// The ways one letter of a spelling can be read from `trace` that it
    /// could not when it was `earlierLength` long.
    private func traceSteps<Trace: GrowingSpellingTrace>(
        spelling letter: TracedLetter<Trace.Letter>,
        from position: Trace.Position,
        along trace: Trace,
        within remainingWeight: Double,
        beyond earlierLength: Int
    ) -> [(position: Trace.Position, weight: Double)] {
        switch letter {
        case .unread:
            return []
        case .separator:
            // A separator is no key a gesture visits, so it is inserted where
            // it stands at what a correction pays to insert one — even one
            // opening a mounted ending, which a correction prices as a letter
            // only so that `familys` reads `families`; a trace of `family's`
            // and one of `families` cross different keys. Standing still gains
            // nothing from the trace growing.
            return earlierLength == 0 ? [(position, Self.separatorInsertionEditWeight)] : []
        case .letter(let letter):
            let steps = trace.advances(spelling: letter, from: position, within: remainingWeight,
                                       beyond: earlierLength)
            precondition(steps.allSatisfy { $0.weight >= 0 },
                         "A trace step costs nothing or more; a negative price would score a word over its frequency")
            return steps
        }
    }
}
