//
//  AutocompleteTrie+SpellingCorrection.swift
//  Shaw Keys Core
//
//  Corrective trie walk: given a mistyped word, finds correct dictionary words
//  reachable by applying substitution rules against real trie edges.
//
//  The walk descends the typed word and the trie in lockstep, branching at each
//  position into the edit transitions labelled (a)-(h) in `walkCorrections`. A
//  substitution leading to a prefix no dictionary word starts with dies
//  immediately, which is what prunes the exponential rule space to the subset
//  that stays inside the dictionary; no candidate strings are generated and
//  re-looked-up from the root.
//
//  Every fully-consumed landing contributes its own word (if it is one) and
//  its precomputed completions, so bare completions, penalty-free ligature
//  landings and penalized corrections all compete in ONE ranked pool scored on
//  log-frequency minus accumulated edit weight. The typed word itself is never
//  emitted.
//
//  Two quantities are tracked separately and must not be conflated: the edit
//  COUNT gates reachability against the length-scaled budget, while the summed
//  WEIGHT drives ranking. Weight never buys reachability.
//
//  Every weight, floor and budget this walk applies — and both scripts' rule
//  tables — live in SpellingCorrection.swift.
//
import Foundation

/// A correct dictionary word reachable from a mistyped word, with ranking data.
public struct SpellingCorrection: Equatable {
    /// The correct dictionary word.
    public let word: String

    /// How many counted edits the BEST (lowest-weight) derivation needed:
    /// substitutions, deletions, insertions, transpositions, root re-entries
    /// and word-forming steps onto a mounted ending (0 up to the per-word edit
    /// budget; 0 when the only edit was a penalty-free half-ligature
    /// completion).
    public let substitutionCount: Int

    /// How many of those were word-forming steps onto an ending the user
    /// typed — `freind's` mounts `'s` off `friend` — rather than one the
    /// correction supplied, as `aswell` → `a's well` does.
    public let typedEndingCount: Int

    /// Ranking score in log-frequency space: `log(max(frequency, floor)) −
    /// (sum of the edits' weights) − lengthPenalty × extraCompletionChars`.
    /// Higher is better. Not comparable with plain (linear) word frequency —
    /// it ranks corrections against each other.
    public let score: Double

    /// `word`, stored at `frequency`, as the walk ranks it when reached from
    /// the first `typedCharacterCount` characters without an edit. For a
    /// caller ranking a word the walk did not reach against those it did.
    public static func unedited(
        _ word: String,
        frequency: Int,
        typedCharacterCount: Int,
        lengthPenaltyExponent: Double
    ) -> SpellingCorrection {
        SpellingCorrection(
            word: word, substitutionCount: 0, typedEndingCount: 0,
            score: AutocompleteTrie.uneditedScore(of: word, frequency: frequency,
                                                  typedCharacterCount: typedCharacterCount,
                                                  lengthPenaltyExponent: lengthPenaltyExponent)
        )
    }

    /// The walk's ranking: whether `lhs` is offered before `rhs`. A strict
    /// total order, so equal scores rank the same in every process.
    public static func ranksAhead(_ lhs: SpellingCorrection, _ rhs: SpellingCorrection) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.substitutionCount != rhs.substitutionCount {
            return lhs.substitutionCount < rhs.substitutionCount
        }
        // Exact ties order case-insensitively, so a word sits beside its
        // capitalised twin, and the lowercase twin goes first. A capitalised
        // twin is usually a proper noun that shares its spelling and its
        // corpus frequency with the common word — `Lot` and `lot` are both
        // 411660 — and the common word is what a mid-sentence correction
        // almost always means: `alot` offered `a Lot` ahead of `a lot`
        // (#230). Within a twin group uppercase has the lower code point, so
        // descending order puts lowercase first.
        //
        // The fold has to be the PRIMARY key. Applying the twin rule only
        // between twins, over a code-point order elsewhere, is not
        // transitive: `Beninese` < `Braunton` < `beninese` < `Beninese`.
        let lhsFolded = lhs.word.lowercased()
        let rhsFolded = rhs.word.lowercased()
        if lhsFolded != rhsFolded { return lhsFolded < rhsFolded }
        if lhs.word != rhs.word { return lhs.word > rhs.word }
        return lhs.typedEndingCount > rhs.typedEndingCount
    }
}

/// What one trie lookup answers: the ranked alternatives to what was typed,
/// and whether what was typed is itself a word.
///
/// ONE walk decides both. Validity used to be a second question asked down a
/// separate root-descent, which could not see the possessives the walk grafts
/// on, so a correctly typed `dog's` was reported invalid and auto-corrected
/// away. Anything that can spell a word has to be able to vouch for one.
public struct LookupResult: Equatable {
    /// Ranked alternatives to the typed word, best first. Never contains the
    /// typed word itself.
    public let corrections: [SpellingCorrection]

    /// Whether the typed word is a correct spelling: some derivation of the
    /// walk reaches it without correcting a slip — a real trie word, an entry
    /// reached past a leading marker, a ligature spelling in progress, or a
    /// possessive the walk forms from an attested stem.
    public let isValidWord: Bool

    /// The typed letters as the dictionary's words and the user's own that
    /// start with them, or are them, spell them, with no slip corrected: typed
    /// "paul", "Paul" for "Pauline". Any such word counts, not only those in
    /// `corrections`.
    public let beginnings: [String]

    /// The dictionary's own spellings of the typed letters, frequency-ranked
    /// — the STORED form a commit should preserve (typed "i" yields the
    /// pronoun "I") — followed by the user's own words these letters spell.
    /// Empty when the letters spell neither, which includes a valid
    /// possessive: the walk can spell `dog's`, but no entry stores it.
    ///
    /// Apostrophes come back in the style the user typed, not the U+0027 the
    /// entry stores — these strings are inserted into their text.
    public let exactMatches: [ExactMatch]

    /// The stem the typed letters were composed from, when they spell a
    /// possessive or other inflection the dictionary forms off a stored word
    /// rather than stores; nil otherwise, and always nil when `exactMatches`
    /// is filled.
    public let composedStem: ComposedStem?
}

/// The stem of a composed word, split where the longest mount leaves a
/// stored word: "peter's" is "peter" + "'s".
///
/// That word is the node the build mounted the ending on, which is not always
/// the morphological stem — `booties` is mounted off `boot`, not `booty`. A
/// caller deciding by it must check its answer against `composedWords`, which
/// holds only forms the dictionary really composes.
public struct ComposedStem: Equatable {
    /// How many trailing characters of the typed word are the ending.
    public let endingLength: Int

    /// The stem's letters resolved exactly as `LookupResult.exactMatches`
    /// resolves a typed word's.
    public let exactMatches: [ExactMatch]

    /// Every form the dictionary composes for the typed letters, off any of
    /// those stems.
    public let composedWords: [String]
}

/// One spelling of the typed letters, with the evidence for it.
public struct ExactMatch: Equatable {
    public let word: String

    /// The entry's corpus frequency. A user word the dictionary does not
    /// store has `userWordFrequency`, the count the walk ranks it at.
    public let frequency: Int

    /// Whether the user added this spelling to their own dictionary, whether
    /// or not the dictionary also stores it.
    public let isUserWord: Bool
}

/// A word the user added to their own dictionary. The trie is immutable, so
/// these join each lookup instead: a typed word whose key matches one is a
/// word, and a typed prefix of one completes to it at `userWordFrequency`.
public struct UserWord {
    /// The word exactly as the user stored it, apostrophes unfolded.
    public let storedSpelling: String
    let spelling: String
    let lookupKey: String

    /// - Parameters:
    ///   - spelling: The word as the user stored it.
    ///   - lookupKey: `spelling` prepared exactly as the caller prepares a
    ///     typed word for `lookUp` — the only form the two are compared in.
    public init(spelling: String, lookupKey: String) {
        self.storedSpelling = spelling
        self.spelling = AutocompleteTrie.foldingApostrophes(spelling)
        self.lookupKey = AutocompleteTrie.foldingApostrophes(lookupKey)
    }

    /// Whether a typed word, prepared as for `lookUp`, is this word.
    public func isSpelled(by typedLookupKey: String) -> Bool {
        lookupKey == AutocompleteTrie.foldingApostrophes(typedLookupKey)
    }
}

/// A landing reached by the corrective walk: a trie node, plus — when the walk
/// re-entered the root part-way through the typed word — the words it had
/// already completed before that re-entry.
///
/// Ordinary landings carry no prefix and behave exactly as a bare node index
/// did. A COMPOUND landing carries the first word (and the separator that will
/// join it), so the downstream expansion can reconstruct `first-second` from
/// the second word's node while still ranking on that node's own frequency.
/// Keying landings by this pair rather than by `UInt32` is what lets one
/// pipeline score simple and compound candidates on the same scale.
///
/// Hashed on EVERY field, so two derivations share an entry only when they
/// spell the same text priced the same way, and the merge can never hand one
/// candidate another's cost.
struct Landing: Hashable {
    /// The trie node the walk is currently at.
    let nodeIndex: UInt32

    /// Text already completed and committed before the current node's descent,
    /// including the joining separator — e.g. `"blue-"`. Empty for every
    /// landing that never re-entered the root.
    let completedPrefix: String

    /// Running sum of `log(frequency)` over every word already committed by a
    /// re-entry. Zero when `completedPrefix` is empty.
    ///
    /// A SUM AND A COUNT, not a list of frequencies: the composed score needs
    /// only `Σ log(fᵢ)` and `n` (see `composedLogFrequency`), so carrying them
    /// as two scalars keeps the walk's hot path allocation-free however many
    /// parts a candidate accumulates.
    let committedLogFrequencySum: Double

    /// How many words `completedPrefix` has committed. 0 for every landing that
    /// never re-entered the root, so a finished candidate's total part count is
    /// this plus one for the word the walk is still descending.
    let committedPartCount: Int

    /// What the current descent has spelled since it entered at a root — the
    /// walk's accumulator. `completedPrefix + spelledWord` is the candidate's
    /// full text, so no landing needs the trie to tell it what it spells.
    ///
    /// Carried rather than recovered: the descent may enter below the root (a
    /// skipped marker) or cross a mount into a suffix subtree shared by many
    /// stems. The path taken is the only thing that knows.
    let spelledWord: String

    /// The mount this descent crossed into a shared suffix subtrie, or nil
    /// while the walk is still inside the lexicon.
    ///
    /// THE BREADCRUMB THAT KEEPS A SHARED SUBTRIE HONEST. A suffix node is
    /// reached by every stem that mounts it, so it can say nothing about any
    /// one of them; the descent that entered knows which mount it took.
    let mount: AutocompleteTrie.Mount?

    /// `mount`'s price: the log of the composed surface's estimated frequency,
    /// which the build derived from the stem readings licensing it.
    ///
    /// Not `committedLogFrequencySum`, and not a part: an inflection CONTINUES
    /// one word, so it must not pay `composedLogFrequency`'s multi-part price.
    let graftLogFrequency: Double?

    var word: String { completedPrefix + spelledWord }

    /// Whether a compound's FINAL part clears `rootReentryMinimumPartLength`;
    /// a candidate that fails it is no candidate at all.
    ///
    /// Bounded on the finished candidate rather than in the walk, because the
    /// walk cannot yet know it: remaining INPUT is not the landed word's length
    /// once deletions shorten it or a completion lengthens it. Every part is
    /// spelled into the candidate, so every part must clear the bar — the
    /// committed ones were checked as they were committed, and this is the last.
    var finalPartIsLongEnough: Bool {
        committedPartCount == 0
            || spelledWord.count >= AutocompleteTrie.rootReentryMinimumPartLength
    }

    /// A landing that has not re-entered the root: a plain node, spelling
    /// whatever was needed to reach it (empty at the root itself, the marker at
    /// a dot-skip seed).
    init(nodeIndex: UInt32, spelling spelledWord: String = "") {
        self.nodeIndex = nodeIndex
        self.completedPrefix = ""
        self.committedLogFrequencySum = 0
        self.committedPartCount = 0
        self.spelledWord = spelledWord
        self.mount = nil
        self.graftLogFrequency = nil
    }

    /// The same landing one edge deeper, having spelled `char`.
    init(descendingTo nodeIndex: UInt32, spelling char: Character, from previous: Landing) {
        self.nodeIndex = nodeIndex
        self.completedPrefix = previous.completedPrefix
        self.committedLogFrequencySum = previous.committedLogFrequencySum
        self.committedPartCount = previous.committedPartCount
        self.spelledWord = previous.spelledWord + String(char)
        self.mount = previous.mount
        self.graftLogFrequency = previous.graftLogFrequency
    }

    /// The landing one edge deeper across `mount` — the edge from a stem into
    /// a shared suffix subtrie. Identical to an ordinary descent but for the
    /// breadcrumb: the mount and its price are committed here, because past
    /// this edge the nodes belong to every stem and name none.
    init(
        crossing mount: AutocompleteTrie.Mount,
        pricedAt logPrice: Double,
        spelling char: Character,
        from stem: Landing
    ) {
        self.nodeIndex = mount.graftRoot
        self.completedPrefix = stem.completedPrefix
        self.committedLogFrequencySum = stem.committedLogFrequencySum
        self.committedPartCount = stem.committedPartCount
        self.spelledWord = stem.spelledWord + String(char)
        self.mount = mount
        self.graftLogFrequency = logPrice
    }

    /// A landing carried forward from `other`'s re-entry state onto a new node —
    /// used when expanding a landing into its own word and completions.
    init(nodeIndex: UInt32, spelling spelledWord: String, carryingReentryStateOf other: Landing) {
        self.nodeIndex = nodeIndex
        self.completedPrefix = other.completedPrefix
        self.committedLogFrequencySum = other.committedLogFrequencySum
        self.committedPartCount = other.committedPartCount
        self.spelledWord = spelledWord
        self.mount = other.mount
        self.graftLogFrequency = other.graftLogFrequency
    }

    /// A COMPOUND landing: `committedWord` is appended to whatever `previous`
    /// had already committed, joined by `separator`, and the walk restarts at
    /// the root.
    ///
    /// Takes the PREVIOUS landing rather than assuming an empty one, which is
    /// what lets a compound be re-entered again: `time`, then `time that`, then
    /// `time that i` all take this same path.
    init(
        nodeIndex: UInt32,
        spelling spelledWord: String,
        extending previous: Landing,
        committedWord: String,
        separator: Character,
        committedWordLogFrequency: Double
    ) {
        self.nodeIndex = nodeIndex
        self.completedPrefix = previous.completedPrefix + committedWord + String(separator)
        self.committedLogFrequencySum = previous.committedLogFrequencySum
            + committedWordLogFrequency
        self.committedPartCount = previous.committedPartCount + 1
        self.spelledWord = spelledWord
        self.mount = nil
        self.graftLogFrequency = nil
    }
}

/// The cost of one derivation path through the corrective walk. Two separate
/// quantities are deliberately threaded together:
///  - `editCount` gates REACHABILITY: the raw number of penalized edits,
///    bounded by the length-scaled `editBudget(forWordLength:)`. Every edit
///    costs exactly one unit here, however heavy or cheap its weight.
///  - `weight` drives RANKING: the sum of the edits' per-rule weights,
///    subtracted from the log-frequency score.
/// Keeping them separate means a heavy rule cannot eat extra budget and a
/// cheap rule cannot buy extra reachability.
struct EditCost {
    /// Raw penalized-edit count, compared against the edit budget.
    let editCount: Int

    /// Sum of the weights of the edits taken, subtracted from the score.
    let weight: Double

    /// Whether any transition on this path corrected a SLIP — a rule or
    /// adjacency substitution, a deletion, a separator edit, a root re-entry.
    ///
    /// Separate from the two cost quantities because it answers a different
    /// question. Cost is how a candidate RANKS; this is whether the candidate
    /// spells what the user typed or something else. A graft counts against
    /// the budget like a slip, but it is a word-formation rule of the
    /// language, so a path that used only grafts still spells a correct word —
    /// which is what `LookupResult.isValidWord` reports.
    let correctedASlip: Bool

    /// How many word-formation steps entered an ending on a character the
    /// user typed.
    let typedEndingCount: Int

    /// The zero-edit starting cost (and the cost of penalty-free edits such
    /// as half-ligature completion, which add neither count nor weight).
    static let free = EditCost(editCount: 0, weight: 0, correctedASlip: false, typedEndingCount: 0)

    /// This cost plus one more penalized edit of the given weight, correcting
    /// a slip the user made.
    func addingEdit(weight editWeight: Double) -> EditCost {
        EditCost(editCount: editCount + 1, weight: weight + editWeight, correctedASlip: true,
                 typedEndingCount: typedEndingCount)
    }

    /// This cost plus what a `SpellingTrace` charged for one step: WEIGHT ONLY.
    ///
    /// A trace's price is how well a letter fits the input, not a slip
    /// repaired in typed text, so it spends none of the typed walk's edit
    /// budget and corrects no slip. Leaving `editCount` at zero is also the
    /// deliberate choice that lets every traced candidate take the context
    /// lift, which `rank` gives only at `editCount == 0`.
    func addingTraceWeight(_ traceWeight: Double) -> EditCost {
        EditCost(editCount: editCount, weight: weight + traceWeight, correctedASlip: correctedASlip,
                 typedEndingCount: typedEndingCount)
    }

    /// What a word completed below this path's landing costs.
    var completingTheLanding: EditCost {
        guard correctedASlip else { return self }
        return EditCost(editCount: editCount, weight: weight + AutocompleteTrie.correctedCompletionWeight,
                        correctedASlip: true, typedEndingCount: typedEndingCount)
    }

    /// This cost plus one WORD-FORMATION step — counted against the budget
    /// like an edit, but spelling a correct word rather than repairing a wrong
    /// one. It adds no weight: what a formed word costs is already in the
    /// frequency its mount is priced at.
    func addingWordFormation(onTypedCharacter: Bool) -> EditCost {
        EditCost(
            editCount: editCount + 1,
            weight: weight,
            correctedASlip: correctedASlip,
            typedEndingCount: typedEndingCount + (onTypedCharacter ? 1 : 0)
        )
    }

    /// Whether this derivation beats `other` for the same landing/word node.
    /// LOWER WEIGHT wins — weight is what the score subtracts — NOT fewer
    /// edits: a two-edit path of cheap rules legitimately beats a one-edit
    /// path of an expensive rule. Equal weights break toward fewer edits so
    /// the reported count is the tightest derivation.
    ///
    /// A remaining tie goes to the path whose endings the user typed, so the
    /// merge never keeps whichever equal derivation the walk reached first.
    /// `correctedASlip` needs no key: a slip-free path counts only the
    /// mount it crossed, if any, and a slip to the same landing crosses the
    /// same mount and counts the slip on top.
    func isBetter(than other: EditCost) -> Bool {
        if weight != other.weight { return weight < other.weight }
        if editCount != other.editCount { return editCount < other.editCount }
        return typedEndingCount > other.typedEndingCount
    }

    /// Min-merge: record this cost under `key`, unless a derivation at least
    /// as good is already recorded there.
    func recordAsBest<Key: Hashable>(in table: inout [Key: EditCost], at key: Key) {
        if let existing = table[key], !isBetter(than: existing) { return }
        table[key] = self
    }
}

extension AutocompleteTrie {

    /// Sum of every word's frequency — the corpus total the compound score
    /// normalizes against.
    ///
    /// Computed at BUILD time, not lazily: `lookUp(_:)` is otherwise a
    /// pure read of an immutable trie, and a lazy cache would make it mutate
    /// shared state on a path several callers hit concurrently.
    var totalWordFrequency: Int {
        guard let total = cachedTotalWordFrequency else {
            preconditionFailure("totalWordFrequency read before the trie finished building")
        }
        return total
    }

    /// Score for a compound of `partCount` words reached by root re-entry, on
    /// the same log-count scale as a single word's `log(f)` so the two compete
    /// head to head.
    ///
    /// Treats the words as INDEPENDENT and scores their joint probability. For
    /// n parts that is `Σ log(P(wᵢ)) = Σ log(fᵢ) − n·log(N)`, re-expressed on
    /// the log-COUNT scale by adding one `log(N)` back:
    ///
    ///     Σ log(fᵢ) − (n − 1)·log(N)
    ///
    /// The two-part case is exactly n = 2, `log(fa) + log(fb) − log(N)`. Every
    /// frequency is measured, so nothing is invented at any depth.
    ///
    /// THE NORMALIZATION IS LOAD-BEARING, not cosmetic, and it is what makes
    /// the generalisation safe. Each extra part multiplies in another
    /// probability — a number below 1 — so a longer split is penalised by the
    /// arithmetic itself rather than by a rule about how many parts are
    /// allowed. Dropping the term leaves a count raised to the n-th power,
    /// dimensionally wrong against a single count and unfixable by any weight:
    /// measured at n = 2, unnormalized scoring left ~27% of the commonest words
    /// outranked by a decomposition, against 0.1% here. `min` and the geometric
    /// mean were rejected for the same reason — scoring a compound by its rarer
    /// half systematically overrates compounds of common words (`in` + `to`
    /// beating `into`).
    ///
    /// Independence is a conservative simplification: real compounds are
    /// positively correlated, so this UNDER-rates genuine compounds, and
    /// increasingly so with depth.
    func composedLogFrequency(sumOfLogFrequencies: Double, partCount: Int) -> Double {
        precondition(partCount >= 2, "a compound has at least two parts")
        return sumOfLogFrequencies - Double(partCount - 1) * log(Double(totalWordFrequency))
    }

    // MARK: - Public API

    /// One walk over `typedWord`: the correct dictionary words reachable from
    /// it by applying substitution rules against real trie edges, AND whether
    /// `typedWord` is itself a word — see `LookupResult`.
    ///
    /// A substituted path that lands on a word yields it; ANY fully-consumed
    /// landing (a word or not) additionally yields the landing node's
    /// precomputed completions, each scored by its own frequency discounted
    /// per substitution used to reach the landing.
    ///
    /// When the final typed character is the first half of a ligature, the
    /// walk additionally lands past each ligature edge that character could
    /// become (half-ligature completion) — penalty-free and exempt from the
    /// substitution cap, since a half-typed ligature is an alternate spelling
    /// in progress, not an error.
    ///
    /// A typed EXTRA character (a stray finger) is corrected by DELETION: the
    /// walk consumes the character without advancing the trie. A deletion is a
    /// NORMAL error — it counts toward the edit budget and adds
    /// `deletionEditWeight`, which is deliberately the heaviest edit weight, so
    /// a correction that keeps all the user's keystrokes outranks one that
    /// throws one away.
    ///
    /// An OMITTED character is corrected by INSERTION. An omitted separator is
    /// deliberately the cheapest edit class. Note that gap does NOT decide how
    /// `dont` is read: a frequency-0 contraction floors to
    /// `unknownFrequencyFloor`, and the ~12-nat frequency gap to a common word
    /// dwarfs any weight difference here. Frequency governs the visible
    /// ranking; the weights only guarantee the insertion is reachable.
    ///
    /// Callable on any input, valid or not: returns the UNIFIED ranked pool —
    /// bare completions, free half-ligature completions and penalized
    /// corrections, all on one log-frequency scale. The typed word is never
    /// among them; reaching it is reported as `isValidWord` instead. Fewer
    /// results than `maxResults` means no further good candidates exist; the
    /// pool is never padded.
    ///
    /// - Parameters:
    ///   - typedWord: The word as typed.
    ///   - rules: Directed substitution rules to apply — the typed script's
    ///     table (`SpellingCorrectionRules.directedRules` for Shavian,
    ///     `LatinSpellingCorrectionRules.directedRules` for Latin). No
    ///     default: the walk is script-agnostic, so the caller must say which
    ///     script's slips it is correcting.
    ///   - adjacencyNeighbors: Per-layout keyboard-adjacency map (each typed
    ///     character to the character keys physically adjacent to it — the
    ///     Shavian layer's horizontal neighbors, or Latin's QWERTY surround).
    ///     A fat-finger neighbor is corrected as a NORMAL substitution — it
    ///     counts toward the edit budget and adds `adjacencyEditWeight`,
    ///     exactly like a phonetic rule. Defaults empty (tests may supply no
    ///     map), in which case the adjacency edit never fires.
    ///   - reachableLigatures: Per-layout map from each bare first component
    ///     to every ligature it can still become, chains flattened (𐑦 to 𐑾
    ///     and 𐑽). Passed per query, like `adjacencyNeighbors`, because the
    ///     layout can change under a trie that is kept. Empty for a layout or
    ///     script without ligatures. No default, unlike `adjacencyNeighbors`:
    ///     a caller that forgot it would lose half-ligature completion silently.
    ///   - maxResults: Cap on the number of corrections returned.
    ///   - contextMultiplier: Optional bigram context lift — word → ranking
    ///     multiplier (must be ≥ 1: boost-never-suppress). `log(multiplier)`
    ///     is added to each candidate's log-frequency score before ranking,
    ///     so a context-likely word can rise — including across the
    ///     `maxResults` truncation line — but never sink. nil (the default)
    ///     leaves scores untouched, identical to a build without the feature.
    ///   - preferring: Optional two-tier reordering applied to the ranked pool
    ///     BEFORE the `maxResults` cap: candidates satisfying the predicate keep
    ///     their relative order and all precede those that do not. Ordering
    ///     before truncation is essential — a preferred-but-rarer word (a
    ///     namer-dotted proper noun against its common homograph) sits far down
    ///     the frequency ranking and would be cut by the cap before any
    ///     reordering at the call site could promote it. nil (the default)
    ///     leaves the ranking untouched.
    public func lookUp(
        _ typedWord: String,
        rules: [SpellingCorrectionRule],
        lengthPenaltyExponent: Double = latinLengthPenaltyExponent,
        adjacencyNeighbors: [Character: Set<Character>] = [:],
        reachableLigatures: [Character: Set<Character>],
        maxResults: Int = defaultMaxCorrections,
        contextMultiplier: ((String) -> Double)? = nil,
        preferring isPreferred: ((String) -> Bool)? = nil,
        userWords: [UserWord] = []
    ) -> LookupResult {
        let walked = rankedCorrections(
            for: typedWord,
            rules: rules,
            lengthPenaltyExponent: lengthPenaltyExponent,
            adjacencyNeighbors: adjacencyNeighbors,
            reachableLigatures: reachableLigatures,
            contextMultiplier: contextMultiplier,
            userWords: userWords
        )
        let ranked: [SpellingCorrection]
        if let isPreferred {
            // `sorted(by:)` is not stable in the standard library, so the tiers
            // are partitioned explicitly to preserve the walk's ranking within
            // each.
            var preferred: [SpellingCorrection] = []
            var rest: [SpellingCorrection] = []
            for correction in walked.ranked {
                if isPreferred(correction.word) {
                    preferred.append(correction)
                } else {
                    rest.append(correction)
                }
            }
            ranked = preferred + rest
        } else {
            ranked = walked.ranked
        }
        // Fold to FIND, restore to ANSWER — the same contract the walk keeps,
        // applied here because this field is answered outside it.
        let foldedTypedWord = Self.foldingApostrophes(typedWord)
        let apostropheStyle = Self.apostropheStyle(of: typedWord)
        let rendered = { (word: String) in
            apostropheStyle.map { Self.renderingApostrophes(of: word, as: $0) } ?? word
        }
        let typedMatches = exactMatches(for: foldedTypedWord, userWords: userWords, rendering: rendered)
        let composed = typedMatches.isEmpty ? composedEntries(for: foldedTypedWord) : []
        let composedStem = composed.map(\.endingLength).min().map { endingLength in
            ComposedStem(
                endingLength: endingLength,
                exactMatches: exactMatches(for: String(foldedTypedWord.dropLast(endingLength)),
                                           userWords: userWords, rendering: rendered),
                composedWords: composed.filter { $0.endingLength == endingLength }.map { rendered($0.surface) }
            )
        }
        return LookupResult(
            corrections: Array(ranked.prefix(maxResults)),
            isValidWord: walked.isValidWord || typedMatches.contains(where: \.isUserWord),
            beginnings: walked.beginnings,
            exactMatches: typedMatches,
            composedStem: composedStem
        )
    }

    /// Whether `typedWord` is a correct spelling: the verdict
    /// `lookUp(typedWord, …).isValidWord` gives with the same `userWords`,
    /// whatever keyboard and ligatures that call is given and whatever rules,
    /// so long as none weighs less than nothing. Skips the search for
    /// corrections, so it costs a small fraction of a lookup.
    public func isValidWord(_ typedWord: String, userWords: [UserWord] = []) -> Bool {
        let foldedTypedWord = Self.foldingApostrophes(typedWord)
        return reachesWithoutASlip(foldedTypedWord)
            || exactMatches(for: foldedTypedWord, userWords: userWords, rendering: { $0 })
                .contains(where: \.isUserWord)
    }

    /// `rankedCorrections`' validity verdict from a walk that takes no edit.
    ///
    /// Only an edit corrects a slip, so a budget of none drops exactly the
    /// derivations that verdict ignores. Of what is left, only the word
    /// landings can spell the typed word: a baked completion lies below its
    /// landing and so spells more, and a half-ligature landing spells the
    /// ligature in place of the typed final letter.
    private func reachesWithoutASlip(_ foldedTypedWord: String) -> Bool {
        guard isBuilt, !foldedTypedWord.isEmpty else { return false }
        let wordLandings = landings(
            consuming: TypedCharacters(Array(foldedTypedWord), caseSwapped: caseSwapped),
            editBudget: 0,
            matcher: Self.noRules,
            adjacencyNeighbors: [:],
            reachableLigatures: [:]
        ).filter { landing, _ in nodes[Int(landing.nodeIndex)].isWord }
        return Self.someSlipFreeCandidate(in: wordLandings, spells: foldedTypedWord)
    }

    private static let noRules = SpellingRuleMatcher(rules: [])

    /// Whether `candidates` reach `typedWord` itself by a derivation that
    /// corrected no slip, which is the evidence that it is a word. Rule
    /// compositions can round-trip (collapsing 𐑩𐑩 → 𐑩 then expanding final
    /// 𐑯 → 𐑩𐑯 reproduces the input), and a repair that happens to spell the
    /// input back says nothing about whether the input is a word.
    private static func someSlipFreeCandidate(in candidates: [Landing: EditCost], spells typedWord: String) -> Bool {
        candidates.contains { candidate, cost in
            candidate.finalPartIsLongEnough && candidate.word == typedWord && !cost.correctedASlip
        }
    }

    /// The dictionary's spellings of `key`, then the user's own words it
    /// spells, each passed through `rendered`.
    private func exactMatches(
        for key: String,
        userWords: [UserWord],
        rendering rendered: (String) -> String
    ) -> [ExactMatch] {
        let stored = exactMatchEntries(for: key)
        let userOnly = Set(userWords.filter { $0.isSpelled(by: key) }.map(\.spelling))
            .subtracting(stored.map(\.word))
            .sorted()
            .map { StoredWord(word: $0, frequency: Self.userWordFrequency) }
        return (stored + userOnly).map { entry in
            ExactMatch(word: rendered(entry.word),
                       frequency: entry.frequency,
                       isUserWord: userWords.contains { $0.spelling == entry.word })
        }
    }

    /// Every word the walk reaches for `typedWord`, best first by
    /// `SpellingCorrection.ranksAhead`: `lookUp`'s pool, with the typed word
    /// itself among it, and with every stored word below a landing reached
    /// without an edit where `lookUp` takes only that node's baked
    /// completions. So 𐑐𐑰𐑑𐑩 lists all of 𐑐𐑰𐑑𐑼's subtree through its free
    /// half-ligature landing. For a caller listing words, not offering
    /// alternatives to them.
    public func listing(
        for typedWord: String,
        rules: [SpellingCorrectionRule],
        lengthPenaltyExponent: Double,
        reachableLigatures: [Character: Set<Character>]
    ) -> Listing {
        let walked = rankedCorrections(
            for: typedWord,
            rules: rules,
            lengthPenaltyExponent: lengthPenaltyExponent,
            adjacencyNeighbors: [:],
            reachableLigatures: reachableLigatures,
            reach: .listing
        )
        return Listing(words: walked.ranked, editFreePrefixes: walked.editFreePrefixes)
    }

    /// What `listing(for:)` answers.
    public struct Listing {
        /// Best first.
        public let words: [SpellingCorrection]
        /// The spellings the walk reached without an edit — the typed letters,
        /// past a leading marker, through a half-typed ligature — each of
        /// whose stored subtrees `words` lists whole. A caller holding words
        /// this trie does not store finds its own under the same prefixes.
        public let editFreePrefixes: [String]
    }

    /// What a walk offers below its landings.
    enum WalkReach {
        /// Alternatives to the typed word: each landing's baked completions,
        /// the typed word reported as valid rather than offered.
        case alternatives
        /// Everything stored below a landing reached without an edit, the
        /// typed word included.
        case listing
    }

    /// The typed walk behind `lookUp(_:)`, `listing(for:)` and the debug
    /// pre-truncation hook: walks `typedWord`, answers whether it is itself a
    /// word, and hands the candidates to
    /// `rank(_:userWordCompletions:lengthPenalty:contextMultiplier:)`. Returns
    /// the pool BEFORE the public `maxResults` cap; the public method truncates
    /// it, the debug hook reads it whole.
    private func rankedCorrections(
        for typedWord: String,
        rules: [SpellingCorrectionRule],
        lengthPenaltyExponent: Double,
        adjacencyNeighbors: [Character: Set<Character>],
        reachableLigatures: [Character: Set<Character>],
        contextMultiplier: ((String) -> Double)? = nil,
        userWords: [UserWord] = [],
        reach: WalkReach = .alternatives
    ) -> (ranked: [SpellingCorrection], isValidWord: Bool, beginnings: [String], editFreePrefixes: [String]) {
        guard isBuilt, !typedWord.isEmpty else {
            return (ranked: [], isValidWord: false, beginnings: [], editFreePrefixes: [])
        }

        // Fold apostrophe variants for MATCHING. The dictionaries spell
        // contractions with U+0027 while text from elsewhere usually carries
        // U+2019, so without this `don’t` reaches nothing.
        //
        // The style the user typed is kept, and every candidate is rendered
        // back into it at the end of this method — fold to FIND, restore to
        // ANSWER. Candidates come back spelled with the dictionary's U+0027,
        // and handing that to someone writing in smart quotes would swap a
        // character of their text to a style they are not using.
        //
        // The folded form is also what the typed word is set aside by, below,
        // so a curly-apostrophe input is recognised as ITSELF rather
        // than offered as a correction of itself.
        let typedApostropheStyle = Self.apostropheStyle(of: typedWord)
        let typedWord = Self.foldingApostrophes(typedWord)

        // Iterate by Character: Shavian letters are multi-byte scalars, so
        // byte- or scalar-offset arithmetic would misalign rule matching.
        let typedChars = Array(typedWord)

        // Penalized-edit budget for THIS word, scaled to its length and floored
        // at length − 1 so at least one typed character always survives (no
        // whole-word edit, no deletion down to the root).
        let editBudget = Self.editBudget(forWordLength: typedChars.count)

        // The rules go into a keyword-trie matcher once per call: one descent
        // per walk position yields exactly the rules whose source matches
        // there, O(match depth) instead of a scan over every rule. Built from the CALLER's rules, not a cached default, so injected rule
        // sets (tests pass custom `rules:`) are honored; the build cost is one
        // pass over the rule sources, negligible next to the walk itself.
        let matcher = SpellingRuleMatcher(rules: rules)

        let landings = landings(
            consuming: TypedCharacters(typedChars, caseSwapped: caseSwapped),
            editBudget: editBudget,
            matcher: matcher,
            adjacencyNeighbors: adjacencyNeighbors,
            reachableLigatures: reachableLigatures
        )

        var candidates = wordCandidates(reachedFrom: landings, reach: reach)
        // The typed word is never a correction of itself — but reaching it is
        // the evidence that it is a WORD, so it is reported rather than simply
        // dropped. A listing lists it like any other.
        let typedWordIsValid = Self.someSlipFreeCandidate(in: candidates, spells: typedWord)
        if reach == .alternatives {
            candidates = candidates.filter { candidate, _ in candidate.word != typedWord }
        }
        let editFreePrefixes = reach == .listing
            ? landings.filter { landing, cost in landing.mount == nil && cost.editCount == 0 }
                .map { landing, _ in landing.word }
            : []

        let beginnings = landings.compactMap { landing, cost in
            !cost.correctedASlip && leadsToWord(landing) ? landing.word : nil
        } + userWords.filter { $0.lookupKey.hasPrefix(typedWord) }.map { userWord in
            String(userWord.spelling.dropLast(userWord.lookupKey.count - typedWord.count))
        }

        let ranked = rank(
            candidates,
            userWordCompletions: userWords
                .filter { userWord in
                    userWord.lookupKey.count > typedChars.count && userWord.lookupKey.hasPrefix(typedWord)
                }
                .map { userWord in (userWord, EditCost.free) },
            // Separators do not count as extra word length. `lengthPenalty`
            // exists to stop a long completion running away with the ranking —
            // it charges for how much WORD the candidate added. A synthesized
            // space, or an inserted hyphen or apostrophe, is not word: its
            // price was already decided by the edit that introduced it
            // (`separatorInsertionEditWeight` / `rootReentryEditWeight`), and
            // charging again here would double-price the same character.
            //
            // This also removes an asymmetry against splitting. The penalty is
            // floored at zero, so a DELETION candidate — shorter than what was
            // typed — pays nothing, while a split pays for the separator it
            // adds. That put a thumb on the scale for the transition that
            // throws a keystroke away over the one that keeps every character
            // the user typed.
            lengthPenalty: { word in
                Self.completionLengthPenalty(of: word, typedCharacterCount: typedChars.count,
                                             exponent: lengthPenaltyExponent)
            },
            contextMultiplier: contextMultiplier
        )
        // Restore the user's apostrophe style. Ranking is unaffected — the
        // substitution is one character for another, so scores and order are
        // already settled by the time this runs.
        guard let style = typedApostropheStyle else {
            return (ranked: ranked, isValidWord: typedWordIsValid, beginnings: beginnings, editFreePrefixes: editFreePrefixes)
        }
        return (
            ranked: ranked.map { correction in
                SpellingCorrection(
                    word: Self.renderingApostrophes(of: correction.word, as: style),
                    substitutionCount: correction.substitutionCount,
                    typedEndingCount: correction.typedEndingCount,
                    score: correction.score
                )
            },
            isValidWord: typedWordIsValid,
            beginnings: beginnings,
            editFreePrefixes: editFreePrefixes
        )
    }

    /// Every landing that consumes the whole typed word, keyed to its best
    /// derivation.
    ///
    /// The walk starts from the root AND — for free — from the dot-prefix-skip
    /// nodes, so a DOTLESS typed word can correct into an entry stored WITH its
    /// leading marker (`·` for a proper noun, `⸰⁠` for an acronym). The skip is
    /// no slip of the user's, so it adds neither edit count nor weight and
    /// leaves the full edit budget to the first real character on.
    ///
    /// Landings are any valid trie node, words AND incomplete prefixes.
    /// "Best" is the LOWEST ACCUMULATED WEIGHT (see `EditCost.isBetter(than:)`),
    /// not the fewest edits: with per-rule weights a two-edit path of cheap
    /// rules can outscore a one-edit path of an expensive rule, and the
    /// min-merge must keep the derivation the score will favour.
    private func landings(
        consuming typedCharacters: TypedCharacters,
        editBudget: Int,
        matcher: SpellingRuleMatcher,
        adjacencyNeighbors: [Character: Set<Character>],
        reachableLigatures: [Character: Set<Character>]
    ) -> [Landing: EditCost] {
        var landings: [Landing: EditCost] = [:]
        for seed in descentStarts() {
            walkCorrections(
                typedChars: typedCharacters,
                position: 0,
                landing: Landing(nodeIndex: seed.index, spelling: seed.spelled),
                cost: .free,
                editBudget: editBudget,
                matcher: matcher,
                adjacencyNeighbors: adjacencyNeighbors,
                reachableLigatures: reachableLigatures,
                landings: &landings
            )
        }
        return landings
    }

    /// False on a path that only another dialect's words take, whose nodes stay
    /// in the loaded trie. A mount is only crossed if this dialect prices it.
    private func leadsToWord(_ landing: Landing) -> Bool {
        landing.mount != nil || nodes[Int(landing.nodeIndex)].isWord || !bakedCompletions(of: landing.nodeIndex).isEmpty
    }

    // MARK: - Scoring

    /// Every word a walk's landings reach, keyed by the same `Landing` shape as
    /// the walk, so a compound keeps its committed first word all the way to
    /// scoring: the word node alone could not distinguish `blue-green` from a
    /// bare `green`.
    ///
    /// A landing that is a word is a candidate itself, and every landing
    /// contributes its precomputed completion list (descendant word nodes,
    /// best-first, capped at build time — no fresh subtree descent, except
    /// that a listing descends the whole lexical subtree of an edit-free
    /// landing). Each candidate keeps the lowest-weight derivation over both
    /// sources: for a given frequency, less accumulated weight means a higher
    /// score.
    func wordCandidates(reachedFrom landings: [Landing: EditCost], reach: WalkReach) -> [Landing: EditCost] {
        var wordCandidates: [Landing: EditCost] = [:]
        for (landing, cost) in landings {
            if nodes[Int(landing.nodeIndex)].isWord {
                cost.recordAsBest(in: &wordCandidates, at: landing)
            }
            // A landing inside a graft contributes itself and nothing more. Its
            // node bakes no completions — the build stops backpropagating at
            // every mount, because a shared suffix node has no spelling of its
            // own to bake — and `surface(of:below:)` cannot reach one from
            // here, so a stray completion would trap rather than mislead.
            guard landing.mount == nil else { continue }
            let listsWholeSubtree = reach == .listing && cost.editCount == 0
            let completionIndices = listsWholeSubtree
                ? ArraySlice(nodesReachable(from: [landing.nodeIndex], crossingMounts: false)
                    .filter { $0 != landing.nodeIndex && nodes[Int($0)].isWord })
                : bakedCompletions(of: landing.nodeIndex)
            for completionIndex in completionIndices {
                let spelled = surface(of: completionIndex,
                                      below: landing.nodeIndex,
                                      spelling: landing.spelledWord)
                cost.completingTheLanding.recordAsBest(
                    in: &wordCandidates,
                    at: Landing(nodeIndex: completionIndex,
                                spelling: spelled,
                                carryingReentryStateOf: landing)
                )
            }
        }
        return wordCandidates
    }

    /// The scoring half of the correction walk, for any walk that reaches
    /// candidates: scores each one in log-frequency space,
    ///
    ///     score = logFrequency − editWeightSum − lengthPenalty(word)
    ///
    /// keeps each spelling at its best score, and orders the pool best-first.
    ///
    /// What only the walk's INPUT knows is the caller's to supply: which of
    /// the user's own words it reaches and at what cost, and how far a
    /// candidate's length overshoots it.
    func rank(
        _ candidates: [Landing: EditCost],
        userWordCompletions: [(userWord: UserWord, cost: EditCost)],
        lengthPenalty: (String) -> Double,
        contextMultiplier: ((String) -> Double)?
    ) -> [SpellingCorrection] {
        // Dedup by SPELLING at the HIGHEST SCORE any transition reached it
        // with — not fewest edits, not cheapest weight. Load-bearing: a
        // spelling reachable both as a frequency-0 dictionary entry and as a
        // composition of two attested words must keep the composition. `alot`
        // reaches the entry `a lot` (floored, 0.343) and the composition `a` +
        // `lot` (4.641); preferring the cheaper derivation would keep the
        // floored one.
        var bestByWord: [String: SpellingCorrection] = [:]
        func keepBest(_ correction: SpellingCorrection) {
            if let existing = bestByWord[correction.word],
               !SpellingCorrection.ranksAhead(correction, existing) { return }
            bestByWord[correction.word] = correction
        }
        for (candidate, cost) in candidates where candidate.finalPartIsLongEnough {
            var score = logFrequency(of: candidate) - cost.weight - lengthPenalty(candidate.word)
            // Bigram context lift, in the same log-frequency space as the
            // rest of the score: log(multiplier) ≥ 0, so a context-likely
            // candidate rises and nothing is ever suppressed.
            //
            // COMPLETIONS ONLY — the study's `_walk_completions_only`
            // (arm_sweep.py): a completion (`cost.editCount == 0` — reached
            // by pure prefix descent or a penalty-free half-ligature/dot-skip
            // landing, which add neither count nor weight, or by a trace —
            // see `EditCost.addingTraceWeight`) is lifted; a
            // penalized rule-correction (`editCount > 0`) keeps ×1. Corrections
            // compete for the auto-applied k≥1 slot, so lifting a
            // context-frequent but WRONG correction is an unmeasured
            // auto-apply safety surface — and the shipped keystroke-savings
            // numbers were measured with corrections UNlifted.
            if let contextMultiplier = contextMultiplier, cost.editCount == 0 {
                score += log(contextMultiplier(candidate.word))
            }
            keepBest(SpellingCorrection(
                word: candidate.word, substitutionCount: cost.editCount,
                typedEndingCount: cost.typedEndingCount, score: score
            ))
        }
        for (userWord, cost) in userWordCompletions {
            keepBest(SpellingCorrection(
                word: userWord.spelling,
                substitutionCount: cost.editCount,
                typedEndingCount: cost.typedEndingCount,
                score: Self.logFrequency(Self.userWordFrequency) - cost.weight - lengthPenalty(userWord.lookupKey)
            ))
        }
        return bestByWord.values.sorted(by: SpellingCorrection.ranksAhead)
    }

    /// A candidate's log frequency, on the one scale every candidate competes
    /// on. A COMPOUND (root re-entry) is scored by the joint probability of its
    /// parts — see `composedLogFrequency`.
    private func logFrequency(of candidate: Landing) -> Double {
        let finalWordLogFrequency = wordLogFrequency(at: candidate)
        guard candidate.committedPartCount > 0 else { return finalWordLogFrequency }
        return composedLogFrequency(
            sumOfLogFrequencies: candidate.committedLogFrequencySum + finalWordLogFrequency,
            partCount: candidate.committedPartCount + 1
        )
    }

    // MARK: - Lockstep walk

    /// The log frequency of the word `landing` ends on. A COMPOSED surface is
    /// priced by the mount the descent crossed: it was never counted itself,
    /// and the node it finished at is shared by every stem mounting the same
    /// ending.
    private func wordLogFrequency(at landing: Landing) -> Double {
        landing.graftLogFrequency ?? logFrequency(ofStoredWordAt: landing.nodeIndex)
    }

    /// `landing` moved one edge to `child`, spelling that edge's character.
    /// Never across a mount: a step that may meet one goes through
    /// `crossing(to:from:at:onTypedCharacter:)`.
    private func descended(to child: UInt32, from landing: Landing) -> Landing {
        guard let char = nodes[Int(child)].char else {
            return Landing(nodeIndex: child,
                           spelling: landing.spelledWord,
                           carryingReentryStateOf: landing)
        }
        return Landing(descendingTo: child, spelling: char, from: landing)
    }

    /// `landing` crossing one MOUNT edge into a shared suffix subtrie — or nil
    /// when `child` is not a mount this dialect prices.
    ///
    /// The price is what licenses the crossing, not whether the node it leaves
    /// from is a word: `acidities` mounts off `acidit`, and `booties` off
    /// `boot`, which IS a word but the wrong one to price `booties` by.
    ///
    /// Past this edge the nodes are common property: every licensed stem
    /// arrives at them and none of them names a stem. The returned landing is
    /// the only thing that knows which mount this descent came through, which
    /// is precisely why the price is committed HERE rather than read off a
    /// node later.
    ///
    /// One mount per word needs no test of its own. A subtrie spells one ending
    /// and mounts nothing itself, so there is no second mount edge to find once
    /// the walk is inside one — `refuse_mounts_inside_a_subtrie` in the build
    /// tool is what holds that.
    private func graftEntry(to child: UInt32, from landing: Landing) -> Landing? {
        let mount = Mount(stem: landing.nodeIndex, graftRoot: child)
        guard graftRootIndices.contains(child),
              let price = logPrice(of: mount),
              let char = nodes[Int(child)].char
        else { return nil }
        return Landing(crossing: mount,
                       pricedAt: price,
                       spelling: char,
                       from: landing)
    }

    /// `landing` one edge deeper at `child`, and what that edge costs on top of
    /// `cost` — or nil for a mount this dialect does not price. A mount edge
    /// leaves the lexicon: it costs a word-formation step and commits the
    /// mount, so every transition crosses one this way. `onTypedCharacter`
    /// says whether `child` spells a character the user typed, which is what
    /// makes the ending theirs rather than the correction's.
    private func crossing(to child: UInt32, from landing: Landing, at cost: EditCost,
                          onTypedCharacter: Bool)
        -> (landing: Landing, cost: EditCost)? {
        guard let entered = entering(child, from: landing) else { return nil }
        guard graftRootIndices.contains(child) else { return (entered, cost) }
        return (entered, cost.addingWordFormation(onTypedCharacter: onTypedCharacter))
    }

    /// `landing` one edge deeper at `child`, committing the mount if the edge
    /// is one — or nil for a mount this dialect does not price.
    func entering(_ child: UInt32, from landing: Landing) -> Landing? {
        guard graftRootIndices.contains(child) else { return descended(to: child, from: landing) }
        return graftEntry(to: child, from: landing)
    }

    /// What inserting `child` costs. A separator inside a word is a skipped
    /// punctuation key; one that opens a mounted ending changes the word's
    /// grammar, and is priced like any other omitted letter. At the separator
    /// price `familys` corrects to `family's` rather than `families`; measured,
    /// the ending must cost at least ~1.7.
    private func insertionEditWeight(inserting child: UInt32) -> Double {
        guard Self.insertableSeparatorCodes.contains(nodes[Int(child)].code),
              !graftRootIndices.contains(child)
        else { return Self.letterInsertionEditWeight }
        return Self.separatorInsertionEditWeight
    }

    private static let insertableSeparatorCodes = insertableSeparators.map { TrieAlphabet.code(of: $0)! }

    private static let namerDotCode = TrieAlphabet.code(of: Character(ShavianCharacters.namerDot))!

    /// The typed word as the walk reads it, each Character's code and its case
    /// swap's encoded once per lookup rather than at every state.
    struct TypedCharacters {
        let characters: [Character]
        /// nil where no edge can match.
        let codes: [UInt8?]
        /// nil where the Character has no other case, or no edge can match it.
        let caseSwapCodes: [UInt8?]

        init(_ characters: [Character], caseSwapped: (Character) -> Character) {
            self.characters = characters
            codes = characters.map(TrieAlphabet.code(of:))
            caseSwapCodes = characters.map { character in
                let swapped = caseSwapped(character)
                return swapped == character ? nil : TrieAlphabet.code(of: swapped)
            }
        }

        var count: Int { characters.count }

        subscript(position: Int) -> Character { characters[position] }
    }

    /// Recursive descent over (typed position, trie node, edit cost) states.
    /// Every recursive call advances `position` by at least one — the
    /// deletion transition advances the input without advancing the trie
    /// node, but that still makes progress — so the walk always terminates.
    /// `cost` threads BOTH accounting quantities: the raw edit count (gates
    /// the budget) and the accumulated edit weight (feeds the score).
    private func walkCorrections(
        typedChars: TypedCharacters,
        position: Int,
        landing: Landing,
        cost: EditCost,
        editBudget: Int,
        matcher: SpellingRuleMatcher,
        adjacencyNeighbors: [Character: Set<Character>],
        reachableLigatures: [Character: Set<Character>],
        landings: inout [Landing: EditCost]
    ) {
        guard cost.weight.isFinite else { return }

        // Where the walk currently is in the trie. `landing` additionally
        // carries any first word already committed by a root re-entry, so every
        // recorded landing keeps the state needed to reconstruct a compound.
        let nodeIndex = landing.nodeIndex
        // (h) Inflection graft, input EXHAUSTED: the stem is typed and its
        // inflections are what autocomplete should offer next (`dog` -> `dogs`,
        // `dog's`). They are real mounted edges, but nothing else reaches them
        // here — the baked completions deliberately stop at every mount, since
        // a suffix node is shared and has no spelling of its own to bake.
        //
        // The input-REMAINING direction needs no code of its own: `dog'` and
        // `dog's` descend the mount through (a) like any other edge, which is
        // also what keeps the graft prefix-only — an ending must continue what
        // was typed, never replace it.
        if position == typedChars.count {
            expandInflections(of: landing, cost: cost.completingTheLanding, landings: &landings)
        }

        // Whole typed word consumed: record the landing. Under the unified
        // ranking design this includes the 0-substitution landing — the bare
        // typed prefix's own node — so its precomputed completions enter the
        // ranked pool at zero penalty (pure log-frequency), competing head to
        // head with penalized rule-corrections and free ligature completions.
        // The typed word ITSELF is still set aside downstream, in
        // `rankedCorrections(for:...)`, so a 0-sub
        // word landing contributes its longer completions but never the
        // literal typed word. A word or not — the caller expands prefix
        // landings into completions.
        if position == typedChars.count {
            cost.recordAsBest(in: &landings, at: landing)
            return
        }

        // (a) Exact match: follow the typed character's edge if the trie has
        // it. Matched case-INSENSITIVELY (both-case children) so a typed "i"
        // reaches canonical "I" and vice versa — the only change to the walk;
        // the phonetic/adjacency/deletion edit logic below is untouched. For
        // caseless Shavian this returns at most one child, identical to the old
        // single-edge follow. A prefix that branches into both cases descends
        // both, and downstream dedup by landing/word node collapses any overlap.
        let typedCode = typedChars.codes[position]
        let typedCaseSwapCode = typedChars.caseSwapCodes[position]
        let typedCharChildren = childIndices(of: nodeIndex, matchingCode: typedCode, orItsCaseSwap: typedCaseSwapCode)
        for child in typedCharChildren {
            guard let step = crossing(to: child, from: landing, at: cost, onTypedCharacter: true)
            else { continue }
            walkCorrections(
                typedChars: typedChars,
                position: position + 1,
                landing: step.landing,
                cost: step.cost,
                editBudget: editBudget,
                matcher: matcher,
                adjacencyNeighbors: adjacencyNeighbors,
                reachableLigatures: reachableLigatures,
                landings: &landings
            )
        }

        // (b) Half-ligature completion, word-final only. Ligatures form as the
        // user types (𐑩 then 𐑮 becomes 𐑼) and the dictionary stores the FORMED
        // ligature, so a word ending in a bare first half diverges from every
        // ligature-spelled path. `reachableLigatures` is a transitive closure,
        // so chains (𐑦 -> 𐑾 -> 𐑽) are already flattened.
        //
        // An alternate spelling in progress, not an error: zero weight, zero
        // count, and it sits ABOVE the budget guard so it composes with a full
        // complement of real substitutions earlier in the word.
        if position == typedChars.count - 1,
           let ligatures = reachableLigatures[typedChars[position]] {
            for ligature in ligatures {
                guard let ligatureNode = childIndex(of: nodeIndex, matching: ligature),
                      let step = crossing(to: ligatureNode, from: landing, at: cost,
                                          onTypedCharacter: true)
                else { continue }
                step.cost.recordAsBest(in: &landings, at: step.landing)
            }
        }

        // (c)–(g) Penalized edits, bounded by the per-word edit budget. The
        // guard is on the raw edit COUNT only: a rule's weight never changes
        // how many edits a path may take, only how the result ranks.
        guard cost.editCount < editBudget else { return }

        // Literal rule substitutions. One keyword-trie descent yields exactly
        // the rules whose source matches the typed text at this position (a
        // non-empty source always strictly advances the typed position, so the
        // walk cannot recurse forever on one state — the matcher rejects empty
        // sources at build time). Everything downstream of "does the source
        // match here" is unchanged: the position constraint, the trie descent
        // along the replacement (the pruning step), and the recursion.
        for match in matcher.matches(in: typedChars.characters, at: position) {
            guard satisfiesPosition(
                      match.rule.position,
                      start: position,
                      sourceLength: match.sourceLength,
                      typedLength: typedChars.count
                  ),
                  let step = crossing(along: match.rule.replacement, from: landing,
                                      at: cost.addingEdit(weight: match.rule.weight))
            else { continue }
            walkCorrections(
                typedChars: typedChars,
                position: position + match.sourceLength,
                landing: step.landing,
                cost: step.cost,
                editBudget: editBudget,
                matcher: matcher,
                adjacencyNeighbors: adjacencyNeighbors,
                reachableLigatures: reachableLigatures,
                landings: &landings
            )
        }

        // (d) Keyboard-adjacency (fat-finger) substitution. If the typed
        // character sits next to the intended key, the user may have hit the
        // wrong one. For each keyboard neighbor of the typed character that
        // the trie actually has an edge for, descend it as a single-character
        // substitution. This is a NORMAL error, not an alternate spelling, so
        // it goes through the same accounting as a rule substitution: it sits
        // under the same cap guard above, counts one edit, and adds its own
        // `adjacencyEditWeight` (adjacency is not a rule, so it has its own
        // constant). An empty map (tests) makes this a no-op. Composed
        // paths dedup by landing/word node downstream, so a pair that is both
        // a phonetic rule and a neighbor is never double-counted.
        for neighbor in adjacencyNeighbors[typedChars[position]] ?? [] {
            guard let child = childIndex(of: nodeIndex, matching: neighbor),
                  let step = crossing(to: child, from: landing,
                                      at: cost.addingEdit(weight: Self.weight(Self.adjacencyEditWeight,
                                                                              spending: typedChars[position])),
                                      onTypedCharacter: false)
            else { continue }
            walkCorrections(
                typedChars: typedChars,
                position: position + 1,
                landing: step.landing,
                cost: step.cost,
                editBudget: editBudget,
                matcher: matcher,
                adjacencyNeighbors: adjacencyNeighbors,
                reachableLigatures: reachableLigatures,
                landings: &landings
            )
        }

        // (d2) Transposition: the next two typed characters, matched in the
        // opposite order. One edit consuming both — as two substitutions it
        // would pay twice for one slip of the hand.
        if position + 1 < typedChars.count, typedChars[position] != typedChars[position + 1] {
            let transposed = cost.addingEdit(weight: Self.transpositionEditWeight)
            for first in childIndices(of: nodeIndex, matchingCode: typedChars.codes[position + 1],
                                      orItsCaseSwap: typedChars.caseSwapCodes[position + 1]) {
                guard let firstStep = crossing(to: first, from: landing, at: transposed,
                                               onTypedCharacter: true) else { continue }
                for second in childIndices(of: first, matchingCode: typedCode, orItsCaseSwap: typedCaseSwapCode) {
                    guard let step = crossing(to: second, from: firstStep.landing, at: firstStep.cost,
                                              onTypedCharacter: true)
                    else { continue }
                    walkCorrections(
                        typedChars: typedChars,
                        position: position + 2,
                        landing: step.landing,
                        cost: step.cost,
                        editBudget: editBudget,
                        matcher: matcher,
                        adjacencyNeighbors: adjacencyNeighbors,
                        reachableLigatures: reachableLigatures,
                        landings: &landings
                    )
                }
            }
        }

        // (e) Deletion: consume one typed character WITHOUT advancing the trie
        // — the skip-input transition of a Levenshtein automaton over the trie.
        // Termination is unaffected: `position` still advances.
        walkCorrections(
            typedChars: typedChars,
            position: position + 1,
            landing: landing,
            cost: cost.addingEdit(weight: Self.weight(Self.deletionEditWeight, spending: typedChars[position])),
            editBudget: editBudget,
            matcher: matcher,
            adjacencyNeighbors: adjacencyNeighbors,
            reachableLigatures: reachableLigatures,
            landings: &landings
        )

        // (f) Insertion: the user omitted a character. Descend any child edge,
        // then require the typed character to match an edge BEYOND it — the
        // insertion must pay for itself by unblocking a real match.
        //
        // That pairing is what makes it safe. The two steps are ONE atomic
        // transition: the trie advances two edges while `position` advances one,
        // so termination holds, every edit still consumes a typed character, and
        // the trie cannot outrun the input past the edit budget's floor.
        //
        // Skipped, because a cheaper derivation reaches the same landing: the
        // typed character itself (match it first, insert after or complete),
        // and the namer dot at the root (the walk is already seeded past it).
        //
        // Runs for every child of every state the walk visits, so nothing is
        // built for a child until its paired match is found.
        for inserted in children(of: nodeIndex) where !typedCharChildren.contains(inserted) {
            guard !(nodeIndex == rootIndex && nodes[Int(inserted)].code == Self.namerDotCode) else { continue }
            let pairedChildren = children(of: inserted).filter { child in
                let childCode = nodes[Int(child)].code
                return childCode == typedCode || childCode == typedCaseSwapCode
            }
            guard !pairedChildren.isEmpty else { continue }
            guard let insertion = crossing(
                to: inserted,
                from: landing,
                at: cost.addingEdit(weight: insertionEditWeight(inserting: inserted)),
                onTypedCharacter: false
            ) else { continue }
            for child in pairedChildren {
                guard let step = crossing(to: child, from: insertion.landing, at: insertion.cost,
                                          onTypedCharacter: true)
                else { continue }
                walkCorrections(
                    typedChars: typedChars,
                    position: position + 1,
                    landing: step.landing,
                    cost: step.cost,
                    editBudget: editBudget,
                    matcher: matcher,
                    adjacencyNeighbors: adjacencyNeighbors,
                    reachableLigatures: reachableLigatures,
                    landings: &landings
                )
            }
        }

        // (f2) Separator removal — (f)'s dual. The user TYPED a separator the
        // dictionary does not spell (`e-mail` where the entry is `email`), so
        // consume it and leave the trie node where it is. Restricted to
        // `removableSeparators` (the hyphen), and priced at the same
        // `separatorInsertionEditWeight`: a stray separator and an omitted one
        // are the same class of slip.
        //
        // Structurally this is (e)'s deletion restricted by character, not a new
        // kind of transition, so it inherits (e)'s termination argument
        // unchanged: `position` advances while the node does not, and the edit
        // budget bounds how many such steps a path may take. It is NOT folded
        // into (e) because it must be priced separately — at (e)'s 8.0 a hyphen
        // removal would lose to almost everything, which is the behaviour this
        // patch exists to change.
        if Self.removableSeparators.contains(typedChars[position]) {
            walkCorrections(
                typedChars: typedChars,
                position: position + 1,
                landing: landing,
                cost: cost.addingEdit(weight: Self.separatorInsertionEditWeight),
                editBudget: editBudget,
                matcher: matcher,
                adjacencyNeighbors: adjacencyNeighbors,
                reachableLigatures: reachableLigatures,
                landings: &landings
            )
        }

        // (g) Root re-entry: commit the completed word, synthesize a space, and
        // restart at the root to read the rest of the input as a second word.
        // Reaches compounds whose joined form is in no single trie key, so (f)
        // has no separator edge to descend (`bluegreen` -> `blue green`).
        //
        // RECURSES: a compound can itself be re-entered, so `timethati` reaches
        // `time that i` by splitting twice. The walk was previously bounded to
        // ONE re-entry on the grounds that a third part "would open an
        // unbounded n-way split"; both halves of that are false. The split is
        // bounded by the input — every re-entry consumes at least one typed
        // character — and measured, a re-entry costs about what one ordinary
        // edge descent costs, because it descends only the root children
        // MATCHING THE TYPED CHARACTER rather than fanning out over the root.
        //
        // What limits depth is the SCORE, not a rule: each part multiplies in
        // another probability below 1, and the candidate lengthens against a
        // superlinear length penalty. `rootReentryMaximumParts` is a runaway
        // guard sitting far above anything real input reaches.
        //
        // Guards, each load-bearing:
        //  - ONLY FROM A WORD END, or the composed frequency belongs to no word.
        //  - BOTH SIDES clear `rootReentryMinimumPartLength`.
        //  - At most `rootReentryMaximumParts` parts in total.
        //
        // The committed side is measured on the WORD, not on `position`: the
        // two differ whenever edits intervene, and it is the word that gets
        // spelled into the compound.
        guard nodes[Int(nodeIndex)].isWord,
              landing.committedPartCount + 1 < Self.rootReentryMaximumParts,
              typedChars.count - position >= Self.rootReentryMinimumPartLength
        else { return }

        // If the user typed the separator themselves, this is not an
        // omitted-separator correction — (a) already walks it.
        guard typedChars[position] != Self.rootReentrySeparator else { return }

        // Only the newest part: the accumulated prefix is carried separately.
        let committedWord = landing.spelledWord
        guard committedWord.count >= Self.rootReentryMinimumPartLength else { return }
        let committedWordLogFrequency = wordLogFrequency(at: landing)
        for child in childIndices(of: rootIndex, matchingCode: typedCode, orItsCaseSwap: typedCaseSwapCode) {
            walkCorrections(
                typedChars: typedChars,
                position: position + 1,
                landing: Landing(
                    nodeIndex: child,
                    spelling: nodes[Int(child)].char.map(String.init) ?? "",
                    extending: landing,
                    committedWord: committedWord,
                    separator: Self.rootReentrySeparator,
                    committedWordLogFrequency: committedWordLogFrequency
                ),
                cost: cost.addingEdit(weight: Self.rootReentryEditWeight),
                editBudget: editBudget,
                matcher: matcher,
                adjacencyNeighbors: adjacencyNeighbors,
                reachableLigatures: reachableLigatures,
                landings: &landings
            )
        }
    }

    /// Record every inflection the stem at `landing` mounts, as a landing on
    /// the node where that ending finishes.
    ///
    /// The completion direction of the graft. A mounted subtrie is reached
    /// through `graftEntry(to:from:)` and then descended to its ends, so the
    /// endings offered are exactly the ones the BUILD licensed for this stem —
    /// the part of speech, the phonological environment and readlex's attested
    /// irregulars all decided there, off data the walk does not carry.
    ///
    /// Only a node an ending FINISHES at is recorded, which is the same thing
    /// `isWord` says everywhere else, said about the surfaces the dictionary
    /// does not store. And every landing is `addingWordFormation`, so a path
    /// built of grafts alone has corrected no slip — which is what makes a
    /// correctly typed `dog's` report as a valid spelling rather than a
    /// mistake to be quoted.
    private func expandInflections(
        of landing: Landing,
        cost: EditCost,
        landings: inout [Landing: EditCost]
    ) {
        for child in children(of: landing.nodeIndex) {
            guard let graft = graftEntry(to: child, from: landing) else { continue }
            recordEndings(below: graft,
                          cost: cost.addingWordFormation(onTypedCharacter: false),
                          landings: &landings)
        }
    }

    /// Record `landing` if an ending finishes there, then every ending
    /// finishing below it. The subtries are a handful of nodes deep, so this
    /// enumerates an ending set, not a subtree of words.
    private func recordEndings(
        below landing: Landing,
        cost: EditCost,
        landings: inout [Landing: EditCost]
    ) {
        if nodes[Int(landing.nodeIndex)].isWord {
            cost.recordAsBest(in: &landings, at: landing)
        }
        for child in children(of: landing.nodeIndex) {
            recordEndings(below: descended(to: child, from: landing),
                          cost: cost,
                          landings: &landings)
        }
    }

    /// Whether a rule's position constraint holds for a source match starting
    /// at `start`. Constraints are relative to the WHOLE typed word, never to
    /// recursion depth.
    private func satisfiesPosition(
        _ rulePosition: SpellingRulePosition,
        start: Int,
        sourceLength: Int,
        typedLength: Int
    ) -> Bool {
        switch rulePosition {
        case .any: return true
        case .initial: return start == 0
        case .final: return start + sourceLength == typedLength
        }
    }

    /// `landing` carried along every character of `replacement`, or nil if
    /// any edge is missing or is a mount this dialect does not price — the
    /// pruning step: no dictionary word continues this way, so the branch (and
    /// everything built on it) dies here. An ending the replacement opens
    /// counts as supplied, not typed, even where the rule reuses a typed
    /// letter (`se` → `es`).
    private func crossing(along replacement: String, from landing: Landing, at cost: EditCost)
        -> (landing: Landing, cost: EditCost)? {
        var step = (landing: landing, cost: cost)
        for char in replacement {
            guard let child = childIndex(of: step.landing.nodeIndex, matching: char),
                  let next = crossing(to: child, from: step.landing, at: step.cost,
                                      onTypedCharacter: false)
            else { return nil }
            step = next
        }
        return step
    }
}

// MARK: - Test Support

#if DEBUG
extension AutocompleteTrie {
    /// NOT SUPPORTED API — A TEST HOOK. Public only so the host app's test
    /// target can reach it across the module boundary; `#if DEBUG` keeps it out
    /// of release builds entirely. Nothing outside a test should call it, and
    /// it may change or vanish without notice.
    ///
    /// Test-only pre-truncation view of `lookUp(_:)` — the FULL ranked
    /// correction-walk pool (each `SpellingCorrection` carries its word, score,
    /// and substitutionCount) BEFORE the public `maxResults` cap. Shares one
    /// walk/score/rank implementation with the public method (no re-implemented
    /// ranking), so a context lift replayed over this pool sees exactly the
    /// candidates the shipped engine could surface, including those the public
    /// cap hides — the property the Phase-0 deep-promotion certification rests
    /// on.
    func preTruncationCorrections(
        for typedWord: String,
        rules: [SpellingCorrectionRule],
        lengthPenaltyExponent: Double = latinLengthPenaltyExponent,
        adjacencyNeighbors: [Character: Set<Character>] = [:],
        reachableLigatures: [Character: Set<Character>]
    ) -> [SpellingCorrection] {
        rankedCorrections(
            for: typedWord,
            rules: rules,
            lengthPenaltyExponent: lengthPenaltyExponent,
            adjacencyNeighbors: adjacencyNeighbors,
            reachableLigatures: reachableLigatures
        ).ranked
    }
}
#endif
