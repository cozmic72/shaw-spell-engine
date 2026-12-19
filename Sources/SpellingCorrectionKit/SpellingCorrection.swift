//
//  SpellingCorrection.swift
//  Shaw Keys Core
//
//  EVERY TUNABLE THAT ENTERS A CORRECTION SCORE, AND BOTH SCRIPTS' RULE
//  TABLES, IN ONE FILE.
//
//  The two rule sets are the same kind of thing — pairs of strings with a
//  price — and they are laid out identically and side by side so that any
//  ASYMMETRY BETWEEN THEM IS FINDABLE. That diagnostic property is the reason
//  this file exists: `er` <-> `re` carried the wrong weight for weeks because
//  the prices lived in five files and there was nowhere to see them at once.
//  A reader comparing the scripts should be comparing DATA, never structure.
//
//  Contents, in order:
//    1. Rule shape        — the position/kind enums and the rule struct.
//    2. Engine tunables   — the weights, floors and budgets the walk applies,
//                           on `AutocompleteTrie` where the walk reads them.
//    3. Latin rules       — `LatinSpellingCorrectionRules`.
//    4. Shavian rules     — `SpellingCorrectionRules`.
//
//  The walk that consumes all of this lives in
//  AutocompleteTrie+SpellingCorrection.swift.
//
//  `source` is what the user TYPED, `replacement` is the CORRECT spelling.
//  Symmetric rules apply both ways and are pre-expanded by `directedRules`.
//

import Foundation

// MARK: - 1. Rule shape

/// Where in the word a substitution rule's source must occur.
public enum SpellingRulePosition: Equatable {
    /// Source may occur anywhere in the word.
    case any
    /// Source must occur at the very start of the word.
    case initial
    /// Source must occur at the very end of the word.
    case final
}

/// The kind of substitution a rule expresses.
public enum SpellingRuleKind: Equatable {
    /// A literal substitution of `source` with `replacement`.
    case literal
}

/// A single phonetic substitution rule used at correction time.
///
/// Stored in runtime direction: the user may have typed `source`; the correct
/// spelling substitutes `replacement`. Multi-character `source`/`replacement`
/// are group substitutions (e.g. `𐑯𐑜 → 𐑙`).
public struct SpellingCorrectionRule: Equatable {
    /// Default per-edit weight, in nats of log-frequency. At 3.0 one edit is
    /// worth ~20x frequency, so a one-edit hit on a word 20x commoner than a
    /// zero-edit alternative just edges it out.
    public static let baselineWeight: Double = 3.0

    /// The substring the user may have typed (1+ chars).
    public let source: String

    /// The substring to substitute in (1+ chars).
    public let replacement: String

    /// Where in the word `source` must occur.
    public let position: SpellingRulePosition

    /// Whether the rule also applies in reverse (`replacement` → `source`).
    /// Symmetric rules yield two directed rules; see `directedRules`.
    public let symmetric: Bool

    /// The kind of substitution.
    public let kind: SpellingRuleKind

    /// Per-edit penalty, in nats of log-frequency. Affects RANKING only: an
    /// edit counts as one edit against the budget however heavy or cheap.
    public let weight: Double

    public init(
        source: String,
        replacement: String,
        position: SpellingRulePosition,
        symmetric: Bool,
        kind: SpellingRuleKind = .literal,
        weight: Double = SpellingCorrectionRule.baselineWeight
    ) {
        self.source = source
        self.replacement = replacement
        self.position = position
        self.symmetric = symmetric
        self.kind = kind
        self.weight = weight
    }

    /// The reverse of a literal rule (`replacement` → `source`), preserving
    /// position and weight. Only meaningful for `.literal` rules.
    private var reversed: SpellingCorrectionRule {
        SpellingCorrectionRule(
            source: replacement,
            replacement: source,
            position: position,
            symmetric: symmetric,
            kind: kind,
            weight: weight
        )
    }

    /// Pre-expand a rule table into one-way form — what the walk iterates.
    public static func directed(from rules: [SpellingCorrectionRule]) -> [SpellingCorrectionRule] {
        var expanded: [SpellingCorrectionRule] = []
        for rule in rules {
            expanded.append(rule)
            if rule.symmetric && rule.kind == .literal {
                expanded.append(rule.reversed)
            }
        }
        return expanded
    }
}

// MARK: - 2. Engine tunables

extension AutocompleteTrie {

    // MARK: - Tuning constants

    /// Upper typed-word length (in Shavian Characters) of the tier-1 edit
    /// budget: words this short or shorter get at most one penalized edit.
    /// Deliberately low — Shavian is phonemically dense, so words are shorter
    /// than their Latin equivalents.
    static let editBudgetTier1MaxLength = 4

    /// Upper typed-word length of the tier-2 edit budget: words up to this
    /// length get at most two penalized edits. Above it, tier 3 applies.
    static let editBudgetTier2MaxLength = 7

    /// The maximum edit budget (tier 3), granted to the longest words. Raising
    /// this ceiling is the one-line change to widen the search after a
    /// performance optimization.
    static let editBudgetMaxTier = 3

    /// Number of penalized edits (rule/adjacency substitutions and deletions)
    /// allowed on a single correction path for a typed word of `wordLength`
    /// Shavian Characters. Bounds the search by edit COUNT, not by a penalty
    /// budget, and SCALES with word length so a short word cannot absorb an
    /// edit for every character it has.
    ///
    /// The tier grows with length (1 / 2 / 3 across the two thresholds above),
    /// then a hard floor of `wordLength - 1` is applied: at least one typed
    /// character always survives, so a correction can NEVER edit the entire
    /// word. That floor removes the degeneracy where a short word is deleted
    /// down to the trie root and bubbles the globally-commonest words.
    ///
    /// Examples: length 1 → min(1, 0) = 0 (no correction); length 2 →
    /// min(1, 1) = 1; length 3 → min(1, 2) = 1; length 5 → min(2, 4) = 2;
    /// length 8 → min(3, 7) = 3.
    public static func editBudget(forWordLength wordLength: Int) -> Int {
        let tier: Int
        if wordLength <= editBudgetTier1MaxLength {
            tier = 1
        } else if wordLength <= editBudgetTier2MaxLength {
            tier = 2
        } else {
            tier = editBudgetMaxTier
        }
        return min(tier, wordLength - 1)
    }

    /// Log-space weight added to a path per keyboard-adjacency (fat-finger)
    /// substitution. Adjacency edits are not rules, so they carry their own
    /// tunable weight rather than a per-rule one; it sits at the rule baseline
    /// (see `SpellingCorrectionRule.baselineWeight` for the
    /// nats-of-log-frequency rationale), because hitting the neighbouring key
    /// reinterprets a keystroke rather than discarding it — the same class of
    /// guess as a phonetic rule, and deliberately cheaper than a deletion.
    static let adjacencyEditWeight: Double = SpellingCorrectionRule.baselineWeight

    /// Log-space weight of a key's tap letter typed for its shift-layer
    /// letter. Cheaper than a neighbouring key: where the shift layer is a
    /// swipe away, skipping it and leaving the rest to correction is a habit,
    /// not a slip.
    ///
    /// The window on the shipped dictionary is (1.0, 2.0): on JAFL `𐑕𐑦𐑐`
    /// offers `𐑖𐑦𐑐` ahead of the 2.7x commoner neighbour-key `𐑕𐑦𐑑` only
    /// below 2.0, and at 1.0 a shift letter plus a free ligature (`𐑕𐑵𐑐𐑼`)
    /// starts crowding out ordinary corrections.
    public static let shiftLayerEditWeight: Double = 1.5

    /// Log-space weight per deletion — an extra typed character consumed
    /// without advancing the trie.
    ///
    /// The HEAVIEST edit class, deliberately: deletion is the only transition
    /// that discards a keystroke rather than reinterpreting it, so when it
    /// fires wrongly the result is a word the user typed no part of.
    ///
    /// 8.0 is a knee, not a plateau midpoint. It is the last weight at which
    /// run-together, misspelling and stray-finger outcomes are all identical to
    /// the old 6.0 while a whole-word shortening drops out of the offered slots
    /// (`alot` no longer offers `lot`). At 9.0 stray-finger recovery breaks
    /// (`worldq` -> `worldwide`), and stray-finger is the one class deletion
    /// exists to serve.
    ///
    /// KNOWN LIMIT: a flat weight prices "delete one letter from a six-letter
    /// word" the same as "delete a whole word". Making the cost depend on what
    /// is destroyed is the shape this really wants.
    public static let deletionEditWeight: Double = 8.0

    /// Separators whose omission is priced at `separatorInsertionEditWeight`
    /// rather than as a missing letter.
    ///
    /// A separator whose two sides are distinct entries is not inserted at all:
    /// that needs `rootReentrySeparator`, where the separator is SYNTHESIZED
    /// rather than read from a trie edge.
    static let insertableSeparators: [Character] = ["'", "-", " "]

    /// Apostrophe variants folded to ASCII `'` BEFORE a lookup, so text written
    /// elsewhere still resolves.
    ///
    /// The dictionaries spell every contraction with U+0027 — measured, that is
    /// the only apostrophe-like character in either table (278 Latin entries, 6
    /// Shavian). But U+0027 is not what most text carries: Apple's keyboard
    /// emits U+2019 by default, and Word and Pages substitute smart quotes as
    /// you type. So a word arriving from another app — a share extension, a
    /// dictionary lookup, a paste — very often carries an apostrophe the trie
    /// has no edge for, and `don’t` simply fails to resolve. Nobody chose that;
    /// it is the platform default meeting our data.
    ///
    /// FOLD TO FIND, RESTORE TO ANSWER. Folding is for MATCHING; the correction
    /// handed back carries the apostrophe THE USER TYPED — see
    /// `renderingApostrophes(of:as:)`. Returning ASCII to someone writing
    /// with smart quotes would swap one character of their document to a style
    /// they are not using.
    ///
    /// The keyboard still PRODUCES U+0027 and only U+0027 when it inserts an
    /// apostrophe of its own. Understanding text that uses U+2019, and echoing
    /// it back where the user supplied it, are different from originating it.
    ///
    /// WHY FOLD RATHER THAN DUPLICATE TRIE NODES: one rule at the boundary
    /// instead of data duplicated per variant, and a new variant costs a
    /// character here rather than a rebuild of every contraction.
    ///
    /// U+2019 RIGHT SINGLE QUOTATION MARK is the one that matters — the smart
    /// -quote substitution, and the only variant `shaw-spell` itself folds.
    /// U+2018 (left) and U+201B (reversed) are included because a naive
    /// straight-to-curly conversion can emit the wrong-handed quote, and U+02BC
    /// MODIFIER LETTER APOSTROPHE because it is the Unicode-recommended
    /// character for a letter-apostrophe and appears in linguistic text.
    ///
    /// U+2032 PRIME is deliberately EXCLUDED: it means feet, minutes or arcs,
    /// not a contraction, and folding it would make `6′` a word fragment.
    /// U+0060 GRAVE and U+00B4 ACUTE are excluded for the same reason — they
    /// are diacritics that only look apostrophe-ish.
    public static let foldedApostrophes: [Character] = ["\u{2019}", "\u{2018}", "\u{201B}", "\u{02BC}"]

    /// `word` with every apostrophe variant folded to ASCII, for lookup only.
    ///
    /// Returns the input untouched when there is nothing to fold, which is the
    /// overwhelmingly common case — worth keeping allocation-free since this
    /// sits on every keystroke's path.
    public static func foldingApostrophes(_ word: String) -> String {
        guard word.contains(where: { foldedApostrophes.contains($0) }) else { return word }
        return String(word.map { foldedApostrophes.contains($0) ? "'" : $0 })
    }

    /// The apostrophe variant `typedWord` used, or nil if it used none or used
    /// plain ASCII.
    ///
    /// The FIRST variant found, because a single word written by one person in
    /// one app has one apostrophe style; a word mixing U+2019 and U+02BC is not
    /// a case worth modelling.
    static func apostropheStyle(of typedWord: String) -> Character? {
        typedWord.first(where: { foldedApostrophes.contains($0) })
    }

    /// `word` with every ASCII apostrophe rendered as `style`.
    ///
    /// THE CONTRACT: fold to FIND the word, restore to ANSWER it. Candidates
    /// come back reconstructed from trie nodes, so they always spell the
    /// dictionary's U+0027 — handing that to someone writing in smart quotes
    /// would silently swap one character of their text to a style they are not
    /// using, which is the whole point of asking.
    ///
    /// WHY THIS IS NOT THE CASE MECHANISM. Case never needs restoring, because
    /// both forms are REAL TRIE NODES: `I` and `i`, `Don` and `don` are both
    /// dictionary entries, so `childIndices(of:matchingCaseInsensitive:)`
    /// reaches the user's own spelling and orders the exact-case match first.
    /// The answer already carries their casing; nothing is rewritten.
    ///
    /// Apostrophes have no such node — measured, U+0027 is the only
    /// apostrophe-like character in either dictionary, so `don’t` exists
    /// nowhere in the trie. The case pattern therefore cannot be reused as-is:
    /// it depends on the user's form being present, and here it is not.
    ///
    /// Duplicating the variants as trie nodes WOULD restore that symmetry, and
    /// for U+2019 alone it is cheap (269 Latin entries, ~2,100 nodes, about 1%).
    /// It is not taken because it multiplies per variant — four folded
    /// characters is ~4% — and because it is a BUILD-TIME fix: every new
    /// variant needs both dictionaries rebuilt, where this is one function that
    /// already covers all four.
    ///
    /// PER STRING, NOT PER POSITION, which is what makes it total rather than a
    /// rule with holes. Mapping the user's apostrophes back positionally only
    /// works while the counts agree, and measured against the real pool they
    /// often do not: `don’t` reaches `Don the` (one becomes none) and `dont`
    /// reaches `don't` (none becomes one). A style is defined in every case:
    ///
    ///   user smart, candidate has apostrophes   -> render them smart
    ///   user smart, candidate has none          -> nothing to render
    ///   user ASCII or none, candidate has some  -> ASCII, the dictionary's own
    ///   counts differ either way                -> style still applies
    ///
    /// WHERE IT DOES NOT HOLD: a user who genuinely mixes styles inside one
    /// word gets their first one applied throughout. Deliberate — that input is
    /// indistinguishable from a typo, and normalising it is the kinder reading.
    ///
    /// Applies only to the apostrophe. CASE is a separate matter and already
    /// correct.
    static func renderingApostrophes(of word: String, as style: Character) -> String {
        guard word.contains("'") else { return word }
        return String(word.map { $0 == "'" ? style : $0 })
    }

    /// Log-space weight per inserted separator. Deliberately the CHEAPEST edit
    /// class: omitting an apostrophe says the user skipped a punctuation key,
    /// not that they misspelled the word.
    ///
    /// Not free, though. `dont`/`don't`, `were`/`we're` and `cant`/`can't` are
    /// real word pairs, so an inserted separator is a genuine guess. A zero
    /// weight would also tie on score with unedited candidates, and the bigram
    /// lift and auto-apply-on-space path gate on `editCount == 0` — which a
    /// zero WEIGHT does not change, but which a reader could easily conflate.
    public static let separatorInsertionEditWeight: Double = 0.25

    /// Log-space weight per inserted LETTER — the user omitted one
    /// (`goverment` -> `government`, `febuary` -> `february`).
    ///
    /// Bounded on both sides by measurement. Across a probe of 56 names and
    /// ~170 misspellings under the auto-apply bar, 2.0–5.0 give the same
    /// outcome; above ~5.6 a name (`quarkus`) is replaced again, and at 8.0
    /// `libary` and `familar` are lost. The lower bound comes from outside that
    /// probe: below ~3.7 `watre` corrects to `what're` (a letter and an
    /// apostrophe inserted) instead of the transposed `water`.
    static let letterInsertionEditWeight: Double = 4.5

    /// Log-space weight per transposition — two adjacent typed characters
    /// struck in the wrong order (`agian` -> `again`).
    ///
    /// Inside a measured band, about 0.64–2.01. On the probe of names and
    /// misspellings, below it the name `parisa` is replaced by `praise` (and
    /// `alot` by `alto`); above it, by `Paris a`.
    ///
    /// The 56 swaps the Latin table still lists (Group J and `er`/`re`) bypass
    /// this price at their own 1.0.
    static let transpositionEditWeight: Double = 1.5

    /// Separators the walk may REMOVE — the dual of `insertableSeparators`,
    /// and deliberately smaller.
    ///
    /// HYPHEN ONLY. A typed hyphen has a real chance of being wrong (`e-mail`
    /// for `email`), so both readings are attested. A typed SPACE is not a
    /// mis-punctuation but a word boundary, and apostrophe removal
    /// (`don't` -> `dont`) is not a correction anyone wants. Both are excluded
    /// by name here rather than left to be added by accident.
    ///
    /// Shares `separatorInsertionEditWeight`: a stray separator and an omitted
    /// one are the same class of slip.
    ///
    /// KNOWN LIMIT: `UnifiedAutocompleteProvider` treats a hyphen as a word
    /// BOUNDARY, so typing `e-mail` hands the walk `mail`. Removal is fully
    /// exercisable through `lookUp(_:)` and only partly reachable
    /// through the live suggestion bar.
    static let removableSeparators: [Character] = ["-"]

    /// The separator synthesized when the walk joins two independently-completed
    /// words by re-entering the root.
    ///
    /// A SPACE, and the distinction from `insertableSeparators` is categorical
    /// rather than a ranking preference. A space between two dictionary words
    /// is always legitimate — it is how words are written next to each other,
    /// not a spelling claim. A HYPHEN is a spelling claim about one specific
    /// compound and can only be made where the dictionary attests it, which is
    /// exactly what `insertableSeparators` does by reading it off a trie edge.
    ///
    /// Synthesizing a hyphen produced invented spellings that OUTRANKED the
    /// real entry: `aswell` ranked `as-well` above `as well`. No weight makes
    /// an invented spelling correct.
    ///
    /// Script-agnostic by construction: the transition never inspects the
    /// script, so Shavian and Latin take one code path.
    public static let rootReentrySeparator: Character = " "

    /// Shortest either side of a root re-entry may be, in Characters.
    ///
    /// 1 — no length barrier. Two words written next to each other is not a
    /// spelling claim, so there is no length below which the composition
    /// becomes illegitimate; what makes a decomposition good or bad is its
    /// SCORE, which `composedLogFrequency` already computes from two measured
    /// frequencies.
    ///
    /// Was 2, which made `a lot` unreachable by composition at any weight
    /// (`a` is one character), leaving only the frequency-0 dictionary entry.
    /// Re-measured after the frequency republish, the bound no longer bought
    /// what it was introduced to buy: of the harm cases at length 1, NOT ONE
    /// involves a one-character half.
    ///
    /// What bounds the harm is the VALIDITY GATE, not this constant: a
    /// decomposition of a correctly-typed word can occupy a tappable slot but
    /// can never be auto-applied over it.
    static let rootReentryMinimumPartLength = 1

    /// Log-space weight per root re-entry.
    ///
    /// THE BINDING CONSTRAINT ON RUN-TOGETHER SPLITTING, and not the one you
    /// would guess: `separatorInsertionEditWeight` (0.25) prices a separator
    /// READ FROM A TRIE EDGE, which re-entry never does — it SYNTHESIZES the
    /// space. Lowering that constant does nothing for `alot`; this is the
    /// weight that decides.
    ///
    /// Lowered from 4.0 to 3.0, which is exactly the floor. At 2.5 and below,
    /// `wether` stops correcting to `whether`: the compound `we there` starts
    /// beating it on price rather than evidence, which is the regression 4.0
    /// was originally chosen to prevent. 3.0 is the last value that holds it.
    ///
    /// Measured over 800 concatenations of correctly-spelled dictionary word
    /// pairs per script (the acceptance test: does the walk split them back?):
    ///
    ///     weight   Latin top-1   Shavian top-1   unreachable
    ///      4.0        84%            93%             0%
    ///      3.0        81%            94%             0%
    ///      1.5        84%            92%             0%
    ///
    /// The split rate is FLAT across the range — the mechanism already works,
    /// and nothing here is reachability-limited. What the weight moves is which
    /// candidate wins a head-to-head, so the gain is in specific cases rather
    /// than in the aggregate: at 3.0, `abunch`, `thistime`, `inorder`,
    /// `ofcourse`, `atleast`, `eachother`, `incase`, `infront`, `nomatter` and
    /// `everytime` all auto-apply their split, while no correctly-typed word
    /// changes.
    ///
    /// ENTRY-INDEPENDENT, verified rather than assumed: deleting all 599
    /// space-bearing Latin entries and rebuilding the trie leaves every one of
    /// those outcomes identical. The splits come from composing two real
    /// single-word landings, not from matching a multi-word key.
    ///
    /// Safety does not rest on this weight; it rests on `composedLogFrequency`
    /// being dimensionally correct. The weight only settles ties against the
    /// rule set.
    static let rootReentryEditWeight: Double = 3.0

    /// Log-space weight for completing a CORRECTED spelling: a guess at
    /// letters the user never typed, stacked on a repair of the ones they
    /// did. Without it the completion pays only `lengthPenalty`, and the
    /// inflection of a respelled word outranks the respelling whenever it is
    /// the commoner of the two.
    static let correctedCompletionWeight: Double = 2.0

    /// `weight` for an edit that replaces or drops `typedCharacter`: more than
    /// any word can pay for a digit or a punctuation mark, which is typed on
    /// purpose. Infinite rather than merely large, because a correction of one
    /// edit is applied on space whatever its score. Separators are often
    /// misplaced and keep the plain weight.
    static func weight(_ weight: Double, spending typedCharacter: Character) -> Double {
        let isTypedOnPurpose = typedCharacter.isNumber
            || (typedCharacter.isPunctuation && !isSeparator(typedCharacter))
        return isTypedOnPurpose ? .infinity : weight
    }

    /// Floor applied to a candidate word's frequency inside the log. ~15% of
    /// real dictionary words have frequency 0 (uncounted, not nonexistent);
    /// flooring at log(1) = 0 would bury them below every freq-1 word. 2 is the
    /// 10th-percentile positive frequency, so uncounted words score as barely-
    /// attested: above nothing, but low enough that a substitution can never
    /// let one outrank a zero-substitution known-common completion.
    public static let unknownFrequencyFloor: Int = 2

    static func logFrequency(_ frequency: Int) -> Double {
        log(Double(max(frequency, unknownFrequencyFloor)))
    }

    /// The score the walk gives `word`, stored at `frequency`, when it reaches
    /// it from the first `typedCharacterCount` characters without an edit.
    static func uneditedScore(
        of word: String,
        frequency: Int,
        typedCharacterCount: Int,
        lengthPenaltyExponent: Double
    ) -> Double {
        logFrequency(frequency)
            - completionLengthPenalty(of: word, typedCharacterCount: typedCharacterCount,
                                      exponent: lengthPenaltyExponent)
    }

    /// Cost of the FIRST extra completion character, in nats. Set to 0 to
    /// disable the length penalty entirely.
    ///
    /// Deliberately the cost at n = 1 rather than an abstract coefficient, so
    /// that it means the same thing at every exponent: raising
    /// `lengthPenaltyExponent` steepens the far end of the curve without
    /// changing what one extra character costs.
    public static let lengthPenaltyAtOneCharacter: Double = 0.1

    /// How sharply the length penalty grows with distance, for Latin. 1.0 is
    /// linear — exactly the behaviour before the curve was introduced.
    ///
    /// THE KNOB, and it is PER SCRIPT because the underlying decay genuinely
    /// differs. A trie branches on its alphabet, so the candidate count grows
    /// exponentially with depth and the probability that any one of them is the
    /// intended word decays exponentially. Latin branches on 26 letters and
    /// Shavian on 48, so the two decay at different rates and one shared
    /// exponent would be wrong for at least one of them.
    ///
    /// Both default to 2.0 rather than being derived from the alphabet sizes:
    /// the branching argument says the rates DIFFER, not by how much, and the
    /// effective branching factor of a real trie is nothing like its alphabet
    /// size. These are knobs to be set by typing, not by arithmetic.
    public static let latinLengthPenaltyExponent: Double = 2.0

    /// How sharply the length penalty grows with distance, for Shavian.
    /// See `latinLengthPenaltyExponent`.
    public static let shavianLengthPenaltyExponent: Double = 2.0

    /// Log-space penalty for a completion `extraCharacters` longer than what
    /// the user typed, at the caller's script exponent.
    ///
    ///     penalty(n) = lengthPenaltyAtOneCharacter * n^exponent
    ///
    /// The ranking answers one question at every keystroke: IF THE USER TAPPED
    /// SPACE RIGHT NOW, WHAT SHOULD BE EMITTED? There is no mid-word mode, so a
    /// completion six characters longer than the input is a poor answer at
    /// every keystroke — the user would have had to keep typing and chose not
    /// to — while one character longer is routine.
    ///
    /// WHY SUPERLINEAR, and the reason is about CONFIDENCE rather than mere
    /// probability. Two or three characters out, the candidate field is narrow
    /// enough that there is usually one obvious winner, and the user stops
    /// typing BECAUSE they are counting on it landing. Charging for that fights
    /// a habit people deliberately build. Six characters out the field is wide,
    /// no candidate is obvious, and no such expectation exists — so a steep
    /// cost there takes away nothing anyone was relying on.
    ///
    /// A flat rate cannot express that: it prices the sixth extra character
    /// exactly as the first, so any rate high enough to suppress a runaway
    /// completion taxes the everyday near-distance one just as hard. Measured
    /// against `alot`, which auto-applied `altogether` (six characters longer,
    /// reached by the cheap `alot` -> `alto` transposition) and needed to lose
    /// 1.794 nats:
    ///
    ///     exponent   cost at 1   cost at 3   cost at 6   `alot` gives
    ///       1.0        0.10        0.30        0.60      altogether
    ///       1.5        0.10        0.52        1.47      altogether
    ///       2.0        0.10        0.90        3.60      a lot
    ///
    /// Linear cannot reach it without tripling the near-band cost. At 2.0 the
    /// first character still costs 0.10 — unchanged from before — while six
    /// cost six times what they did.
    public static func lengthPenalty(for extraCharacters: Int, exponent: Double) -> Double {
        guard extraCharacters > 0 else { return 0 }
        return lengthPenaltyAtOneCharacter * pow(Double(extraCharacters), exponent)
    }

    /// How many characters of WORD `word` adds beyond the `typedCharacterCount`
    /// the user typed — the `extraCharacters` that `lengthPenalty` charges for.
    /// Separators are excluded and a shorter word adds none.
    static func extraCompletionCharacters(in word: String, beyondTyped typedCharacterCount: Int) -> Int {
        let separatorCount = word.filter(isSeparator).count
        return max(0, word.count - separatorCount - typedCharacterCount)
    }

    static func completionLengthPenalty(of word: String, typedCharacterCount: Int, exponent: Double) -> Double {
        lengthPenalty(for: extraCompletionCharacters(in: word, beyondTyped: typedCharacterCount),
                      exponent: exponent)
    }

    /// Characters that are separators rather than word content, and so are
    /// exempt from `lengthPenalty`. The union of every separator the walk can
    /// introduce: `insertableSeparators` (read from a trie edge) and
    /// `rootReentrySeparator` (synthesized).
    static func isSeparator(_ character: Character) -> Bool {
        insertableSeparators.contains(character) || character == rootReentrySeparator
    }

    /// THE PRICE OF A USER WORD: the corpus frequency a `UserWord` completion
    /// is ranked as, on the dictionary's own count scale. Mid-common: the Latin
    /// dictionary counts `Aristotle` and `Adelaide` about this often.
    static let userWordFrequency = 1000

    /// Default cap on returned corrections (the suggestion bar shows the typed
    /// word plus up to two corrections).
    public static let defaultMaxCorrections = 2

    /// RUNAWAY GUARD, NOT A TUNABLE. The most words a single input may be split
    /// into by root re-entry.
    ///
    /// Set far above anything a real input reaches, because it is not what
    /// limits splitting — the SCORE is. Every extra part multiplies in another
    /// probability below 1 (see `composedLogFrequency`) and lengthens the
    /// candidate against a superlinear length penalty, so a bad split loses on
    /// price long before it runs out of parts. This exists only so that a
    /// pathological input cannot recurse without bound.
    ///
    /// Recursion is already bounded by the input: every re-entry consumes at
    /// least one typed character, so an n-character word yields at most n
    /// parts. This is a second, explicit ceiling.
    ///
    /// If you ever want to TUNE this, something else is wrong — the cost model
    /// is failing to price bad splits, and that is what needs fixing.
    public static let rootReentryMaximumParts = 24
}

// MARK: - 3. Latin rules

public enum LatinSpellingCorrectionRules {

    // Weights are nats of log-frequency per edit: lower is cheaper, i.e. a MORE
    // likely explanation of the typo. Rules naming no weight take
    // `SpellingCorrectionRule.baselineWeight` (3.0).

    /// Cheaper than baseline: the writer cannot hear the difference, so it is a
    /// likelier explanation of a mismatch than a random letter slip.
    public static let weightHomophonePairConfusion: Double = 2.0

    /// Cheaper than baseline: doubling is rarely audible.
    public static let weightConsonantDoubling: Double = 2.0

    /// Dearer than baseline: a real class, but far rarer than vowel or doubling
    /// slips, so it should surface only when nothing likelier is reachable.
    public static let weightSilentGht: Double = 4.0

    /// Dearer than baseline, as `weightSilentGht`. The wh- rule's source is a
    /// single common initial letter, so the penalty also keeps its candidates
    /// from crowding fat-finger and vowel corrections.
    public static let weightSilentLetter: Double = 4.0

    /// Cheaper than baseline: the dropped material is genuinely inaudible.
    public static let weightInaudibleSuffixLetters: Double = 2.0

    /// The cheapest class. A transposition is a one-off slip of the hand rather
    /// than a mistaken belief about spelling — which a writer would hold
    /// consistently — and it is the most recoverable: both intended letters are
    /// present, so the correction discards no keystroke and invents none.
    ///
    /// One flat weight, with no per-pair tiering for swaps connecting two real
    /// words: such a swap can never overwrite correct typing (auto-apply
    /// requires an INVALID typed word), so weight could only buy slot order.
    public static let weightTransposedDigraph: Double = 1.0

    /// The canonical rules, in runtime direction (typed → correct). Symmetric
    /// rules appear once; `directedRules` is the pre-expanded form the walk
    /// consumes.
    public static let rules: [SpellingCorrectionRule] = [

        // Group A — vowel confusions
        SpellingCorrectionRule(source: "a", replacement: "e", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "e", replacement: "i", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "a", replacement: "i", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "i", replacement: "y", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "a", replacement: "o", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "o", replacement: "u", position: .any, symmetric: true),

        // Group B — ie/ei
        SpellingCorrectionRule(source: "ie", replacement: "ei", position: .any, symmetric: true,
                               weight: weightHomophonePairConfusion),

        // Group C — consonant doubling (single typed where correct doubles)
        SpellingCorrectionRule(source: "s", replacement: "ss", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "t", replacement: "tt", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "l", replacement: "ll", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "n", replacement: "nn", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "m", replacement: "mm", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "p", replacement: "pp", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "r", replacement: "rr", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "f", replacement: "ff", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "g", replacement: "gg", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "c", replacement: "cc", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "d", replacement: "dd", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "b", replacement: "bb", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),

        // The COLLAPSE direction, XX -> X, one row per doubling English
        // orthography actually uses. Replaces a generic mechanism that
        // collapsed ANY doubled letter: that was alphabet-agnostic for a
        // phenomenon which is Latin-only and, worse, priced `qq` -> `q` as
        // cheaply as `ll` -> `l`. A doubling that English does not use is not a
        // spelling error, it is a stray keystroke, and deletion prices it.
        //
        // Membership is every pair attested in the shipped dictionary, checked
        // rather than assumed. `vv` (savvy), `hh` (withhold), `kk` (bookkeeper),
        // `ii` (skiing), `ww` (powwow), `uu` (vacuum) and `aa` (aardvark) occur
        // only in a handful of loanwords and compounds, and `jj`/`qq` not at
        // all; those fall back to deletion.
        SpellingCorrectionRule(source: "ll", replacement: "l", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "ss", replacement: "s", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "tt", replacement: "t", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "rr", replacement: "r", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "nn", replacement: "n", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "pp", replacement: "p", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "ff", replacement: "f", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "mm", replacement: "m", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "gg", replacement: "g", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "dd", replacement: "d", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "cc", replacement: "c", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "bb", replacement: "b", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "zz", replacement: "z", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        // Vowel doublings. `ee` and `oo` are the second and third commonest
        // doublings in English after `ll`, so their absence would have been a
        // real gap.
        SpellingCorrectionRule(source: "ee", replacement: "e", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "oo", replacement: "o", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        // Doublings English does NOT spell, kept anyway because the letters end
        // very common words and a doubled final keystroke is an ordinary slip.
        // `-y` is the 7th commonest word ending by frequency mass (quickly,
        // very, only, really), and without a row `quicklyy` fell all the way to
        // deletion at 8.0 and lost to a root re-entry spelling `quickly You`.
        //
        // Safe precisely BECAUSE English does not spell them: collapsing turns
        // one real word into another only for `zelenskyy` and `hanukkah`,
        // against 105 such collisions for `ee` and 140 for `oo`. Rarity in the
        // orthography is what makes the collapse unambiguous.
        SpellingCorrectionRule(source: "yy", replacement: "y", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "ww", replacement: "w", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "hh", replacement: "h", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "kk", replacement: "k", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),

        // Group D — phonetic consonant confusions
        SpellingCorrectionRule(source: "c", replacement: "k", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "c", replacement: "s", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "ph", replacement: "f", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "t", replacement: "ght", position: .any, symmetric: true,
                               weight: weightSilentGht),

        // Group E — er/re endings
        // Priced as a transposition, not this group's baseline, because the pair
        // has two independent justifications and the cheaper wins: a finger
        // swap (`e`/`r` adjacent on QWERTY — LAYOUT-DEPENDENT), and GB/US
        // orthography (metre/meter, centre/center — LAYOUT-INDEPENDENT).
        // Adding a non-QWERTY layout means reconsidering the price, never
        // removing the row: the respelling case was never about layout.
        SpellingCorrectionRule(source: "er", replacement: "re", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),

        // Group F — suffix confusions
        SpellingCorrectionRule(source: "ance", replacement: "ence", position: .any, symmetric: true,
                               weight: weightHomophonePairConfusion),
        SpellingCorrectionRule(source: "able", replacement: "ible", position: .any, symmetric: true,
                               weight: weightHomophonePairConfusion),

        // Group G — dropped inaudible suffix letters
        SpellingCorrectionRule(source: "ly", replacement: "ely", position: .final, symmetric: true,
                               weight: weightInaudibleSuffixLetters),
        SpellingCorrectionRule(source: "cable", replacement: "ceable", position: .final, symmetric: false,
                               weight: weightInaudibleSuffixLetters),
        SpellingCorrectionRule(source: "gable", replacement: "geable", position: .final, symmetric: false,
                               weight: weightInaudibleSuffixLetters),
        SpellingCorrectionRule(source: "cly", replacement: "cally", position: .final, symmetric: true,
                               weight: weightInaudibleSuffixLetters),

        // Group H — suffix morphology
        SpellingCorrectionRule(source: "tion", replacement: "sion", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "ys", replacement: "ies", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "ous", replacement: "ious", position: .any, symmetric: true),

        // Group I — omitted silent letters
        SpellingCorrectionRule(source: "w", replacement: "wh", position: .initial, symmetric: false,
                               weight: weightSilentLetter),
        SpellingCorrectionRule(source: "aqu", replacement: "acqu", position: .any, symmetric: false,
                               weight: weightSilentLetter),

        // Group J — transposed adjacent letters
        // The walk's transposition step (d2) covers every one of these; the
        // list remains only until the owner retires it.
        SpellingCorrectionRule(source: "ni", replacement: "in", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // ni→in, thnik→think, gonig→going
        SpellingCorrectionRule(source: "se", replacement: "es", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // yse→yes, thsee→these, bset→best
        SpellingCorrectionRule(source: "gn", replacement: "ng", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // goign→going, somethign→something, doign→doing
        SpellingCorrectionRule(source: "de", replacement: "ed", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // nede→need, wantde→wanted, happende→happened
        SpellingCorrectionRule(source: "no", replacement: "on", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // dno→don, noe→one, gnona→gonna
        SpellingCorrectionRule(source: "et", replacement: "te", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // etll→tell, afetr→after, betetr→better
        SpellingCorrectionRule(source: "it", replacement: "ti", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // itme→time, sitll→still, getitng→getting
        SpellingCorrectionRule(source: "ne", replacement: "en", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // whne→when, thne→then, bene→been
        SpellingCorrectionRule(source: "na", replacement: "an", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // nad→and, cna→can, wnat→want
        SpellingCorrectionRule(source: "ra", replacement: "ar", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // rae→are, yeras→years, raound→around
        SpellingCorrectionRule(source: "ts", replacement: "st", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // firts→first, tsill→still, muts→must
        SpellingCorrectionRule(source: "ta", replacement: "at", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // thta→that, whta→what, greta→great
        SpellingCorrectionRule(source: "el", replacement: "le", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // elt→let, peopel→people, littel→little
        SpellingCorrectionRule(source: "ro", replacement: "or", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // ro→or, mroe→more, srory→sorry
        SpellingCorrectionRule(source: "tn", replacement: "nt", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // watn→want, itno→into, watned→wanted
        SpellingCorrectionRule(source: "la", replacement: "al", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // lal→all, relaly→really, clal→call
        SpellingCorrectionRule(source: "ir", replacement: "ri", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // irght→right, firend→friend, birng→bring
        SpellingCorrectionRule(source: "oc", replacement: "co", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // ocme→come, oculd→could, ocming→coming
        SpellingCorrectionRule(source: "il", replacement: "li", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // ilke→like, ilttle→little, ilfe→life
        SpellingCorrectionRule(source: "ae", replacement: "ea", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // yaeh→yeah, raelly→really, plaese→please
        SpellingCorrectionRule(source: "si", replacement: "is", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // si→is, thsi→this, hsi→his
        SpellingCorrectionRule(source: "oi", replacement: "io", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // questoin→question, seroius→serious, milloin→million
        SpellingCorrectionRule(source: "ci", replacement: "ic", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // whcih→which, ncie→nice, polcie→police
        SpellingCorrectionRule(source: "ev", replacement: "ve", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // haev→have, evry→very, neevr→never
        SpellingCorrectionRule(source: "em", replacement: "me", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // em→me, coem→come, tiem→time
        SpellingCorrectionRule(source: "eh", replacement: "he", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // teh→the, tehre→there, ehre→here
        SpellingCorrectionRule(source: "hc", replacement: "ch", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // muhc→much, whihc→which, suhc→such
        SpellingCorrectionRule(source: "dn", replacement: "nd", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // adn→and, fidn→find, aroudn→around
        SpellingCorrectionRule(source: "ec", replacement: "ce", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // plaec→place, niec→nice, onec→once
        SpellingCorrectionRule(source: "sn", replacement: "ns", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // measn→means, isnide→inside, agaisnt→against
        SpellingCorrectionRule(source: "ep", replacement: "pe", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // epople→people, hapepned→happened, oepn→open
        SpellingCorrectionRule(source: "am", replacement: "ma", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // ame→mae, amn→man, amke→make
        SpellingCorrectionRule(source: "uo", replacement: "ou", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // yuo→you, fuor→four, yuor→your
        SpellingCorrectionRule(source: "rt", replacement: "tr", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // rty→try, rtying→trying, rtue→true
        SpellingCorrectionRule(source: "id", replacement: "di", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // idd→did, ide→die, idfferent→different
        SpellingCorrectionRule(source: "sa", replacement: "as", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // wsa→was, sa→as, hsa→has
        SpellingCorrectionRule(source: "ac", replacement: "ca", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // acn→can, beacuse→because, acll→call
        SpellingCorrectionRule(source: "ru", replacement: "ur", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // foru→four, yoru→your, oru→our
        SpellingCorrectionRule(source: "nu", replacement: "un", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // aronud→around, nuderstand→understand, fonud→found
        SpellingCorrectionRule(source: "sr", replacement: "rs", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // fisrt→first, yeasr→years, cousre→course
        SpellingCorrectionRule(source: "eg", replacement: "ge", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // egt→get, egtting→getting, toegther→together
        SpellingCorrectionRule(source: "ah", replacement: "ha", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // taht→that, waht→what, ahve→have
        SpellingCorrectionRule(source: "ol", replacement: "lo", position: .any, symmetric: true,
                               weight: weightTransposedDigraph),  // olok→look, olve→love, olng→long
        SpellingCorrectionRule(source: "ht", replacement: "th", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // hte→the, htat→that, htis→this
        SpellingCorrectionRule(source: "hs", replacement: "sh", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // hsoe→shoe, hse→she, hsould→should
        SpellingCorrectionRule(source: "rp", replacement: "pr", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // rpetty→pretty, rpoblem→problem, rpobably→probably
        SpellingCorrectionRule(source: "ot", replacement: "to", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // oto→too, inot→into, sotp→stop
        SpellingCorrectionRule(source: "su", replacement: "us", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // jsut→just, becasue→because, msut→must
        SpellingCorrectionRule(source: "oh", replacement: "ho", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // ohe→hoe, sohe→shoe, ohw→how
        SpellingCorrectionRule(source: "yl", replacement: "ly", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // realyl→really, onyl→only, famiyl→family
        SpellingCorrectionRule(source: "cn", replacement: "nc", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // ocne→once, sicne→since, chacne→chance
        SpellingCorrectionRule(source: "mo", replacement: "om", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // cmoe→come, frmo→from, smoe→some
        SpellingCorrectionRule(source: "tc", replacement: "ct", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // atcually→actually, dotcor→doctor, exatcly→exactly
        SpellingCorrectionRule(source: "im", replacement: "mi", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // coimng→coming, imght→might, imnd→mind
        SpellingCorrectionRule(source: "ih", replacement: "hi", position: .any, symmetric: false,
                               weight: weightTransposedDigraph),  // tihs→this, ihm→him, tihnk→think
    ]

    /// Pre-expanded into one-way form — what the correction walk consumes.
    public static let directedRules: [SpellingCorrectionRule] =
        SpellingCorrectionRule.directed(from: rules)
}

// MARK: - 4. Shavian rules

/// The Shavian phonetic substitution rule set.
public enum SpellingCorrectionRules {

    // Weights are nats of log-frequency per edit: lower is cheaper. Rules
    // naming no weight take `SpellingCorrectionRule.baselineWeight` (3.0).

    /// Cheaper than baseline: STRUT + r is the natural decomposition of NURSE.
    public static let weightNurseFromStrutR: Double = 2.0

    /// Dearer than baseline: DRESS + r leans on Latin orthography ("er")
    /// rather than the vowel's sound, so it is a rarer slip than 𐑳𐑮.
    public static let weightNurseFromDressR: Double = 4.5

    /// Omitting the schwa before a syllabic consonant — among the commonest
    /// typos in the script, because writing what you HEAR drops exactly the
    /// vowel a fluent speaker under-articulates.
    ///
    /// 1.0, the cheapest weight in either table. Priced level with a
    /// transposition rather than with the inaudible-letter classes (2.0)
    /// because it is cheaper still in kind: a transposition is a slip of the
    /// hand, whereas this is not an error about the word at all — the writer
    /// has the pronunciation right and the orthography simply spells a vowel
    /// the ear does not register.
    public static let weightSchwaInsertion: Double = 1.0

    /// A doubled letter is rarely audible, so typing one where the correct
    /// spelling has a single letter is a likelier slip than a random letter
    /// error. Same value as Latin's, since the phenomenon is the same.
    public static let weightConsonantDoubling: Double = 2.0

    /// GOOSE ↔ FOOT. Cheaper than baseline because the two are genuinely
    /// confusable in the EAR, not merely on the page: which of the pair a word
    /// takes is unpredictable from the spelling a learner knows (`room`,
    /// `roof`, `tooth` vary by speaker).
    ///
    /// The only confusable pair that costs NOTHING measurable. Swept from 1.0
    /// to 6.0 it demotes not one word of a 3,200-word corpus of unrelated
    /// typos, so it is priced where it wins most: 209 of 220 of its own
    /// misspellings at 2.0, against 190 at 6.0.
    public static let weightGooseFootConfusion: Double = 2.0

    /// 𐑕𐑒 ↔ 𐑕𐑜. After 𐑕 a stop loses its aspiration, so 𐑒 and 𐑜 sound alike
    /// there: disgust and discussed differ in voicing only. Like schwa
    /// insertion, the writer has the sound right and the letter is a guess.
    ///
    /// 1.0, and nothing is lost for it: over 3,159 unrelated typos it demotes
    /// none at 1.0, 2.0 or 3.0. Every 𐑕𐑜 word misspelt 𐑕𐑒 corrects at any of
    /// those weights. 1.0 is what lets disgust outrank discuss when
    /// `discussed` is typed.
    public static let weightVelarVoicingAfterS: Double = 1.0

    /// 𐑒𐑕 ↔ 𐑜𐑟 in the word-initial ex- prefix. Excite has 𐑦𐑒𐑕- but examine
    /// has 𐑦𐑜𐑟-, by stress rather than anything the writer can see, so either
    /// is easily typed for the other. A few stressed forms voice too
    /// (existential 𐑧𐑜𐑟-), hence a row per prefix vowel.
    ///
    /// Word-initial only. Anywhere else 𐑒𐑕/𐑜𐑟 is mostly a plural, where the
    /// voicing is plainly audible, and an `.any` row offered picks for pigs
    /// and logs for locks.
    ///
    /// Each prefix misspelt the other way was corrected 0 times without the
    /// rows. At 2.0: 75 of 81 𐑦𐑜𐑟- words typed 𐑦𐑒𐑕-, 207 of 224 the reverse,
    /// 6 of 6 and 107 of 116 for 𐑧-. No unrelated typo was demoted.
    public static let weightExPrefixVoicing: Double = 2.0

    /// 𐑨 ↔ 𐑭, trap/bath. Which vowel a word takes varies by accent and is
    /// hard to hear in one's own speech, so a swap is likelier than a dropped
    /// consonant: 𐑒𐑭𐑑 offering cat ahead of can't is intended.
    public static let weightTrapBathConfusion: Double = 1.0

    /// A 𐑑 typed after 𐑕 where the word has none (listen, castle). Dearer than
    /// baseline, as Latin's `weightSilentLetter` is, because word-finally the
    /// rule also strips a real past-tense 𐑑. At 3.0 a typed `discussed` put
    /// discuss above disgust.
    ///
    /// Of 1,406 such typos, 4.0 still corrects 1,312 (1,319 at 3.0). The cost
    /// rises with the weight: 1,307 at 4.5 and 1,283 at 6.0.
    public static let weightSpuriousTAfterS: Double = 4.0

    // The shape confusions are priced INDIVIDUALLY, and the spread is measured
    // rather than assumed. Each pair was swept alone from 2.0 to 6.0 over a
    // 3,200-word corpus of typos unrelated to any of them (transpositions,
    // doublings, deletions of words that already corrected), counting how many
    // it knocks off their correct answer and onto a RARER word. The pairs do
    // not behave alike: 𐑤/𐑮 costs 8 such words at 2.0 where 𐑓/𐑝 costs none at
    // any weight, so one shared price would be too dear for the safe pairs and
    // too cheap for the dangerous ones. Each sits at its own knee — the
    // cheapest weight at which its measured cost is as low as it goes, since
    // every step dearer buys nothing and loses its own corrections.

    /// 𐑯 ↔ 𐑥 (left-right mirrors). Dearest of the shape pairs alongside 𐑤/𐑮:
    /// both letters are common and both sit in short function words, so a swap
    /// lands on a real word more often than the geometry alone suggests.
    /// Cost falls to zero at 5.0 and stays there; 207 of 220 of its own
    /// corrections survive the price.
    public static let weightNasalShapeConfusion: Double = 5.0

    /// 𐑤 ↔ 𐑮 (both 180° rotations and mirrors — the most confusable geometry
    /// measured, 0.86–0.91 IoU). The costliest pair to leave cheap: 8 demotions
    /// at 2.0, down to 1 at 5.0 and no lower at 6.0, so 5.0 is where the curve
    /// flattens. The one residual (`𐑕𐑒𐑤𐑵` reaching `𐑕𐑒𐑮𐑵𐑛` rather than
    /// `𐑕𐑒𐑵𐑤`) is a transposition the pair genuinely also explains.
    public static let weightLiquidShapeConfusion: Double = 5.0

    /// 𐑧 ↔ 𐑨 (left-right mirrors). Two vowels, so a swap more often produces a
    /// non-word than a competing entry: its cost reaches zero at 4.0, a full
    /// nat cheaper than the consonant mirrors.
    public static let weightOpenVowelShapeConfusion: Double = 4.0

    /// 𐑐 ↔ 𐑚 (180° rotations). Nearly free: 2 demotions at baseline, zero from
    /// 3.5 up, and 210 of 220 of its own corrections still land there.
    public static let weightPlosiveShapeConfusion: Double = 3.5

    /// The canonical rules, in runtime direction (typed → correct).
    public static let rules: [SpellingCorrectionRule] = [
        // Group A — r-compound / schwa-r
        SpellingCorrectionRule(source: "𐑩𐑮", replacement: "𐑼", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑭𐑮", replacement: "𐑸", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑷𐑮", replacement: "𐑹", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑦𐑩", replacement: "𐑾", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑦", replacement: "𐑾", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑰", replacement: "𐑾", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑩", replacement: "𐑼", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑻", replacement: "𐑼", position: .any, symmetric: true), // stressed/unstressed r-vowel

        // Group B — yod / coalescence
        SpellingCorrectionRule(source: "𐑘𐑵", replacement: "𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑗𐑵", replacement: "𐑑𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑡𐑵", replacement: "𐑛𐑿", position: .any, symmetric: true),

        // Group C — velar nasal
        SpellingCorrectionRule(source: "𐑯𐑜", replacement: "𐑙", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑯𐑜", replacement: "𐑙𐑜", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑯𐑒", replacement: "𐑙𐑒", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑙", replacement: "𐑙𐑜", position: .any, symmetric: true),

        // Group D — weak vowel / stress / syllabic schwa
        SpellingCorrectionRule(source: "𐑳", replacement: "𐑩", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑦", replacement: "𐑩", position: .any, symmetric: true),
        // SCHWA INSERTION — omitting 𐑩 before a syllabic consonant.
        //
        // `.any`, not `.final`. In Shavian the schwa is the letter you skip
        // when you type what you HEAR: an unstressed vowel is exactly what a
        // fluent speaker under-articulates, so leaving it out is a
        // transcription gap rather than a slip of the hand. That happens
        // wherever the syllable falls, not only at the end of a word —
        // word-final was where it was first noticed, never the real constraint.
        //
        // Cheap, at `weightSchwaInsertion`: one of the commonest typos in the
        // script, so it should win where it is the right answer.
        //
        // Deliberately unguarded, and a post-consonant guard would be WRONG:
        // 𐑩 before 𐑤/𐑯/𐑥 is not only the syllabic consonant. It also spells
        // hiatus after a free vowel (𐑑𐑮𐑲𐑩𐑤 trial, 𐑕𐑲𐑩𐑯𐑕 science) and the
        // unstressed a- prefix word-initially (𐑩𐑤𐑪𐑙 along). Measured over the
        // shipped dictionary: 18,027 sites after a consonant, 915 after a free
        // vowel, 308 word-initial. Restricting to consonants cost 432 of 600
        // corrections in the hiatus class.
        //
        // The one absolute constraint — never after a short checked vowel, 0 of
        // 19,278 sites — needs no guard either: the trie holds no such path, so
        // the descend on the replacement already prunes it.
        SpellingCorrectionRule(source: "𐑤", replacement: "𐑩𐑤", position: .any, symmetric: true,
                               weight: weightSchwaInsertion), // syllabic l
        SpellingCorrectionRule(source: "𐑯", replacement: "𐑩𐑯", position: .any, symmetric: true,
                               weight: weightSchwaInsertion), // syllabic n
        SpellingCorrectionRule(source: "𐑥", replacement: "𐑩𐑥", position: .any, symmetric: true,
                               weight: weightSchwaInsertion), // syllabic m

        // Group E — inflection voicing / epenthesis
        SpellingCorrectionRule(source: "𐑕", replacement: "𐑟", position: .final, symmetric: true),
        SpellingCorrectionRule(source: "𐑑", replacement: "𐑛", position: .final, symmetric: true),
        SpellingCorrectionRule(source: "𐑦𐑟", replacement: "𐑩𐑟", position: .final, symmetric: true),
        SpellingCorrectionRule(source: "𐑦𐑛", replacement: "𐑩𐑛", position: .final, symmetric: true),

        // Group F — final unstressed -y
        SpellingCorrectionRule(source: "𐑰", replacement: "𐑦", position: .final, symmetric: false),

        // Group G — double-letter collapse, one row per doubling ATTESTED in
        // the shipped dictionary. Shavian doubles far less than Latin — 0.59%
        // of entries against 22.9% — so this list is short by nature, not by
        // omission, and every row was measured rather than assumed.
        //
        // Admitted only where collapsing almost never turns one real word into
        // another, the same bar Latin's rows had to clear. Every pair with a
        // ZERO collision rate is in; the rest are named below:
        //   𐑯𐑯 46 types, 𐑕𐑕 48, 𐑽𐑽 22, 𐑒𐑒 19, 𐑥𐑥 11, 𐑛𐑛 8, 𐑑𐑑 4, 𐑐𐑐 4
        //
        // 𐑼𐑼 and 𐑦𐑦 are DELIBERATELY EXCLUDED despite being the two most
        // attested doublings (141 and 113 types). Both are MORPHOLOGY rather
        // than spelling: 𐑼𐑼 is the agentive -𐑼 on an r-coloured stem
        // (𐑥𐑻𐑛𐑼𐑼 "murderer"), 𐑦𐑦 is -𐑦𐑙 on an 𐑦-final stem (𐑕𐑑𐑳𐑛𐑦𐑦𐑙
        // "studying"). Collapsing them destroys a correctly-spelled word and
        // usually lands on another real one — 109 of 141 for 𐑼𐑼 (77%) and 15
        // of 113 for 𐑦𐑦. A row there would misread inflection as a typo.
        // Those stay with deletion, which prices a genuine stray keystroke.
        //
        // 𐑤𐑤 (17% collisions), 𐑹𐑹 (43%), 𐑰𐑰 (40%), 𐑚𐑚 and 𐑩𐑩 (1 type each,
        // and that type collides) are excluded on the same collision test.
        SpellingCorrectionRule(source: "𐑯𐑯", replacement: "𐑯", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑕𐑕", replacement: "𐑕", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑥𐑥", replacement: "𐑥", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑽𐑽", replacement: "𐑽", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑒𐑒", replacement: "𐑒", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑛𐑛", replacement: "𐑛", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑑𐑑", replacement: "𐑑", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),
        SpellingCorrectionRule(source: "𐑐𐑐", replacement: "𐑐", position: .any, symmetric: false,
                               weight: weightConsonantDoubling),

        // T1 tier. Organizational only — the engine ranks tier-independently.

        // T1 Group A — wrong base vowel before r. One-way ERRORS, not dialect
        // variants: the reverse would rewrite valid 𐑸/𐑹/𐑺/𐑻/𐑽.
        SpellingCorrectionRule(source: "𐑨𐑮", replacement: "𐑸", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑪𐑮", replacement: "𐑹", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑧𐑮", replacement: "𐑺", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑱𐑮", replacement: "𐑺", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑧𐑮", replacement: "𐑻", position: .any, symmetric: false, weight: weightNurseFromDressR), // second valid replacement for 𐑧𐑮
        SpellingCorrectionRule(source: "𐑳𐑮", replacement: "𐑻", position: .any, symmetric: false, weight: weightNurseFromStrutR),
        SpellingCorrectionRule(source: "𐑦𐑮", replacement: "𐑽", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑰𐑮", replacement: "𐑽", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑦𐑼", replacement: "𐑽", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑵𐑮", replacement: "𐑫𐑼", position: .any, symmetric: false),
        // Non-rhotic vs rhotic finals: both real across dialects.
        SpellingCorrectionRule(source: "𐑭", replacement: "𐑸", position: .final, symmetric: true),
        SpellingCorrectionRule(source: "𐑷", replacement: "𐑹", position: .final, symmetric: true),

        // T1 Group B — yod / coalescence
        SpellingCorrectionRule(source: "𐑦𐑵", replacement: "𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑑𐑘", replacement: "𐑗", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑛𐑘", replacement: "𐑡", position: .any, symmetric: true),
        // True /tʃ/,/dʒ/ decompositions: one-way.
        SpellingCorrectionRule(source: "𐑑𐑖", replacement: "𐑗", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑛𐑠", replacement: "𐑡", position: .any, symmetric: false),
        // Yod-dropping: American drops, British keeps; each dict corrects
        // toward its own form, hence symmetric.
        SpellingCorrectionRule(source: "𐑑𐑵", replacement: "𐑑𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑛𐑵", replacement: "𐑛𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑯𐑵", replacement: "𐑯𐑿", position: .any, symmetric: true),

        // T1 Group C — velar nasal
        SpellingCorrectionRule(source: "𐑦𐑯", replacement: "𐑦𐑙", position: .final, symmetric: false),

        // T1 Group D — weak vowel / schwa
        SpellingCorrectionRule(source: "𐑫", replacement: "𐑩", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑧", replacement: "𐑩", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑨", replacement: "𐑩", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑪", replacement: "𐑩", position: .any, symmetric: true),

        // T1 Group E — inflection (one-way epenthesis/reduction)
        SpellingCorrectionRule(source: "𐑧𐑟", replacement: "𐑩𐑟", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑑𐑛", replacement: "𐑑𐑩𐑛", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑛𐑛", replacement: "𐑛𐑩𐑛", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑩𐑛", replacement: "𐑛", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑩𐑟", replacement: "𐑟", position: .final, symmetric: false),

        // T1 Group F — suffixes (one-way spelling-pronunciations)
        SpellingCorrectionRule(source: "𐑰𐑼", replacement: "𐑦𐑼", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑰𐑩𐑕𐑑", replacement: "𐑦𐑩𐑕𐑑", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑕𐑦𐑩𐑯", replacement: "𐑖𐑩𐑯", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑑𐑦𐑩𐑯", replacement: "𐑖𐑩𐑯", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑟𐑦𐑩𐑯", replacement: "𐑠𐑩𐑯", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑖𐑦𐑩𐑯", replacement: "𐑖𐑩𐑯", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑑𐑿𐑼", replacement: "𐑗𐑼", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑑𐑼", replacement: "𐑗𐑼", position: .final, symmetric: false),

        // T1 Group G — silent letters (one-way collapse; substitution forms only)
        SpellingCorrectionRule(source: "𐑢𐑮", replacement: "𐑮", position: .initial, symmetric: false),
        SpellingCorrectionRule(source: "𐑒𐑯", replacement: "𐑯", position: .initial, symmetric: false),

        // T1 Group I — dialect vowel mergers. Symmetric = free dialect
        // conversion; the trie's only edge picks the correct form.
        SpellingCorrectionRule(source: "𐑨", replacement: "𐑭", position: .any, symmetric: true,
                               weight: weightTrapBathConfusion), // trap-bath
        SpellingCorrectionRule(source: "𐑷", replacement: "𐑪", position: .any, symmetric: true), // cot-caught
        // Remaining two triangle edges so 𐑭/𐑪/𐑷 are fully connected.
        SpellingCorrectionRule(source: "𐑭", replacement: "𐑪", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑷", replacement: "𐑭", position: .any, symmetric: true),

        // T2 tier

        // T2 Group A
        SpellingCorrectionRule(source: "𐑹", replacement: "𐑫𐑼", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑾", replacement: "𐑽", position: .any, symmetric: true),

        // T2 Group B — yod
        SpellingCorrectionRule(source: "𐑖𐑵", replacement: "𐑕𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑠𐑵", replacement: "𐑟𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑕𐑵", replacement: "𐑕𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑤𐑵", replacement: "𐑤𐑿", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑔𐑵", replacement: "𐑔𐑿", position: .any, symmetric: true),

        // T2 Group D — syllabic r (guard: after consonant — deferred to walk, like T0 syllabics)
        SpellingCorrectionRule(source: "𐑮", replacement: "𐑼", position: .final, symmetric: false),

        // T2 Group F — suffixes (one-way)
        SpellingCorrectionRule(source: "𐑛𐑿𐑼", replacement: "𐑡𐑼", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑱𐑚𐑩𐑤", replacement: "𐑩𐑚𐑩𐑤", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑦𐑚𐑩𐑤", replacement: "𐑩𐑚𐑩𐑤", position: .final, symmetric: false),

        // T2 Group G — silent letters (one-way)
        SpellingCorrectionRule(source: "𐑥𐑚", replacement: "𐑥", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑥𐑯", replacement: "𐑥", position: .final, symmetric: false),
        SpellingCorrectionRule(source: "𐑕𐑑", replacement: "𐑕", position: .any, symmetric: false,
                               weight: weightSpuriousTAfterS),
        SpellingCorrectionRule(source: "𐑤𐑥", replacement: "𐑥", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑤𐑒", replacement: "𐑒", position: .any, symmetric: false),

        // T2 Group H — diphthong decompositions (one-way)
        SpellingCorrectionRule(source: "𐑧𐑦", replacement: "𐑱", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑭𐑦", replacement: "𐑲", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑨𐑦", replacement: "𐑲", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑷𐑦", replacement: "𐑶", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑪𐑦", replacement: "𐑶", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑭𐑫", replacement: "𐑬", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑨𐑫", replacement: "𐑬", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑩𐑫", replacement: "𐑴", position: .any, symmetric: false),
        SpellingCorrectionRule(source: "𐑧𐑫", replacement: "𐑴", position: .any, symmetric: false),

        // T2 Group I
        SpellingCorrectionRule(source: "𐑓", replacement: "𐑔", position: .any, symmetric: false), // th-fronting
        SpellingCorrectionRule(source: "𐑝", replacement: "𐑞", position: .any, symmetric: false), // th-fronting
        // Shape confusion. Shavian builds its alphabet from a small stroke
        // inventory reused under reflection and rotation, so a pair is not
        // merely similar — one glyph IS the other transformed, and the reader
        // who picks the wrong one has picked a real letter. Measured over the
        // shipped InterAlia glyphs: 𐑐/𐑚, 𐑓/𐑝, 𐑤/𐑮 are 180° rotations (0.86
        // IoU) and 𐑯/𐑥, 𐑧/𐑨, 𐑤/𐑮 are left-right mirrors (0.82–0.91).
        //
        // Priced per pair at its measured knee; see the weight constants.
        SpellingCorrectionRule(source: "𐑯", replacement: "𐑥", position: .any, symmetric: true,
                               weight: weightNasalShapeConfusion),
        SpellingCorrectionRule(source: "𐑧", replacement: "𐑨", position: .any, symmetric: true,
                               weight: weightOpenVowelShapeConfusion),
        SpellingCorrectionRule(source: "𐑐", replacement: "𐑚", position: .any, symmetric: true,
                               weight: weightPlosiveShapeConfusion),
        // 𐑓/𐑝 is left at baseline as the cheapest pair of the five, not as a
        // free one: a second corpus put its cost at 2 demotions flat from 2.0 to
        // 4.0, so no weight buys them back and paying more only loses its own
        // corrections.
        SpellingCorrectionRule(source: "𐑓", replacement: "𐑝", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑤", replacement: "𐑮", position: .any, symmetric: true,
                               weight: weightLiquidShapeConfusion),
        SpellingCorrectionRule(source: "𐑲", replacement: "𐑱", position: .any, symmetric: true),
        SpellingCorrectionRule(source: "𐑧", replacement: "𐑴", position: .any, symmetric: true),

        // Not shape confusion — the pair scores lowest of any considered on
        // every glyph transform. A LINGUISTIC pair: see `weightGooseFootConfusion`.
        SpellingCorrectionRule(source: "𐑵", replacement: "𐑫", position: .any, symmetric: true,
                               weight: weightGooseFootConfusion),

        // Voicing the ear cannot settle; see the weight constants.
        SpellingCorrectionRule(source: "𐑕𐑒", replacement: "𐑕𐑜", position: .any, symmetric: true,
                               weight: weightVelarVoicingAfterS),
        SpellingCorrectionRule(source: "𐑦𐑒𐑕", replacement: "𐑦𐑜𐑟", position: .initial, symmetric: true,
                               weight: weightExPrefixVoicing),
        SpellingCorrectionRule(source: "𐑧𐑒𐑕", replacement: "𐑧𐑜𐑟", position: .initial, symmetric: true,
                               weight: weightExPrefixVoicing),
    ]

    /// Pre-expanded into one-way form — what the correction walk consumes.
    public static let directedRules: [SpellingCorrectionRule] =
        SpellingCorrectionRule.directed(from: rules)
}
