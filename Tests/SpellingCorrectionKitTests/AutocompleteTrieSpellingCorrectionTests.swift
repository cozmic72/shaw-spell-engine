//
//  AutocompleteTrieSpellingCorrectionTests.swift
//  SpellingCorrectionKitTests
//
//  Tests for the corrective trie walk: typed Shavian words containing T0
//  phonetic slips must resolve to correct dictionary words via real trie
//  edges, ranked by frequency discounted per substitution.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct AutocompleteTrieSpellingCorrectionTests {

    /// The scoring formula under test, replicated so assertions show the
    /// arithmetic explicitly:
    ///   score = log(max(freq, floor)) − editWeightSum − lengthPenalty(extraChars)
    ///
    /// The length penalty is QUADRATIC in `extraChars`, so this calls the
    /// production function rather than restating the curve — a replicated
    /// formula that drifted from the real one would assert nothing.
    ///
    /// `separators` is how many of the completed word's characters are
    /// separators, which do NOT count as extra word length: their price was
    /// already paid by the edit that introduced them, so charging the length
    /// penalty as well would double-price the same character.
    private func expectedScore(
        frequency: Int,
        editWeight: Double,
        completedLength: Int,
        typedLength: Int,
        separators: Int = 0
    ) -> Double {
        let floored = max(frequency, AutocompleteTrie.unknownFrequencyFloor)
        let extraChars = max(0, completedLength - separators - typedLength)
        return log(Double(floored))
            - editWeight
            - AutocompleteTrie.lengthPenalty(for: extraChars,
                                             exponent: AutocompleteTrie.latinLengthPenaltyExponent)
    }

    /// Count-based convenience for derivations whose edits all carry the
    /// baseline weight (every default-table rule except the two 𐑻 overrides,
    /// plus adjacency): the weight sum is baseline × count. NOT applicable to
    /// deletions or separator insertions, which carry their own weights — those
    /// assertions use the `editWeight:` overload above and name the constant.
    private func expectedScore(
        frequency: Int,
        substitutions: Int,
        completedLength: Int,
        typedLength: Int,
        separators: Int = 0
    ) -> Double {
        expectedScore(
            frequency: frequency,
            editWeight: SpellingCorrectionRule.baselineWeight * Double(substitutions),
            completedLength: completedLength,
            typedLength: typedLength,
            separators: separators
        )
    }

    private static let correctedCompletionOfOneSubstitution =
        SpellingCorrectionRule.baselineWeight + AutocompleteTrie.correctedCompletionWeight

    /// Build a small trie of CORRECT dictionary words (word is its own
    /// correction, matching the production dictionary which no longer stores
    /// misspellings).
    private func makeTrie(_ words: [(word: String, frequency: Int)]) -> AutocompleteTrie {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: words)
        return trie
    }

    // MARK: - Single literal substitution

    @Test func schwaRSubstitutionCorrectsToDictionaryWord() {
        // Typed 𐑢𐑩𐑮𐑛; rule 𐑩𐑮 → 𐑼 (any position) reaches dictionary 𐑢𐑼𐑛.
        let trie = makeTrie([("𐑢𐑼𐑛", 1000)])

        let results = trie.lookUpUnderIGC("𐑢𐑩𐑮𐑛", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑢𐑼𐑛")
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func multiCharGroupRuleCorrectsVelarNasal() {
        // Typed 𐑕𐑦𐑯𐑜; group rule 𐑯𐑜 → 𐑙 (2 typed chars → 1 trie edge)
        // reaches dictionary 𐑕𐑦𐑙. The sibling rule 𐑯𐑜 → 𐑙𐑜 must die on the
        // missing 𐑜 edge.
        let trie = makeTrie([("𐑕𐑦𐑙", 500)])

        let results = trie.lookUpUnderIGC("𐑕𐑦𐑯𐑜", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑕𐑦𐑙")
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func americanMergerCorrectsHolidays() {
        // User typed 𐑣𐑭𐑤𐑦𐑛𐑱𐑟 (𐑭 where LOT 𐑪 belongs); the American merger
        // rule 𐑭 → 𐑪 (any) reaches dictionary 𐑣𐑪𐑤𐑦𐑛𐑱𐑟 in one substitution.
        let trie = makeTrie([("𐑣𐑪𐑤𐑦𐑛𐑱𐑟", 1000)])

        let results = trie.lookUpUnderIGC("𐑣𐑭𐑤𐑦𐑛𐑱𐑟", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑣𐑪𐑤𐑦𐑛𐑱𐑟"])
        #expect(results.first?.substitutionCount == 1)
    }

    // MARK: - Namer-dot proper-noun correction (zero-penalty dot skip)

    @Test func dotlessMisspelledQueryReachesDottedProperNoun() {
        // Proper nouns are stored WITH their leading namer dot `·` (U+00B7). A
        // user typing the letters dotless AND with a phonetic slip must still
        // reach the dotted entry: the dot skip is FREE (position 0 only, no edit
        // count/weight) and composes with the edit budget for the real slip.
        //
        // Typed dotless 𐑢𐑩𐑮𐑛 (schwa-R slip); rule 𐑩𐑮 → 𐑼 reaches the dotted
        // dictionary proper noun ·𐑢𐑼𐑛 — one penalized substitution atop the
        // free dot skip.
        let trie = makeTrie([("·𐑢𐑼𐑛", 1000)])

        let results = trie.lookUpUnderIGC("𐑢𐑩𐑮𐑛", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["·𐑢𐑼𐑛"])
        // Only the real slip is penalized; the leading-dot skip costs nothing.
        #expect(results.first?.substitutionCount == 1)
    }

    // MARK: - Double letter collapse

    @Test func doubledLetterCollapsesToSingleEdge() {
        // Typed 𐑚𐑧𐑑𐑑; the structural rule consumes both 𐑑s and descends the
        // single-𐑑 edge of dictionary 𐑚𐑧𐑑.
        let trie = makeTrie([("𐑚𐑧𐑑", 400)])

        let results = trie.lookUpUnderIGC("𐑚𐑧𐑑𐑑", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑚𐑧𐑑")
        #expect(results.first?.substitutionCount == 1)
    }

    // MARK: - Ranking

    @Test func higherFrequencyCorrectionRanksFirst() {
        // Typed 𐑚𐑩𐑑 reaches both words with one substitution
        // (𐑩 → 𐑦 and 𐑩 → 𐑳); frequency decides the order.
        let trie = makeTrie([("𐑚𐑦𐑑", 900), ("𐑚𐑳𐑑", 100)])

        let results = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑚𐑦𐑑", "𐑚𐑳𐑑"])
        // Score is log(frequency) minus one substitution penalty; both words
        // are 3 chars long like the typed word, so extraChars = 0.
        // = log(900) − 3.0 ≈ 6.802 − 3.0 = 3.802
        #expect(results.first?.score == expectedScore(
            frequency: 900, substitutions: 1, completedLength: 3, typedLength: 3))
    }

    @Test func fewerSubstitutionsBeatEqualFrequency() {
        // A two-substitution derivation is compared against a one-substitution
        // one, so the typed word must be long enough to afford two edits. Under
        // the length-scaled budget, N = 5 → min(tier 2, N − 1 = 4) = 2, whereas
        // the old three-char fixture would now cap at min(1, 2) = 1 and prune
        // the two-sub candidate. The leading 𐑕𐑕 matches exactly (no edit) and
        // only pads the length. Typed 𐑕𐑕𐑚𐑳𐑑: 𐑕𐑕𐑚𐑩𐑑 needs one substitution
        // (𐑳 → 𐑩), 𐑕𐑕𐑚𐑩𐑛 needs two (𐑳 → 𐑩, then final 𐑑 → 𐑛). Equal
        // frequency, so the cheaper wins.
        let trie = makeTrie([("𐑕𐑕𐑚𐑩𐑑", 500), ("𐑕𐑕𐑚𐑩𐑛", 500)])

        let results = trie.lookUpUnderIGC("𐑕𐑕𐑚𐑳𐑑", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑕𐑕𐑚𐑩𐑑", "𐑕𐑕𐑚𐑩𐑛"])
        #expect(results.map(\.substitutionCount) == [1, 2])
    }

    // MARK: - Substitution count cap

    @Test func pathNeedingThreeSubstitutionsIsPruned() {
        // Typed 𐑳𐑚𐑳𐑚𐑳 (N = 5 → budget min(2, 4) = 2) needs 𐑳 → 𐑩 three
        // times — over the budget of 2.
        let trie = makeTrie([("𐑩𐑚𐑩𐑚𐑩", 500)])

        #expect(trie.lookUpUnderIGC("𐑳𐑚𐑳𐑚𐑳", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    @Test func pathNeedingExactlyTwoSubstitutionsSucceeds() {
        // Same dictionary; typed 𐑳𐑚𐑳𐑚𐑩 (N = 5 → budget 2) needs exactly 2.
        let trie = makeTrie([("𐑩𐑚𐑩𐑚𐑩", 500)])

        let results = trie.lookUpUnderIGC("𐑳𐑚𐑳𐑚𐑩", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑩𐑚𐑩𐑚𐑩"])
        #expect(results.first?.substitutionCount == 2)
    }

    // MARK: - Length-scaled edit budget

    @Test func editBudgetScalesWithWordLengthAndNeverEditsWholeWord() {
        // The tier grows with length (1 / 2 / 3 across the two thresholds),
        // then the hard floor min(tier, N − 1) guarantees at least one typed
        // character survives.
        //   N = 1 → min(1, 0) = 0   (no correction possible)
        //   N = 2 → min(1, 1) = 1
        //   N = 3 → min(1, 2) = 1
        //   N = 4 → min(1, 3) = 1   (tier-1 ceiling)
        //   N = 5 → min(2, 4) = 2
        //   N = 7 → min(2, 6) = 2   (tier-2 ceiling)
        //   N = 8 → min(3, 7) = 3   (tier 3)
        #expect(AutocompleteTrie.editBudget(forWordLength: 1) == 0)
        #expect(AutocompleteTrie.editBudget(forWordLength: 2) == 1)
        #expect(AutocompleteTrie.editBudget(forWordLength: 3) == 1)
        #expect(AutocompleteTrie.editBudget(forWordLength: 4) == 1)
        #expect(AutocompleteTrie.editBudget(forWordLength: 5) == 2)
        #expect(AutocompleteTrie.editBudget(forWordLength: 7) == 2)
        #expect(AutocompleteTrie.editBudget(forWordLength: 8) == 3)

        // The invariant: for every real word length the budget leaves at least
        // one typed character unedited — you can NEVER edit the whole word.
        for wordLength in 1...20 {
            #expect(AutocompleteTrie.editBudget(forWordLength: wordLength) <= wordLength - 1)
        }
    }

    @Test func twoCharacterWordCannotBeFullyDeleted() {
        // A two-character word has budget min(1, 1) = 1: it can afford one
        // deletion but never two, so it can never be deleted down to the root.
        // The old fixed cap of 2 would have let both characters be deleted,
        // landing on the empty prefix and bubbling globally-common words. Here
        // the only surviving one-deletion landing is the prefix 𐑚 — which is
        // not itself in this dictionary and completes to nothing — so nothing
        // spurious is offered, and 𐑞𐑦𐑕 (which shares no reachable path) never
        // surfaces from a root landing.
        let trie = makeTrie([("𐑞𐑦𐑕", 100000)])

        #expect(trie.lookUpUnderIGC("𐑚𐑨", rules: []).corrections.isEmpty)
    }

    @Test func longWordCanNowTakeThreeEdits() {
        // A word of N ≥ 8 gets tier 3 (budget min(3, N − 1) = 3), so a
        // three-substitution correction now succeeds where the old fixed cap of
        // 2 would have pruned it. Typed 𐑳𐑚𐑳𐑚𐑳𐑚𐑳𐑚 (N = 8) needs 𐑳 → 𐑩 four…
        // no: it needs it exactly three times against 𐑩𐑚𐑩𐑚𐑩𐑚𐑳𐑚 (the last
        // 𐑳 already matches). Three penalized subs, exactly the tier-3 budget.
        let trie = makeTrie([("𐑩𐑚𐑩𐑚𐑩𐑚𐑳𐑚", 500)])

        let results = trie.lookUpUnderIGC("𐑳𐑚𐑳𐑚𐑳𐑚𐑳𐑚", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑩𐑚𐑩𐑚𐑩𐑚𐑳𐑚"])
        #expect(results.first?.substitutionCount == 3)
    }

    @Test func threeEditPathIsPrunedOnAShorterWord() {
        // The same three-substitution shape on a shorter word (N = 6 → budget
        // min(2, 5) = 2) is pruned: only long words earn the third edit. Typed
        // 𐑳𐑚𐑳𐑚𐑳𐑚 needs 𐑳 → 𐑩 three times to reach 𐑩𐑚𐑩𐑚𐑩𐑚 — over budget.
        let trie = makeTrie([("𐑩𐑚𐑩𐑚𐑩𐑚", 500)])

        #expect(trie.lookUpUnderIGC("𐑳𐑚𐑳𐑚𐑳𐑚", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    // MARK: - No correction is a valid outcome

    @Test func unreachableWordReturnsEmpty() {
        // Typed 𐑑𐑵𐑒 shares no prefix with 𐑖𐑰 and no rule bridges the gap.
        let trie = makeTrie([("𐑖𐑰", 100)])

        #expect(trie.lookUpUnderIGC("𐑑𐑵𐑒", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    @Test func emptyInputReturnsEmpty() {
        let trie = makeTrie([("𐑖𐑰", 100)])

        #expect(trie.lookUpUnderIGC("", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    // MARK: - The typed word is never its own correction

    @Test func validTypedWordIsNotReturnedViaExactPath() {
        // The zero-substitution exact walk lands on the typed word itself;
        // that is not a correction.
        let trie = makeTrie([("𐑚𐑳𐑑", 100)])

        #expect(trie.lookUpUnderIGC("𐑚𐑳𐑑", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    @Test func ruleRoundTripReproducingInputIsFiltered() {
        // Typed 𐑩𐑩𐑯 CAN be rebuilt with two substitutions (collapse 𐑩𐑩 → 𐑩,
        // then expand final 𐑯 → 𐑩𐑯), yet the result equals the input and must
        // be dropped.
        let trie = makeTrie([("𐑩𐑩𐑯", 300)])

        #expect(trie.lookUpUnderIGC("𐑩𐑩𐑯", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    // MARK: - Position constraints (relative to the whole typed word)

    @Test func finalRuleDoesNotFireMidWord() {
        // 𐑕 → 𐑟 is final-only; typed 𐑕𐑦𐑚 has 𐑕 at the START, so 𐑟𐑦𐑚 must
        // NOT be offered.
        let trie = makeTrie([("𐑟𐑦𐑚", 100)])

        #expect(trie.lookUpUnderIGC("𐑕𐑦𐑚", rules: SpellingCorrectionRules.directedRules).corrections.isEmpty)
    }

    @Test func finalRuleFiresAtWordEnd() {
        // Same rule, 𐑕 genuinely final: typed 𐑚𐑦𐑕 corrects to 𐑚𐑦𐑟.
        let trie = makeTrie([("𐑚𐑦𐑟", 100)])

        let results = trie.lookUpUnderIGC("𐑚𐑦𐑕", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑚𐑦𐑟"])
    }

    @Test func initialRuleOnlyFiresAtWordStart() {
        // The T0 table currently has no .initial rules, so exercise the
        // constraint with an injected rule: 𐑖 → 𐑠 at word start only.
        // Four-character words keep the always-on deletion edit out of the
        // picture: with shorter fixtures, deleting the mismatched character
        // (and a neighbor) lands on a prefix that bubbles the word up
        // regardless of the rule's position constraint.
        let initialRule = SpellingCorrectionRule(
            source: "𐑖", replacement: "𐑠", position: .initial, symmetric: false
        )
        let trie = makeTrie([("𐑠𐑰𐑑𐑒", 100), ("𐑰𐑠𐑑𐑒", 100)])

        let atStart = trie.lookUpUnderIGC("𐑖𐑰𐑑𐑒", rules: [initialRule]).corrections
        let midWord = trie.lookUpUnderIGC("𐑰𐑖𐑑𐑒", rules: [initialRule]).corrections

        #expect(atStart.map(\.word) == ["𐑠𐑰𐑑𐑒"])
        #expect(midWord.isEmpty)
    }

    // MARK: - Deduplication

    @Test func wordReachableByTwoDerivationsIsReturnedOnce() {
        // Typed 𐑦𐑟 reaches 𐑩𐑟 both via the group rule 𐑦𐑟 → 𐑩𐑟 (final) and
        // via 𐑦 → 𐑩 (any) plus an exact 𐑟 — one result, minimum substitutions.
        let trie = makeTrie([("𐑩𐑟", 200)])

        let results = trie.lookUpUnderIGC("𐑦𐑟", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑩𐑟")
        #expect(results.first?.substitutionCount == 1)
    }

    // MARK: - Incomplete-word landings bubble up completions

    @Test func substitutionLandingOnPrefixBubblesUpCompletions() {
        // The user's exact scenario: typed 𐑣𐑭𐑤𐑦𐑛 (American 𐑭 where LOT 𐑪
        // belongs) is no word, and no word starts with it. The merger rule
        // 𐑭 → 𐑪 lands on 𐑣𐑪𐑤𐑦𐑛 — a valid prefix that is NOT itself a word
        // — and that prefix's completions bubble up, each scored by its OWN
        // frequency, so the commoner completion ranks first.
        let trie = makeTrie([("𐑣𐑪𐑤𐑦𐑛𐑱", 900), ("𐑣𐑪𐑤𐑦𐑛𐑱𐑟", 300)])

        let results = trie.lookUpUnderIGC("𐑣𐑭𐑤𐑦𐑛", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑣𐑪𐑤𐑦𐑛𐑱", "𐑣𐑪𐑤𐑦𐑛𐑱𐑟"])
        #expect(results.map(\.substitutionCount) == [1, 1])
        // Typed word is 5 chars. Completions are 6 and 7 chars → extraChars 1
        // and 2. Each completes a corrected landing, so pays the 2.0 charge:
        //   𐑣𐑪𐑤𐑦𐑛𐑱  = log(900) − 3.0 − 2.0 − 0.1·1² ≈ 1.702
        //   𐑣𐑪𐑤𐑦𐑛𐑱𐑟 = log(300) − 3.0 − 2.0 − 0.1·2² ≈ 0.304
        #expect(results.map(\.score) == [
            expectedScore(frequency: 900, editWeight: Self.correctedCompletionOfOneSubstitution,
                          completedLength: 6, typedLength: 5),
            expectedScore(frequency: 300, editWeight: Self.correctedCompletionOfOneSubstitution,
                          completedLength: 7, typedLength: 5),
        ])
    }

    @Test func wordLandingAlsoBubblesItsCompletions() {
        // 𐑢𐑼𐑛 is both a word and a prefix of 𐑢𐑼𐑛𐑟. Landing on it via
        // 𐑩𐑮 → 𐑼 yields the word itself AND its completion, each scored by
        // its own frequency; the completion also pays for completing a
        // corrected landing.
        let trie = makeTrie([("𐑢𐑼𐑛", 1000), ("𐑢𐑼𐑛𐑟", 400)])

        let results = trie.lookUpUnderIGC("𐑢𐑩𐑮𐑛", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑢𐑼𐑛", "𐑢𐑼𐑛𐑟"])
        #expect(results.map(\.substitutionCount) == [1, 1])
        // Typed word is 4 chars. 𐑢𐑼𐑛 (3 chars) and 𐑢𐑼𐑛𐑟 (4 chars) are both
        // ≤ typed length → extraChars 0:
        //   𐑢𐑼𐑛  = log(1000) − 3.0 ≈ 3.908
        //   𐑢𐑼𐑛𐑟 = log(400) − 3.0 − 2.0 ≈ 0.991
        #expect(results.map(\.score) == [
            expectedScore(frequency: 1000, substitutions: 1, completedLength: 3, typedLength: 4),
            expectedScore(frequency: 400, editWeight: Self.correctedCompletionOfOneSubstitution,
                          completedLength: 4, typedLength: 4),
        ])
    }

    @Test func completionReachedWithFewerSubstitutionsRanksFirst() {
        // Compares a one-substitution landing against a two-substitution one, so
        // the typed word must afford two edits: N = 5 → budget min(2, 4) = 2
        // (the old three-char fixture would now cap at 1). The leading 𐑕𐑕
        // matches exactly and only pads the length. Typed 𐑕𐑕𐑚𐑳𐑑 lands on
        // prefix 𐑕𐑕𐑚𐑩𐑑 with one substitution (𐑳 → 𐑩) and on prefix 𐑕𐑕𐑚𐑩𐑛
        // with two (𐑳 → 𐑩, then final 𐑑 → 𐑛). Equal completion frequencies, so
        // the cheaper landing's completion wins.
        let trie = makeTrie([("𐑕𐑕𐑚𐑩𐑑𐑕", 500), ("𐑕𐑕𐑚𐑩𐑛𐑕", 500)])

        let results = trie.lookUpUnderIGC("𐑕𐑕𐑚𐑳𐑑", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑕𐑕𐑚𐑩𐑑𐑕", "𐑕𐑕𐑚𐑩𐑛𐑕"])
        #expect(results.map(\.substitutionCount) == [1, 2])
    }

    @Test func wordReachableDirectlyAndAsCompletionAppearsOnce() {
        // A synthetic deletion rule gives derivations landing on the word
        // 𐑕𐑕𐑩𐑤 (one deletion) AND on the prefix 𐑕𐑕𐑩 (two deletions), which
        // bubbles the same word up as a completion. Both derivations must be
        // reachable, so the typed word is five characters (N = 5 → budget
        // min(2, 4) = 2); the leading 𐑕𐑕 matches exactly and only pads the
        // length. One result, keeping the best (minimum) substitution count.
        let deletion = SpellingCorrectionRule(
            source: "𐑤", replacement: "", position: .any, symmetric: false
        )
        let trie = makeTrie([("𐑕𐑕𐑩𐑤", 600)])

        let results = trie.lookUpUnderIGC("𐑕𐑕𐑩𐑤𐑤", rules: [deletion]).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑕𐑕𐑩𐑤")
        #expect(results.first?.substitutionCount == 1)
        // Typed 𐑕𐑕𐑩𐑤𐑤 (5 chars); result 𐑕𐑕𐑩𐑤 (4 chars) → extraChars 0.
        // = log(600) − 3.0 ≈ 3.397
        #expect(results.first?.score == expectedScore(
            frequency: 600, substitutions: 1, completedLength: 4, typedLength: 5))
    }

    @Test func bubbledCompletionEqualToTypedWordIsExcluded() {
        // A synthetic deletion rule lands the fully-consumed walk on prefix
        // 𐑚𐑩, whose only completion is the typed word itself — never a
        // correction, even when reached as a bubbled completion.
        let deletion = SpellingCorrectionRule(
            source: "𐑛", replacement: "", position: .final, symmetric: false
        )
        let trie = makeTrie([("𐑚𐑩𐑛", 900)])

        #expect(trie.lookUpUnderIGC("𐑚𐑩𐑛", rules: [deletion]).corrections.isEmpty)
    }

    // MARK: - Log-space frequency scoring

    @Test func commonWordViaTwoSubstitutionsOutranksRareWordViaOne() {
        // THE headline behaviour: a large frequency gap can pay for an extra
        // substitution. The two-sub candidate needs a budget of 2, so the typed
        // word is five characters (N = 5 → budget min(2, 4) = 2); the leading
        // 𐑕𐑕 matches exactly and only pads the length. Typed 𐑕𐑕𐑚𐑳𐑑:
        //  - 𐑕𐑕𐑚𐑩𐑑 needs ONE substitution (𐑳 → 𐑩), and is rare (freq 30).
        //  - 𐑕𐑕𐑚𐑩𐑛 needs TWO (𐑳 → 𐑩, then final 𐑑 → 𐑛), very common
        //    (freq 100000).
        // Log-space, subtracting only the substitution penalty (both words are
        // five chars = typed length, so no length penalty):
        //   rare 1-sub:   log(30)  − 3.0·1 ≈ 3.401 − 3.0 = 0.401
        //   common 2-sub: log(100000) − 3.0·2 ≈ 11.513 − 6.0 = 5.513
        // The commoner word (ratio 100000/30 ≈ 3333 ≫ e^3 ≈ 20 for the one
        // extra substitution) decisively wins, exactly as intended.
        let trie = makeTrie([("𐑕𐑕𐑚𐑩𐑑", 30), ("𐑕𐑕𐑚𐑩𐑛", 100000)])

        let results = trie.lookUpUnderIGC("𐑕𐑕𐑚𐑳𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.first?.word == "𐑕𐑕𐑚𐑩𐑛")
        #expect(results.first?.substitutionCount == 2)
        let rare = results.first { $0.word == "𐑕𐑕𐑚𐑩𐑑" }!
        let common = results.first { $0.word == "𐑕𐑕𐑚𐑩𐑛" }!
        #expect(rare.substitutionCount == 1)
        #expect(common.score > rare.score)
    }

    @Test func moderatePenaltyKeepsCloseFrequenciesInSubstitutionOrder() {
        // Counterpart to the headline: when frequencies are close, the extra
        // substitution is NOT worth it. The two-sub candidate must actually be
        // reachable for this comparison to bite, so the typed word is five
        // characters (N = 5 → budget min(2, 4) = 2); the leading 𐑕𐑕 matches
        // exactly and only pads the length. Typed 𐑕𐑕𐑚𐑳𐑑, same shapes as above
        // but near-equal frequencies (both ~500). The 1-sub word must win
        // because e^3 ≈ 20 penalty per substitution swamps a <2× frequency gap:
        //   1-sub freq 500: log(500)  − 3.0 ≈ 6.215 − 3.0 = 3.215
        //   2-sub freq 600: log(600)  − 6.0 ≈ 6.397 − 6.0 = 0.397
        let trie = makeTrie([("𐑕𐑕𐑚𐑩𐑑", 500), ("𐑕𐑕𐑚𐑩𐑛", 600)])

        let results = trie.lookUpUnderIGC("𐑕𐑕𐑚𐑳𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.first?.word == "𐑕𐑕𐑚𐑩𐑑")
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func unknownFrequencyWordIsScoredAtFloorNotBuried() {
        // A freq-0 (uncounted but real) word must score as if its frequency
        // were the floor (2), i.e. log(2), NOT log(0) = −∞. Typed 𐑚𐑩𐑑 → 𐑚𐑦𐑑
        // (freq 0) in one substitution.
        let trie = makeTrie([("𐑚𐑦𐑑", 0)])

        let results = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.first?.word == "𐑚𐑦𐑑")
        // = log(floor=2) − 3.0 ≈ 0.693 − 3.0 = −2.307, finite and above the
        // −∞ that log(0) would give.
        #expect(results.first?.score == expectedScore(
            frequency: 0, substitutions: 1, completedLength: 3, typedLength: 3))
        #expect(results.first!.score.isFinite)
    }

    @Test func unknownFrequencyWordScoresSameAsFloorFrequencyWord() {
        // A freq-0 word and a freq-2 (= floor) word reached the same way must
        // tie exactly, proving the floor is applied inside the log. Both are
        // one substitution from typed 𐑚𐑩𐑑 (𐑩 → 𐑦 and 𐑩 → 𐑳).
        let trie = makeTrie([("𐑚𐑦𐑑", 0), ("𐑚𐑳𐑑", 2)])

        let results = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        let zeroFreq = results.first { $0.word == "𐑚𐑦𐑑" }!
        let floorFreq = results.first { $0.word == "𐑚𐑳𐑑" }!
        #expect(zeroFreq.score == floorFreq.score)
    }

    @Test func unknownFrequencyWordCannotOutrankKnownCommonSameSubstitution() {
        // Even at equal substitution cost, a floored unknown word must sit far
        // below a known-common one — the floor lifts it off −∞ but keeps it
        // low. Typed 𐑚𐑩𐑑: 𐑚𐑦𐑑 (freq 0) and 𐑚𐑳𐑑 (freq 50000), each one sub.
        //   unknown: log(2)     − 3.0 ≈ −2.307
        //   common:  log(50000) − 3.0 ≈ 10.820 − 3.0 = 7.820
        let trie = makeTrie([("𐑚𐑦𐑑", 0), ("𐑚𐑳𐑑", 50000)])

        let results = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.first?.word == "𐑚𐑳𐑑")
        let known = results.first { $0.word == "𐑚𐑳𐑑" }!
        let unknown = results.first { $0.word == "𐑚𐑦𐑑" }!
        #expect(known.score > unknown.score)
    }

    @Test func logScalingProducesSaneOrderAcrossFrequencies() {
        // Three one-substitution corrections from typed 𐑚𐑩𐑑, distinct
        // frequencies. Log is monotonic, so the order is strictly by
        // frequency: 90000 > 900 > 9. All 3 chars → extraChars 0.
        let trie = makeTrie([("𐑚𐑦𐑑", 90000), ("𐑚𐑳𐑑", 900), ("𐑚𐑩𐑛", 9)])

        let results = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.map(\.word) == ["𐑚𐑦𐑑", "𐑚𐑳𐑑", "𐑚𐑩𐑛"])
        // Scores strictly descending, spaced by log-ratios (≈ log(100) ≈ 4.6
        // between each tier).
        #expect(results[0].score > results[1].score)
        #expect(results[1].score > results[2].score)
    }

    /// Exponent 1.0 reproduces the linear penalty exactly — the escape hatch if
    /// the curve turns out to be a mistake, and the check that the shape is a
    /// generalisation rather than a replacement.
    @Test func exponentOneReproducesTheLinearPenalty() {
        for extra in 0...8 {
            let linear = AutocompleteTrie.lengthPenaltyAtOneCharacter * Double(extra)
            let curved = AutocompleteTrie.lengthPenalty(for: extra, exponent: 1.0)
            #expect(abs(curved - linear) < 1e-12,
                    "at \(extra) extra chars: exponent 1.0 gave \(curved), linear is \(linear)")
        }
    }

    /// The curve is superlinear above 1.0 and leaves the FIRST extra character
    /// alone whatever the exponent — that invariance is why the exponent can be
    /// tuned without disturbing the near-distance completions the user relies on.
    @Test func higherExponentCostsMoreOnlyBeyondTheFirstCharacter() {
        for exponent in [1.0, 1.5, 2.0, 3.0] {
            #expect(AutocompleteTrie.lengthPenalty(for: 1, exponent: exponent)
                        == AutocompleteTrie.lengthPenaltyAtOneCharacter)
        }
        #expect(AutocompleteTrie.lengthPenalty(for: 6, exponent: 2.0)
                    > AutocompleteTrie.lengthPenalty(for: 6, exponent: 1.0))
        #expect(AutocompleteTrie.lengthPenalty(for: 0, exponent: 2.0) == 0)
    }

    @Test func lengthPenaltyBreaksTieTowardShorterCompletion() {
        // Two completions of the same landing with EQUAL frequency and equal
        // substitution count; the shorter one wins purely by the length
        // penalty. Typed 𐑣𐑭𐑤𐑦𐑛 (5 chars) lands on prefix 𐑣𐑪𐑤𐑦𐑛 (merger
        // 𐑭 → 𐑪, one sub), bubbling completions 𐑣𐑪𐑤𐑦𐑛𐑱 (6 chars, extraChars
        // 1) and 𐑣𐑪𐑤𐑦𐑛𐑱𐑟 (7 chars, extraChars 2), both freq 500:
        //   6-char: log(500) − 3.0 − 0.1·1 = 6.215 − 3.0 − 0.1 = 3.115
        //   7-char: log(500) − 3.0 − 0.1·2 = 6.215 − 3.0 − 0.2 = 3.015
        let trie = makeTrie([("𐑣𐑪𐑤𐑦𐑛𐑱", 500), ("𐑣𐑪𐑤𐑦𐑛𐑱𐑟", 500)])

        let results = trie.lookUpUnderIGC("𐑣𐑭𐑤𐑦𐑛", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.map(\.word) == ["𐑣𐑪𐑤𐑦𐑛𐑱", "𐑣𐑪𐑤𐑦𐑛𐑱𐑟"])
        #expect(results[0].score > results[1].score)
    }

    // MARK: - Result cap

    @Test func resultsAreCappedAtMaxResultsKeepingBestScores() {
        // Three one-substitution candidates from typed 𐑚𐑩𐑑; the default cap
        // of 2 keeps the two highest-scoring and drops the rarest.
        let trie = makeTrie([("𐑚𐑦𐑑", 900), ("𐑚𐑳𐑑", 100), ("𐑚𐑩𐑛", 500)])

        let capped = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules).corrections
        let uncapped = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 3).corrections

        #expect(capped.map(\.word) == ["𐑚𐑦𐑑", "𐑚𐑩𐑛"])
        #expect(uncapped.map(\.word) == ["𐑚𐑦𐑑", "𐑚𐑩𐑛", "𐑚𐑳𐑑"])
    }

    @Test func halfTypedLigatureOffersLigatureSpelledWord() {
        // THE headline case: typed 𐑐𐑱𐑐𐑩 — the trailing bare 𐑩 becomes 𐑼
        // once the user types 𐑮 — must offer 𐑐𐑱𐑐𐑼 (paper). Zero penalty:
        // substitutionCount is 0 and the score is pure log-frequency (equal
        // lengths, so no length penalty either). The same node is ALSO
        // reachable via the penalized rule 𐑩 → 𐑼 (final); the free
        // derivation must win the dedup.
        let trie = makeTrie([("𐑐𐑱𐑐𐑼", 900)])

        let results = trie.lookUpUnderIGC("𐑐𐑱𐑐𐑩", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑐𐑱𐑐𐑼")
        #expect(results.first?.substitutionCount == 0)
        #expect(results.first?.score == expectedScore(
            frequency: 900, substitutions: 0, completedLength: 4, typedLength: 4))
    }

    @Test func unifiedPoolRanksLigatureAndBareCompletionByFrequency() {
        // THE headline unified-pool case (paper). Dictionary has both a
        // ligature-spelled 𐑐𐑱𐑐𐑼 (paper, common) and a bare-𐑩 completion
        // 𐑐𐑱𐑐𐑩𐑤 (rarer). Typed 𐑐𐑱𐑐𐑩 now yields BOTH in ONE ranked pool:
        //  - 𐑐𐑱𐑐𐑼  via the free half-ligature edge (0 subs, 0 penalty),
        //    reached from the 0-sub landing's ligature completion — score is
        //    pure log-frequency (equal lengths → no length penalty).
        //  - 𐑐𐑱𐑐𐑩𐑤 as a bare completion of the 0-sub exact landing on prefix
        //    𐑐𐑱𐑐𐑩 (0 subs, 0 penalty), one char longer → tiny length penalty.
        // Both zero-penalty, so frequency decides: the common ligature word
        // (900) outranks the rarer bare completion (100), exactly the user's
        // intent — a more-likely completion bubbles up EVEN THOUGH bare-𐑩
        // completions exist. The typed word 𐑐𐑱𐑐𐑩 itself is not returned.
        let trie = makeTrie([("𐑐𐑱𐑐𐑼", 900), ("𐑐𐑱𐑐𐑩𐑤", 100)])

        let results = trie.lookUpUnderIGC("𐑐𐑱𐑐𐑩", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.map(\.word) == ["𐑐𐑱𐑐𐑼", "𐑐𐑱𐑐𐑩𐑤"])
        #expect(results.map(\.substitutionCount) == [0, 0])
        #expect(!results.contains { $0.word == "𐑐𐑱𐑐𐑩" })
        // 𐑐𐑱𐑐𐑼 (4 chars = typed length → extraChars 0): log(900) ≈ 6.802
        // 𐑐𐑱𐑐𐑩𐑤 (5 chars → extraChars 1): log(100) − 0.1 ≈ 4.505
        #expect(results.map(\.score) == [
            expectedScore(frequency: 900, substitutions: 0, completedLength: 4, typedLength: 4),
            expectedScore(frequency: 100, substitutions: 0, completedLength: 5, typedLength: 4),
        ])
    }

    @Test func bareCompletionEntersPoolAtZeroPenalty() {
        // A valid prefix with only bare completions (no ligature seam, no
        // rules firing) now returns those completions from the 0-sub exact
        // landing, scored at pure log-frequency. Typed 𐑖𐑰 is a valid word AND
        // a prefix of 𐑖𐑰𐑟; the completion 𐑖𐑰𐑟 bubbles up at 0 subs, while the
        // typed word 𐑖𐑰 itself is excluded.
        let trie = makeTrie([("𐑖𐑰", 1000), ("𐑖𐑰𐑟", 400)])

        let results = trie.lookUpUnderIGC("𐑖𐑰", rules: []).corrections

        #expect(results.map(\.word) == ["𐑖𐑰𐑟"])
        #expect(results.first?.substitutionCount == 0)
        #expect(!results.contains { $0.word == "𐑖𐑰" })
        // 𐑖𐑰𐑟 (3 chars, typed 2 → extraChars 1): log(400) − 0.1 ≈ 5.891
        #expect(results.first?.score == expectedScore(
            frequency: 400, substitutions: 0, completedLength: 3, typedLength: 2))
    }

    @Test func moreLikelyOneSubWordCanOutrankRareBareCompletion() {
        // The penalty system's whole point: a common word one substitution
        // away beats a rare literal completion. Typed 𐑚𐑩𐑑 (valid prefix of
        // 𐑚𐑩𐑑𐑟). The bare completion 𐑚𐑩𐑑𐑟 is rare (freq 5); a one-sub word
        // 𐑚𐑦𐑑 (𐑩 → 𐑦) is very common (freq 100000). Even paying one
        // substitution penalty the common word wins its slot:
        //   𐑚𐑦𐑑:  log(100000) − 3.0 ≈ 11.513 − 3.0 = 8.513
        //   𐑚𐑩𐑑𐑟: log(5) − 0.1·1 ≈ 1.609 − 0.1 = 1.509
        let trie = makeTrie([("𐑚𐑩𐑑𐑟", 5), ("𐑚𐑦𐑑", 100000)])

        let results = trie.lookUpUnderIGC("𐑚𐑩𐑑", rules: SpellingCorrectionRules.directedRules, maxResults: 5).corrections

        #expect(results.first?.word == "𐑚𐑦𐑑")
        #expect(results.first?.substitutionCount == 1)
        let bare = results.first { $0.word == "𐑚𐑩𐑑𐑟" }!
        let sub = results.first { $0.word == "𐑚𐑦𐑑" }!
        #expect(bare.substitutionCount == 0)
        #expect(sub.score > bare.score)
    }

    @Test func ligatureChainReachesWordsThroughFlattenedClosure() {
        // Trailing 𐑦 builds toward 𐑾 (one keystroke away) AND toward 𐑽
        // (two keystrokes, through the intermediate ligature 𐑾). Each is a
        // SINGLE trie edge from the pre-final node — 𐑽-spelled words have a
        // 𐑽 edge there, not a 𐑾 edge — so the flattened closure reaches
        // both, and this doubles as the multiple-ligatures-per-first-half
        // case. Empty rule set isolates the ligature seam. Both land free
        // (substitutionCount 0); frequency ranks the 𐑽 word first:
        //   𐑓𐑽𐑟 = log(500) − 0.1·1 ≈ 6.115   (bubbled from prefix 𐑓𐑽)
        //   𐑓𐑾  = log(200)        ≈ 5.298   (the word landed on itself)
        let trie = makeTrie([("𐑓𐑽𐑟", 500), ("𐑓𐑾", 200)])

        let results = trie.lookUpUnderIGC("𐑓𐑦", rules: []).corrections

        #expect(results.map(\.word) == ["𐑓𐑽𐑟", "𐑓𐑾"])
        #expect(results.map(\.substitutionCount) == [0, 0])
        #expect(results.map(\.score) == [
            expectedScore(frequency: 500, substitutions: 0, completedLength: 3, typedLength: 2),
            expectedScore(frequency: 200, substitutions: 0, completedLength: 2, typedLength: 2),
        ])
    }

    @Test func variationSelectorFirstHalfResolvesToLigature() {
        // The first half of 𐑻 is 𐑻︀ = U+1047B + U+FE00: one user-perceived
        // Character built from two scalars. Typed 𐑓𐑻︀ must descend the bare
        // 𐑻 (U+1047B) edge of 𐑓𐑻𐑯 (fern) — Character-level matching, so
        // the variation-selector cluster never misses or half-matches.
        let trie = makeTrie([("𐑓\u{1047B}𐑯", 400)])

        let results = trie.lookUpUnderIGC("𐑓\u{1047B}\u{FE00}", rules: []).corrections

        #expect(results.map(\.word) == ["𐑓\u{1047B}𐑯"])
        #expect(results.first?.substitutionCount == 0)
        #expect(results.first?.score == expectedScore(
            frequency: 400, substitutions: 0, completedLength: 3, typedLength: 2))
    }

    @Test func halfLigatureComposesWithFullSubstitutionCap() {
        // Cap exemption: typed 𐑳𐑚𐑳𐑒𐑩 needs 𐑳 → 𐑩 TWICE (the whole cap)
        // and still resolves the trailing 𐑩 through the 𐑼 edge to reach
        // 𐑩𐑚𐑩𐑒𐑼𐑛. If the ligature step counted as a substitution this
        // would be a 3-edit path and die (cf. pathNeedingThreeSubstitutions-
        // IsPruned); instead it lands with substitutionCount 2 — the real
        // substitutions still penalized, the ligature step free.
        let trie = makeTrie([("𐑩𐑚𐑩𐑒𐑼𐑛", 500)])

        let results = trie.lookUpUnderIGC("𐑳𐑚𐑳𐑒𐑩", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑩𐑚𐑩𐑒𐑼𐑛"])
        #expect(results.first?.substitutionCount == 2)
        #expect(results.first?.score == expectedScore(
            frequency: 500,
            editWeight: 2 * SpellingCorrectionRule.baselineWeight + AutocompleteTrie.correctedCompletionWeight,
            completedLength: 6,
            typedLength: 5))
    }

    @Test func halfLigatureDoesNotFireMidWord() {
        // Word-final only: 𐑩 in the MIDDLE of typed 𐑢𐑩𐑛𐑟 is not a
        // half-typed ligature (the next keystroke exists and was not 𐑮), so
        // 𐑢𐑼𐑛𐑟 must not be offered. Empty rule set isolates the seam; the
        // four-character shape keeps the deletion edit from landing on a
        // prefix (by dropping the mismatched and final characters) and
        // bubbling the word up anyway.
        let trie = makeTrie([("𐑢𐑼𐑛𐑟", 300)])

        #expect(trie.lookUpUnderIGC("𐑢𐑩𐑛𐑟", rules: []).corrections.isEmpty)
    }

    @Test func wordReachableFreeViaLigatureAndPenalizedViaRuleReturnsFreeScore() {
        // Typed 𐑢𐑩 reaches the 𐑢𐑼 node both via the free half-ligature
        // descent and via the penalized rule 𐑩 → 𐑼 (final): one result,
        // and the free derivation's score wins the dedup —
        //   log(800) − 0 − 0.1·1 (extra char), no substitution penalty.
        let trie = makeTrie([("𐑢𐑼𐑛", 800)])

        let results = trie.lookUpUnderIGC("𐑢𐑩", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑢𐑼𐑛")
        #expect(results.first?.substitutionCount == 0)
        #expect(results.first?.score == expectedScore(
            frequency: 800, substitutions: 0, completedLength: 3, typedLength: 2))
    }

    // MARK: - Keyboard-adjacency (fat-finger) substitution

    @Test func adjacencySubstitutionCorrectsNeighborKeySlip() {
        // The motivating case: typed 𐑞𐑨𐑕 should correct to 𐑞𐑦𐑕 ("this").
        // 𐑨 and 𐑦 are horizontally adjacent in the Imperial layout but
        // phonetically unrelated, so no rule bridges them — only adjacency
        // does. Empty rule set isolates the adjacency seam.
        let trie = makeTrie([("𐑞𐑦𐑕", 1000)])

        let results = trie.lookUpUnderIGC(
            "𐑞𐑨𐑕",
            rules: [],
            adjacencyNeighbors: ["𐑨": ["𐑦"]]
        ).corrections

        #expect(results.map(\.word) == ["𐑞𐑦𐑕"])
        // A neighbor slip is a NORMAL substitution: penalized once.
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 1000, substitutions: 1, completedLength: 3, typedLength: 3))
    }

    @Test func emptyAdjacencyMapDisablesTheEdit() {
        // With no neighbor map (the Latin provider, and every test that omits
        // it) the adjacency edit never fires, so a neighbor-key slip is not
        // corrected. Empty rule set ensures nothing else bridges 𐑨 → 𐑦; the
        // four-character shape keeps the deletion edit from landing on a
        // prefix (by dropping the mismatched and final characters) and
        // bubbling the word up anyway.
        let trie = makeTrie([("𐑞𐑦𐑕𐑑", 1000)])

        #expect(trie.lookUpUnderIGC("𐑞𐑨𐑕𐑑", rules: []).corrections.isEmpty)
    }

    @Test func adjacencySubstitutionCountsTowardTheCap() {
        // Two neighbor slips are allowed (the cap is 2); a third is pruned.
        // Typed 𐑨𐑚𐑨𐑚𐑨 with 𐑨 ↔ 𐑦 needs three adjacency subs to reach
        // 𐑦𐑚𐑦𐑚𐑦 — over the cap.
        let trie = makeTrie([("𐑦𐑚𐑦𐑚𐑦", 500)])

        #expect(trie.lookUpUnderIGC(
            "𐑨𐑚𐑨𐑚𐑨",
            rules: [],
            adjacencyNeighbors: ["𐑨": ["𐑦"]]
        ).corrections.isEmpty)
    }

    @Test func adjacencyComposesWithRuleSubstitutionUnderSharedCap() {
        // One rule sub + one adjacency sub = 2, so the typed word must afford a
        // budget of 2: N = 5 → min(2, 4) = 2 (the old three-char fixture would
        // now cap at 1 and prune the two-sub path). The leading 𐑕𐑕 matches
        // exactly and only pads the length. Typed 𐑕𐑕𐑚𐑳𐑨: rule 𐑳 → 𐑩 (any)
        // fixes the first slip, adjacency 𐑨 → 𐑦 the second, reaching 𐑕𐑕𐑚𐑩𐑦.
        // Both count, so substitutionCount is 2.
        let trie = makeTrie([("𐑕𐑕𐑚𐑩𐑦", 500)])

        let results = trie.lookUpUnderIGC(
            "𐑕𐑕𐑚𐑳𐑨",
            rules: SpellingCorrectionRules.directedRules,
            adjacencyNeighbors: ["𐑨": ["𐑦"]]
        ).corrections

        #expect(results.map(\.word) == ["𐑕𐑕𐑚𐑩𐑦"])
        #expect(results.first?.substitutionCount == 2)
    }

    @Test func adjacencyAndPhoneticRuleForSamePairDedupToOneResult() {
        // If a pair is BOTH a phonetic rule and a keyboard neighbor, the word
        // is reached by two derivations at equal cost. Dedup by word node
        // keeps it once at the minimum substitution count. Injected rule
        // 𐑨 → 𐑦 (any) mirrors the adjacency pair 𐑨 ↔ 𐑦.
        let coincidentRule = SpellingCorrectionRule(
            source: "𐑨", replacement: "𐑦", position: .any, symmetric: false
        )
        let trie = makeTrie([("𐑞𐑦𐑕", 1000)])

        let results = trie.lookUpUnderIGC(
            "𐑞𐑨𐑕",
            rules: [coincidentRule],
            adjacencyNeighbors: ["𐑨": ["𐑦"]]
        ).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑞𐑦𐑕")
        #expect(results.first?.substitutionCount == 1)
    }

    // MARK: - Deletion (extra typed character)
    //
    // The user typed an EXTRA character — a doubled key or a stray finger.
    // The walk corrects it by consuming the character WITHOUT advancing the
    // trie (the skip-input transition of a Levenshtein automaton). A deletion
    // is a NORMAL error: it counts toward the substitution cap and incurs the
    // substitution penalty, exactly like a rule or adjacency substitution.

    @Test func deletionCorrectsExtraDoubledCharacter() {
        // THE headline case: typed 𐑑𐑣𐑣𐑦𐑕 has an extra 𐑣 for 𐑑𐑣𐑦𐑕;
        // deleting either 𐑣 lands the walk back on the dictionary path.
        // Empty rule set isolates the deletion edit (a collapse rule would
        // also reach this word — see the dedup test below).
        let trie = makeTrie([("𐑑𐑣𐑦𐑕", 1000)])

        let results = trie.lookUpUnderIGC("𐑑𐑣𐑣𐑦𐑕", rules: []).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑑𐑣𐑦𐑕")
        #expect(results.first?.substitutionCount == 1)
        // Penalized by deletion's OWN weight — heavier than the rule baseline,
        // so this cannot use the count-based helper: log(1000) −
        // deletionEditWeight, no length penalty (the corrected word is shorter
        // than what was typed).
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.deletionEditWeight,
            completedLength: 4,
            typedLength: 5))
    }

    @Test func deletionCorrectsStrayNonDoubledCharacter() {
        // General deletion is broader than the doubled-key case: the stray 𐑮
        // in typed 𐑚𐑧𐑮𐑑 doubles nothing (no collapse rule can touch it),
        // yet deleting it reaches 𐑚𐑧𐑑.
        let trie = makeTrie([("𐑚𐑧𐑑", 400)])

        let results = trie.lookUpUnderIGC("𐑚𐑧𐑮𐑑", rules: []).corrections

        #expect(results.map(\.word) == ["𐑚𐑧𐑑"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 400,
            editWeight: AutocompleteTrie.deletionEditWeight,
            completedLength: 3,
            typedLength: 4))
    }

    @Test func deletionLosesToASubstitutionThatKeepsEveryTypedCharacter() {
        // THE case this weight exists for. Typed 𐑚𐑧𐑮 is one edit from BOTH
        // 𐑚𐑧 (delete the 𐑮 — throw a keystroke away) and 𐑚𐑧𐑑 (substitute
        // it — reinterpret the keystroke). The user typed three characters and
        // meant three characters, so the substitution is the better reading
        // even though 𐑚𐑧 is the commoner word.
        //
        // Under the old baseline-weight deletion the two derivations cost the
        // same and raw frequency decided, handing the auto-applied slot to the
        // shortening. Deletion being the heaviest class is what reverses that.
        // Asserting the ORDER (not the absence of 𐑚𐑧, which legitimately
        // remains in the pool) is the observable.
        let trie = makeTrie([("𐑚𐑧", 5000), ("𐑚𐑧𐑑", 400)])
        let substitution = SpellingCorrectionRule(
            source: "𐑮", replacement: "𐑑", position: .any, symmetric: false)

        let results = trie.lookUpUnderIGC("𐑚𐑧𐑮", rules: [substitution]).corrections

        #expect(results.first?.word == "𐑚𐑧𐑑",
                "the substitution keeps all three typed characters and must win; got \(results.map(\.word))")
        #expect(results.first?.score == expectedScore(
            frequency: 400,
            editWeight: SpellingCorrectionRule.baselineWeight,
            completedLength: 3,
            typedLength: 3))
        // The frequency gap the heavy weight had to overcome: log(5000) −
        // log(400) ≈ 2.53 nats, which a baseline-cost deletion could not.
        #expect(log(5000.0) - log(400.0)
                < AutocompleteTrie.deletionEditWeight - SpellingCorrectionRule.baselineWeight,
                "the weight gap must exceed the frequency gap for this ordering to hold")
    }

    @Test func deletionStillFixesAStrayCharacterWithNoRivalDerivation() {
        // The other direction: deletion must remain a WORKING correction, not
        // just an expensive one. The stray 𐑮 in 𐑚𐑧𐑮𐑑 doubles nothing and no
        // rule reaches 𐑚𐑧𐑑 from it, so deletion is the only route — the
        // stray-finger class, which is deletion's genuine contribution and a
        // near-total one: deletion is the only transition that consumes an extra
        // typed character, so with it disabled the intended word is usually not
        // reachable at all rather than merely outranked (measured over the
        // shipped Latin trie: reachable anywhere in a 500-deep pool for 12 of
        // 300 stray cases with deletion off, 300 of 300 at the shipped weight).
        // Reachability is gated by edit COUNT, never by weight, so a heavier
        // deletion cannot remove this fix.
        let trie = makeTrie([("𐑚𐑧𐑑", 400)])

        let results = trie.lookUpUnderIGC("𐑚𐑧𐑮𐑑", rules: []).corrections

        #expect(results.map(\.word) == ["𐑚𐑧𐑑"])
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func twoDeletionsAreAllowedAtTheCap() {
        // Two stray characters cost the whole cap of 2 and still succeed.
        let trie = makeTrie([("𐑚𐑧𐑑", 400)])

        let results = trie.lookUpUnderIGC("𐑚𐑮𐑧𐑮𐑑", rules: []).corrections

        #expect(results.map(\.word) == ["𐑚𐑧𐑑"])
        #expect(results.first?.substitutionCount == 2)
    }

    @Test func pathNeedingThreeDeletionsIsPruned() {
        // A third stray character is over the cap: no path can consume all
        // six typed characters, so there is no landing and nothing is
        // offered (cf. pathNeedingThreeSubstitutionsIsPruned).
        let trie = makeTrie([("𐑚𐑧𐑑", 400)])

        #expect(trie.lookUpUnderIGC("𐑚𐑮𐑧𐑮𐑑𐑮", rules: []).corrections.isEmpty)
    }

    @Test func deletionComposesWithRuleSubstitutionUnderSharedCap() {
        // One deletion + one rule substitution = 2, exactly at the cap.
        // Typed 𐑢𐑮𐑩𐑮𐑛: deleting the stray first 𐑮 re-exposes 𐑩𐑮, which
        // the rule 𐑩𐑮 → 𐑼 then rewrites to reach 𐑢𐑼𐑛. Both edits count and
        // both are penalized.
        let trie = makeTrie([("𐑢𐑼𐑛", 1000)])

        let results = trie.lookUpUnderIGC("𐑢𐑮𐑩𐑮𐑛", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑢𐑼𐑛"])
        #expect(results.first?.substitutionCount == 2)
        // The two edits carry DIFFERENT weights — deletion's own, plus the
        // rule's baseline — which is precisely why the count-based helper does
        // not apply here.
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.deletionEditWeight
                + SpellingCorrectionRule.baselineWeight,
            completedLength: 3,
            typedLength: 5))
    }

    @Test func doubledKeyReachableViaDeletionAndCollapseRuleAppearsOnce() {
        // Typed 𐑚𐑧𐑑𐑑 reaches 𐑚𐑧𐑑 BOTH via the injected collapse rule AND
        // via deleting either 𐑑 — every
        // derivation costs one edit. Dedup by word node keeps one result, and
        // the exact score proves the penalty was applied once, not stacked per
        // derivation.
        //
        // The score also pins WHICH derivation survives the min-merge. Since
        // deletion is the heaviest edit class, the 𐑑𐑑 collapse row is
        // strictly cheaper, so the reported score must be the ROW's — a
        // deletion-weighted score here would mean the min-merge kept the worse
        // path. This is the doubled-key redundancy that justifies the heavy
        // deletion weight: raising it does not cost this correction anything,
        // because the row reaches it independently.
        //
        // The row carries `weightConsonantDoubling`, not the baseline: a
        // doubled letter is rarely audible, so it is a likelier slip than a
        // random letter error. Previously this was a single generic rule
        // collapsing ANY doubled letter at the baseline weight.
        let trie = makeTrie([("𐑚𐑧𐑑", 400)])

        let results = trie.lookUpUnderIGC("𐑚𐑧𐑑𐑑", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑚𐑧𐑑")
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 400,
            editWeight: SpellingCorrectionRules.weightConsonantDoubling,
            completedLength: 3, typedLength: 4))
        #expect(SpellingCorrectionRules.weightConsonantDoubling
                    < AutocompleteTrie.deletionEditWeight,
                "the collapse row must be the cheaper of the two derivations")
    }

    @Test func oneCharacterInputCannotBeDeletedToTheRoot() {
        // Boundary, under the length-scaled budget: a one-character input has
        // budget min(tier 1, N − 1 = 0) = 0, so NO penalized edit fires. The
        // old degeneracy — deleting the sole character to land on the root and
        // bubble the globally-commonest words — is now impossible by invariant
        // (budget ≤ N − 1 means at least one typed character always survives).
        // With no rule to bridge 𐑳 to 𐑖𐑰 and no edit budget, nothing is
        // offered.
        let trie = makeTrie([("𐑖𐑰", 100)])

        #expect(trie.lookUpUnderIGC("𐑳", rules: []).corrections.isEmpty)
    }

    // MARK: - Separator insertion (omitted apostrophe)
    //
    // The user OMITTED a separator the dictionary spells (`dont` for `don't`).
    // The walk descends the separator edge and then requires the typed
    // character to match an edge BEYOND it, so the insertion and the match it
    // unblocks are ONE atomic transition: the trie advances two edges while
    // the input advances one. It is a normal penalized edit — one edit against
    // the budget — but carries its own low `separatorInsertionEditWeight`
    // rather than the rule baseline.
    //
    // These tests use Latin words: the apostrophe is a Latin-only phenomenon
    // (the shipped Shavian dictionary contains no apostrophes at all, since
    // Shavian collapses `its`/`it's` to 𐑦𐑑𐑕), so this transition is inert
    // for Shavian by data rather than by a script check.

    /// A curly apostrophe resolves exactly as the ASCII one does.
    ///
    /// The dictionaries spell contractions with U+0027, but Apple's keyboard
    /// emits U+2019 and Word and Pages substitute smart quotes, so text
    /// arriving from another app usually carries a character the trie has no
    /// edge for. Before the fold, `don’t` reported `isValidWord == false` while
    /// `don't` reported true — and since validity gates auto-correction, the
    /// engine would then "correct" a correctly-spelled word.
    @Test func curlyApostropheResolvesAsTheAsciiFormDoes() {
        let trie = makeTrie([("don't", 1000), ("it's", 900), ("we're", 800)])
        for ascii in ["don't", "it's", "we're"] {
            let curly = ascii.replacingOccurrences(of: "'", with: "\u{2019}")
            #expect(trie.suggestions(for: curly).isValidWord,
                    "\(curly) must be valid, as \(ascii) is")
            #expect(trie.suggestions(for: ascii).isValidWord)
        }
        // Every variant folded, not just U+2019.
        for variant in AutocompleteTrie.foldedApostrophes {
            let word = "don\(variant)t"
            #expect(trie.suggestions(for: word).isValidWord,
                    "\(word) must fold to don't")
        }
    }

    /// FOLD TO FIND, RESTORE TO ANSWER: a correction comes back in the
    /// apostrophe style the user typed.
    ///
    /// This test previously asserted the opposite — that a returned word never
    /// contains a folded variant — which was true of the implementation
    /// (candidates are rebuilt from trie nodes, so they carry U+0027) but wrong
    /// as behaviour. Handing ASCII to someone writing in smart quotes swaps one
    /// character of their document to a style they are not using.
    @Test func aCorrectionComesBackInTheApostropheStyleTheUserTyped() {
        let trie = makeTrie([("don't", 1000), ("don't-know", 500)])

        // Typed smart -> answered smart, with no ASCII apostrophe left behind.
        let curly = trie.lookUpUnderIGC("don\u{2019}", rules: []).corrections
        #expect(!curly.isEmpty, "the curly form must reach the entry at all")
        #expect(curly.contains { $0.word.contains("\u{2019}") },
                "at least one correction must carry the user's apostrophe; got \(curly.map(\.word))")
        for correction in curly {
            #expect(!correction.word.contains("'"),
                    "\(correction.word) must not hand back an ASCII apostrophe")
        }

        // Typed ASCII -> answered ASCII. The dictionary's own spelling stands.
        let ascii = trie.lookUpUnderIGC("don", rules: []).corrections
        for correction in ascii {
            for variant in AutocompleteTrie.foldedApostrophes {
                #expect(!correction.word.contains(variant),
                        "\(correction.word) must stay ASCII when the user typed ASCII")
            }
        }
    }

    /// Every folded variant round-trips, not just U+2019.
    @Test func everyFoldedVariantIsRestoredNotJustTheCommonOne() {
        let trie = makeTrie([("don't", 1000)])
        for variant in AutocompleteTrie.foldedApostrophes {
            let results = trie.lookUpUnderIGC("don\(variant)", rules: []).corrections
            #expect(results.contains { $0.word.contains(variant) },
                    "typing \(variant) must answer with \(variant); got \(results.map(\.word))")
        }
    }

    /// An inserted apostrophe the user never typed stays ASCII.
    ///
    /// `dont` -> `don't` adds a character the user did not supply, so there is
    /// no style of theirs to honour and the dictionary's own spelling is right.
    @Test func anApostropheTheUserNeverTypedStaysAscii() {
        let trie = makeTrie([("don't", 1000)])
        let results = trie.lookUpUnderIGC("dont", rules: []).corrections
        #expect(results.contains { $0.word == "don't" },
                "dont must still reach don't; got \(results.map(\.word))")
        for correction in results {
            for variant in AutocompleteTrie.foldedApostrophes {
                #expect(!correction.word.contains(variant))
            }
        }
    }

    /// `exactMatches` folds like the rest of the result, and restores like it.
    ///
    /// The third field of `LookupResult` was computed on the caller's RAW
    /// string while `corrections` and `isValidWord` came from the folded walk,
    /// so `don’t` answered `[]` where `don't` answered `["don't"]`. The live
    /// cost is canonical casing: the provider resolves `i’m` to `I’m` only by
    /// finding the stored entry these letters spell, so a smart-quote typist
    /// got no capital.
    @Test func exactMatchesFoldTheQueryAndRestoreTheAnswer() {
        let trie = makeTrie([("I'm", 1000), ("don't", 900)])

        for variant in AutocompleteTrie.foldedApostrophes {
            let curly = trie.lookUpUnderIGC("i\(variant)m", rules: []).exactMatches.map(\.word)
            #expect(curly == ["I\(variant)m"],
                    "typing \(variant) must reach the stored entry and answer in \(variant); got \(curly)")
            #expect(!curly.contains { $0.contains("'") },
                    "an ASCII apostrophe would replace the user's own; got \(curly)")
        }

        // Typed ASCII -> answered ASCII. The dictionary's own spelling stands.
        #expect(trie.lookUpUnderIGC("i'm", rules: []).exactMatches.map(\.word) == ["I'm"])
        #expect(trie.lookUpUnderIGC("don't", rules: []).exactMatches.map(\.word) == ["don't"])

        // Letters that spell no entry stay empty rather than inventing one.
        #expect(trie.lookUpUnderIGC("zyx\u{2019}q", rules: []).exactMatches.isEmpty)
    }

    /// The prime is NOT an apostrophe. U+2032 means feet, minutes or arcs, so
    /// folding it would make `6′` a word fragment; U+0060 and U+00B4 are
    /// diacritics that merely look apostrophe-ish.
    @Test func measurementAndDiacriticMarksAreNotFolded() {
        for excluded: Character in ["\u{2032}", "\u{0060}", "\u{00B4}"] {
            #expect(!AutocompleteTrie.foldedApostrophes.contains(excluded),
                    "\(excluded) must not be folded to an apostrophe")
        }
    }

    @Test func separatorInsertionRecoversAnOmittedApostrophe() {
        // THE headline case: typed "dont" omits the apostrophe of "don't".
        // Empty rule set isolates the insertion edit.
        let trie = makeTrie([("don't", 1000)])

        let results = trie.lookUpUnderIGC("dont", rules: []).corrections

        #expect(results.map(\.word) == ["don't"])
        #expect(results.first?.substitutionCount == 1)
        // One edit at the separator weight, not the rule baseline. The
        // completed word is one character longer, but that character IS the
        // separator, which does not count as extra word length — so no length
        // penalty applies.
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.separatorInsertionEditWeight,
            completedLength: 5,
            typedLength: 4,
            separators: 1))
    }

    @Test func separatorInsertionIsCheaperThanTheRuleBaseline() {
        // "Make it cheap" is the point of the patch: an omitted apostrophe must
        // cost strictly less than mistyping a letter, so a contraction is not
        // buried under every baseline-weight alternative. Pinned against the
        // baseline so retuning either constant cannot silently invert them.
        #expect(AutocompleteTrie.separatorInsertionEditWeight
                < SpellingCorrectionRule.baselineWeight)
    }

    @Test func separatorInsertionFiresMidWordNotOnlyBeforeTheLastCharacter() {
        // The transition is position-general: the omitted separator sits three
        // characters from the end of "y'know", not adjacent to the word end.
        let trie = makeTrie([("y'know", 500)])

        #expect(trie.lookUpUnderIGC("yknow", rules: []).corrections.map(\.word) == ["y'know"])
    }

    @Test func separatorInsertionRequiresTheTypedCharacterToContinuePastIt() {
        // The insertion must PAY FOR ITSELF: it fires only when the typed
        // character matches an edge BEYOND the separator. Here the character at
        // the omission point is "x", and the only edge past the apostrophe is
        // "t", so the transition must refuse.
        //
        // The word is still REACHED, but by a different and more expensive
        // route, and the cost is what this test pins. Deleting the unmatched
        // "x" lands on the "don" prefix, whose precomputed completions include
        // "don'tx" — landings bubble their completions regardless of this
        // transition — so asserting absence is impossible here. The
        // DERIVATION COST is the observable: the deletion route costs
        // `deletionEditWeight` plus the charge for completing a corrected
        // landing, whereas a speculative insertion that landed past the
        // apostrophe without a matching continuation would have cost only
        // `separatorInsertionEditWeight` and produced a visibly higher score.
        // Seeing the deletion's price proves the insertion refused to fire.
        let trie = makeTrie([("don'tx", 1000)])

        let results = trie.lookUpUnderIGC("donx", rules: []).corrections

        #expect(results.map(\.word) == ["don'tx"])
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.deletionEditWeight + AutocompleteTrie.correctedCompletionWeight,
            completedLength: 6,
            typedLength: 4,
            separators: 1))
    }

    @Test func separatorInsertionFiresWhenTheTypedCharacterDoesContinuePastIt() {
        // The positive twin of the test above, over the SAME trie shape: swap
        // the unmatched "x" for the "t" that really does follow the apostrophe
        // and the transition fires, landing past the separator and bubbling the
        // completion. Together these two pin the pay-for-itself guard as the
        // only thing separating the two outcomes.
        let trie = makeTrie([("don'tx", 1000)])

        #expect(trie.lookUpUnderIGC("dont", rules: []).corrections.map(\.word) == ["don'tx"])
    }

    @Test func separatorInsertionDoesNotFireWhenTheUserTypedTheSeparator() {
        // The user DID type the apostrophe, so ordinary exact match handles it
        // and the word is not a correction of itself. Inserting a second
        // apostrophe is not a missing-separator correction, so nothing is
        // offered for the exactly-typed word.
        let trie = makeTrie([("don't", 1000)])

        #expect(trie.lookUpUnderIGC("don't", rules: []).corrections.isEmpty)
    }

    @Test func separatorInsertionCountsAgainstTheEditBudget() {
        // A length-4 input has budget min(tier 1, N − 1 = 3) = 1, so the
        // insertion consumes the WHOLE budget: "dnt" would need the insertion
        // plus a second edit for the missing "o", which the budget forbids.
        // This pins that the insertion is budget-gated like any other edit —
        // it buys no extra reachability by being cheap.
        let trie = makeTrie([("don't", 1000)])

        #expect(trie.lookUpUnderIGC("dnt", rules: []).corrections.isEmpty)
    }

    @Test func separatorInsertionComposesWithAnotherEditWhenTheBudgetAllows() {
        // A longer input has the headroom the previous test lacked: "shouldnt"
        // is 8 characters (budget 3), so the insertion can compose with a
        // deletion of the stray "x" and still land.
        let trie = makeTrie([("shouldn't", 1000)])

        let results = trie.lookUpUnderIGC("shouldxnt", rules: []).corrections

        #expect(results.map(\.word) == ["shouldn't"])
        // Two edits: one deletion at the baseline weight, one separator
        // insertion at its own cheaper weight.
        #expect(results.first?.substitutionCount == 2)
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.deletionEditWeight
                + AutocompleteTrie.separatorInsertionEditWeight,
            completedLength: 9,
            typedLength: 9))
    }

    @Test func separatorInsertionKeepsTheCheapestDerivationWhenPathsConverge() {
        // Dedup by landing node must keep the LOWEST-WEIGHT derivation. Typed
        // "dont" reaches "don't" by separator insertion (weight 1.0); a
        // contrived t → 't rule reaches the same node at the baseline 3.0. The
        // min-merge must report the cheap insertion, not the expensive rule.
        let trie = makeTrie([("don't", 1000)])
        let expensiveRule = SpellingCorrectionRule(
            source: "t", replacement: "'t", position: .any, symmetric: false)

        let results = trie.lookUpUnderIGC("dont", rules: [expensiveRule]).corrections

        #expect(results.map(\.word) == ["don't"])
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.separatorInsertionEditWeight,
            completedLength: 5,
            typedLength: 4,
            separators: 1))
    }

    @Test func separatorInsertionReachesACapitalizedEntryFromLowercaseInput() {
        // The continuation past the separator is matched case-INSENSITIVELY,
        // like the exact-match descent, so a typed lowercase letter still
        // reaches a canonically-capitalized entry ("O'Brien").
        let trie = makeTrie([("O'Brien", 300)])

        #expect(trie.lookUpUnderIGC("Obrien", rules: []).corrections.map(\.word) == ["O'Brien"])
    }

    @Test func separatorInsertionDoesNotFireWithoutASeparatorEdge() {
        // No apostrophe anywhere in the trie: the transition's first guard
        // fails at every position, so a plain word is untouched by it.
        let trie = makeTrie([("dont", 1000), ("done", 900)])

        // "dont" is a word here, so it is never its own correction; only the
        // ordinary one-edit alternative is offered.
        let words = trie.lookUpUnderIGC("dont", rules: []).corrections.map { $0.word }
        #expect(!words.contains("dont"))
    }

    // MARK: - Separator insertion: hyphen and space
    //
    // The apostrophe tests above pin the MECHANISM; these pin that hyphen and
    // space ride the same transition. Nothing in the walk changed to admit them
    // — they simply joined `insertableSeparators` — so the tests here are about
    // reachability and cost parity, not about new machinery.
    //
    // Unlike the apostrophe, the hyphen is populated in BOTH scripts (5983
    // Latin, 6166 Shavian entries), so it is covered in Shavian too. Space is
    // Latin-only in the shipped data (599 entries, zero in either Shavian
    // dictionary), exactly as the apostrophe is.

    @Test func separatorInsertionRecoversAnOmittedHyphen() {
        // The hyphen twin of `separatorInsertionRecoversAnOmittedApostrophe`.
        let trie = makeTrie([("right-hand", 1633)])

        let results = trie.lookUpUnderIGC("righthand", rules: []).corrections

        #expect(results.map(\.word) == ["right-hand"])
        #expect(results.first?.substitutionCount == 1)
        // Same weight as any other separator — one shared constant.
        #expect(results.first?.score == expectedScore(
            frequency: 1633,
            editWeight: AutocompleteTrie.separatorInsertionEditWeight,
            completedLength: 10,
            typedLength: 9,
            separators: 1))
    }

    @Test func separatorInsertionRecoversAnOmittedSpace() {
        // The multi-word case: a space-bearing entry lives under ONE trie key,
        // so the same atomic pairing reaches it. This is the only separator
        // whose insertion visibly splits the reading into two words, and it
        // still needs no root re-entry precisely because the entry is one key.
        let trie = makeTrie([("vice versa", 400)])

        let results = trie.lookUpUnderIGC("viceversa", rules: []).corrections

        #expect(results.map(\.word) == ["vice versa"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 400,
            editWeight: AutocompleteTrie.separatorInsertionEditWeight,
            completedLength: 10,
            typedLength: 9,
            separators: 1))
    }

    @Test func separatorInsertionRecoversAnOmittedHyphenInShavian() {
        // Hyphens are the one separator class well populated in BOTH scripts,
        // so the transition is live for Shavian rather than inert as the
        // apostrophe and space are. 𐑮𐑲𐑑𐑣𐑨𐑯𐑛 → 𐑮𐑲𐑑-𐑣𐑨𐑯𐑛 (`right-hand`).
        let trie = makeTrie([("𐑮𐑲𐑑-𐑣𐑨𐑯𐑛", 1633)])

        #expect(trie.lookUpUnderIGC("𐑮𐑲𐑑𐑣𐑨𐑯𐑛", rules: []).corrections.map(\.word)
                == ["𐑮𐑲𐑑-𐑣𐑨𐑯𐑛"])
    }

    @Test func everySeparatorCostsTheSameSingleWeight() {
        // One weight for all three, by design (see
        // `separatorInsertionEditWeight`): 96% of separator-bearing entries have
        // a joined form that is not itself a word, so the weight cannot cost
        // correctness there, and the homograph tail is not something a weight in
        // this region should be tuned against. Pinned so that splitting the
        // constant per character becomes a visible decision rather than a drift.
        let apostrophe = makeTrie([("don't", 1000)]).lookUpUnderIGC("dont", rules: []).corrections
        let hyphen = makeTrie([("don-t", 1000)]).lookUpUnderIGC("dont", rules: []).corrections
        let space = makeTrie([("don t", 1000)]).lookUpUnderIGC("dont", rules: []).corrections

        #expect(apostrophe.first?.score == hyphen.first?.score)
        #expect(hyphen.first?.score == space.first?.score)
        #expect(apostrophe.first?.substitutionCount == 1)
    }

    @Test func separatorInsertionIsTheCheapestEditClass() {
        // The user's stated goal for this patch: the walk should reach for a
        // separator long before it reaches for discarding a keystroke. Pinned
        // against BOTH neighbours so retuning any of the three cannot silently
        // reorder them.
        #expect(AutocompleteTrie.separatorInsertionEditWeight
                < SpellingCorrectionRule.baselineWeight)
        #expect(AutocompleteTrie.separatorInsertionEditWeight
                < AutocompleteTrie.deletionEditWeight)
    }

    @Test func hyphenInsertionStillRequiresTheTypedCharacterToContinuePastIt() {
        // The pay-for-itself guard is a property of the transition, not of the
        // apostrophe: a hyphen edge that leads nowhere the typed character can
        // follow must not be descended speculatively. At the omission point the
        // typed character is "h" and the only edge past the hyphen is "t", so
        // the insertion must refuse.
        //
        // Here absence IS the observable, unlike the apostrophe twin. A
        // speculative insertion would land past the hyphen and reach
        // "right-tand" for ONE cheap edit; without it the word is unreachable
        // at any cost, because no other transition can lengthen the input —
        // deletion only shortens, and "righthand" minus its "h" is "rightand",
        // not "right-tand". So an empty result proves the refusal outright.
        let trie = makeTrie([("right-tand", 1000)])

        #expect(trie.lookUpUnderIGC("righthand", rules: []).corrections.isEmpty)
    }

    @Test func typedHyphenIsRemovedAtTheCheapSeparatorWeightNotTheDeletionWeight() {
        // DIRECTED CHANGE. This test previously pinned the ABSENCE of separator
        // removal: it asserted `right-hand` reached `righthand` only by ordinary
        // deletion, at `deletionEditWeight` (6.0), precisely so that a later
        // patch adding removal would have to flag it rather than slip it in.
        // Removal is now implemented for the hyphen, so the assertion is
        // inverted rather than deleted — the observable is still the COST, and
        // it must now be the cheap separator weight.
        let trie = makeTrie([("righthand", 1000)])

        let results = trie.lookUpUnderIGC("right-hand", rules: []).corrections

        #expect(results.map(\.word) == ["righthand"])
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.separatorInsertionEditWeight,
            completedLength: 9,
            typedLength: 10))
    }

    @Test func typedSpaceIsNotRemoved() {
        // The NEGATIVE CONTROL for the transition above, and the reason
        // `removableSeparators` is a set of its own rather than a reuse of
        // `insertableSeparators`. Space removal falls out of the same code path
        // for free — it is one character in one array — and is deliberately NOT
        // taken, because a typed space is a word boundary rather than a
        // mis-punctuation.
        //
        // The joined entry must therefore be reachable ONLY by ordinary
        // deletion, at `deletionEditWeight`. Asserting the cost rather than mere
        // absence is what makes this discriminate: if space were added to
        // `removableSeparators`, the word would still be found and a
        // presence-only assertion would still pass.
        let trie = makeTrie([("righthand", 1000)])

        let results = trie.lookUpUnderIGC("right hand", rules: []).corrections

        #expect(results.map(\.word) == ["righthand"])
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.deletionEditWeight,
            completedLength: 9,
            typedLength: 10))
    }

    // MARK: - Letter insertion (omitted letter)

    @Test func letterInsertionRecoversAnOmittedLetter() {
        let trie = makeTrie([("government", 1000)])

        let results = trie.lookUpUnderIGC("goverment", rules: []).corrections

        #expect(results.map(\.word) == ["government"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.letterInsertionEditWeight,
            completedLength: 10,
            typedLength: 9))
    }

    @Test func letterInsertionRecoversAnOmittedShavianLetter() {
        let trie = makeTrie([("𐑛𐑧𐑕𐑐𐑼𐑩𐑑", 1000)])

        let results = trie.lookUpUnderIGC("𐑛𐑕𐑐𐑼𐑩𐑑", rules: []).corrections

        #expect(results.map(\.word) == ["𐑛𐑧𐑕𐑐𐑼𐑩𐑑"])
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func letterInsertionRequiresTheTypedCharacterToContinuePastIt() {
        // "ax" reaches "abc" only by deleting the x and completing from "a".
        // An insertion that did not need the typed x to follow the inserted b
        // would land on "abc" at the far cheaper insertion weight.
        let trie = makeTrie([("abc", 1000)])

        let results = trie.lookUpUnderIGC("ax", rules: []).corrections

        #expect(results.map(\.word) == ["abc"])
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.deletionEditWeight + AutocompleteTrie.correctedCompletionWeight,
            completedLength: 3,
            typedLength: 2))
    }

    @Test func letterInsertionCountsAgainstTheEditBudget() {
        // Both inputs have a budget of 2: two omitted letters are restored,
        // three are not.
        let trie = makeTrie([("abcdefgh", 1000)])

        let twoOmitted = trie.lookUpUnderIGC("acdfgh", rules: []).corrections
        #expect(twoOmitted.map(\.word) == ["abcdefgh"])
        #expect(twoOmitted.first?.substitutionCount == 2)
        #expect(trie.lookUpUnderIGC("acdfh", rules: []).corrections.isEmpty)
    }

    // MARK: - Transposition (adjacent letters struck out of order)

    @Test func transpositionRecoversTwoAdjacentLettersStruckOutOfOrder() {
        let trie = makeTrie([("again", 1000)])

        let results = trie.lookUpUnderIGC("agian", rules: []).corrections

        #expect(results.map(\.word) == ["again"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 1000,
            editWeight: AutocompleteTrie.transpositionEditWeight,
            completedLength: 5,
            typedLength: 5))
    }

    @Test func transpositionRecoversAShavianPairStruckOutOfOrder() {
        let trie = makeTrie([("𐑮𐑧𐑒𐑹𐑛𐑟", 1000)])

        let results = trie.lookUpUnderIGC("𐑮𐑧𐑹𐑒𐑛𐑟", rules: []).corrections

        #expect(results.map(\.word) == ["𐑮𐑧𐑒𐑹𐑛𐑟"])
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func transpositionMatchesCaseInsensitively() {
        let trie = makeTrie([("the", 1000)])

        let results = trie.lookUpUnderIGC("Hte", rules: []).corrections

        #expect(results.map(\.word) == ["the"])
        #expect(results.first?.substitutionCount == 1)
    }

    @Test func transpositionCountsAgainstTheEditBudget() {
        // Both inputs have a budget of 3: three swapped pairs are restored,
        // four are not.
        let trie = makeTrie([("abcdefgh", 1000)])

        let threeSwapped = trie.lookUpUnderIGC("badcfegh", rules: []).corrections
        #expect(threeSwapped.map(\.word) == ["abcdefgh"])
        #expect(threeSwapped.first?.substitutionCount == 3)
        #expect(trie.lookUpUnderIGC("badcfehg", rules: []).corrections.isEmpty)
    }

    // MARK: - Rules sharing a source both fire (keyword-trie matcher)

    @Test func bothRulesSharingASourceFireAtTheSamePosition() {
        // The T0 velar-nasal rules share source 𐑯𐑜 with different
        // replacements (𐑯𐑜 → 𐑙 and 𐑯𐑜 → 𐑙𐑜). With BOTH target words in the
        // dictionary, typed 𐑕𐑦𐑯𐑜 must yield both candidates from the same
        // position — the shared-source node carries both rules, and each is
        // one substitution.
        let trie = makeTrie([("𐑕𐑦𐑙", 900), ("𐑕𐑦𐑙𐑜", 300)])

        let results = trie.lookUpUnderIGC("𐑕𐑦𐑯𐑜", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑕𐑦𐑙", "𐑕𐑦𐑙𐑜"])
        #expect(results.map(\.substitutionCount) == [1, 1])
    }

    @Test func ruleWhoseSourceIsAPrefixOfAnotherRulesSourceStillFires() {
        // Injected nested sources: 𐑧 → 𐑩 and 𐑧𐑦 → 𐑱. Typed 𐑚𐑧𐑦 reaches
        // 𐑚𐑩𐑦 via the short rule (then the exact 𐑦 edge) and 𐑚𐑱 via the
        // long rule — the descent must emit the short rule at its interior
        // node AND keep going to the longer source. One substitution each.
        let shortRule = SpellingCorrectionRule(
            source: "𐑧", replacement: "𐑩", position: .any, symmetric: false)
        let longRule = SpellingCorrectionRule(
            source: "𐑧𐑦", replacement: "𐑱", position: .any, symmetric: false)
        let trie = makeTrie([("𐑚𐑩𐑦", 800), ("𐑚𐑱", 200)])

        let results = trie.lookUpUnderIGC("𐑚𐑧𐑦", rules: [shortRule, longRule]).corrections

        #expect(results.map(\.word) == ["𐑚𐑩𐑦", "𐑚𐑱"])
        #expect(results.map(\.substitutionCount) == [1, 1])
    }

    // MARK: - Per-rule weights
    //
    // Each rule carries a weight — its per-edit contribution to the score —
    // defaulting to `SpellingCorrectionRule.baselineWeight` (3.0, the old
    // flat penalty). The score subtracts the SUM of the weights along the
    // winning derivation; the edit COUNT is tracked separately and alone
    // gates the length-scaled budget, so weight tunes ranking, never
    // reachability.

    @Test func customRuleWeightFeedsScoreNotBaseline() {
        // A rule with weight 1.5 must contribute exactly 1.5 to the score,
        // not the 3.0 baseline: log(1000) − 1.5, no length penalty.
        let lightRule = SpellingCorrectionRule(
            source: "𐑨", replacement: "𐑦", position: .any, symmetric: false, weight: 1.5
        )
        let trie = makeTrie([("𐑞𐑦𐑕", 1000)])

        let results = trie.lookUpUnderIGC("𐑞𐑨𐑕", rules: [lightRule]).corrections

        #expect(results.map(\.word) == ["𐑞𐑦𐑕"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 1000, editWeight: 1.5, completedLength: 3, typedLength: 3))
    }

    @Test func baselineCorrectionScoresExactlyAsBeforeWeights() {
        // Regression pin with LITERAL arithmetic: a default-table one-edit
        // correction (𐑩𐑮 → 𐑼, no weight override) still scores the flat
        // pre-weights formula log(freq) − 3.0 — the weight migration is a
        // no-op for every rule except the two 𐑻 overrides.
        let trie = makeTrie([("𐑢𐑼𐑛", 1000)])

        let results = trie.lookUpUnderIGC("𐑢𐑩𐑮𐑛", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑢𐑼𐑛"])
        #expect(results.first?.score == log(1000.0) - 3.0)
    }

    @Test func heavyRuleStillConsumesExactlyOneBudgetUnit() {
        // Weight never gates reachability: a rule heavier than three baseline
        // edits combined is still ONE edit against the budget, so it fits a
        // four-character word's budget of 1. Only its score carries the load.
        let heavyRule = SpellingCorrectionRule(
            source: "𐑨", replacement: "𐑦", position: .any, symmetric: false, weight: 10.0
        )
        let trie = makeTrie([("𐑞𐑦𐑕𐑑", 1000)])

        let results = trie.lookUpUnderIGC("𐑞𐑨𐑕𐑑", rules: [heavyRule]).corrections

        #expect(results.map(\.word) == ["𐑞𐑦𐑕𐑑"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 1000, editWeight: 10.0, completedLength: 4, typedLength: 4))
    }

    @Test func cheapRulesDoNotExtendTheEditBudget() {
        // The dual guard: three feather-weight edits (total weight 0.3, less
        // than one baseline edit) are still THREE edits — over a five-char
        // word's budget of 2 — and must be pruned. Weight never buys extra
        // edits.
        let featherRule = SpellingCorrectionRule(
            source: "𐑳", replacement: "𐑩", position: .any, symmetric: false, weight: 0.1
        )
        let trie = makeTrie([("𐑩𐑚𐑩𐑚𐑩", 500)])

        #expect(trie.lookUpUnderIGC("𐑳𐑚𐑳𐑚𐑳", rules: [featherRule]).corrections.isEmpty)
    }

    @Test func strutRNurseCorrectionOutscoresDressRNurseCorrection() {
        // THE motivating case: both decompositions of the NURSE vowel 𐑻
        // reach 𐑯𐑻𐑕 (nurse) in one edit, but 𐑳𐑮 → 𐑻 (STRUT + r, the
        // natural spelling of the sound, weight 2.0) must outscore
        // 𐑧𐑮 → 𐑻 (DRESS + r, a Latin-orthography slip, weight 4.5) at
        // equal frequency:
        //   via 𐑳𐑮: log(500) − 2.0 ≈ 4.215
        //   via 𐑧𐑮: log(500) − 4.5 ≈ 1.715
        let trie = makeTrie([("𐑯𐑻𐑕", 500)])

        let viaStrutR = trie.lookUpUnderIGC("𐑯𐑳𐑮𐑕", rules: SpellingCorrectionRules.directedRules).corrections
        let viaDressR = trie.lookUpUnderIGC("𐑯𐑧𐑮𐑕", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(viaStrutR.map(\.word) == ["𐑯𐑻𐑕"])
        #expect(viaDressR.map(\.word) == ["𐑯𐑻𐑕"])
        #expect(viaStrutR.first?.score == expectedScore(
            frequency: 500,
            editWeight: SpellingCorrectionRules.weightNurseFromStrutR,
            completedLength: 3, typedLength: 4))
        #expect(viaDressR.first?.score == expectedScore(
            frequency: 500,
            editWeight: SpellingCorrectionRules.weightNurseFromDressR,
            completedLength: 3, typedLength: 4))
        #expect(viaStrutR.first!.score > viaDressR.first!.score)
    }

    @Test func cheaperTwoEditDerivationWinsDedupOverPricierSingleEdit() {
        // THE dedup hazard: the same word is reachable by ONE expensive edit
        // (multi-char rule, weight 5.0) and by TWO cheap edits (1.0 each,
        // total 2.0). The min-merge must key on ACCUMULATED WEIGHT, not edit
        // count: the two-edit derivation wins, so the reported count is 2 and
        // the score subtracts 2.0 — a min-COUNT merge would report (1, −5.0).
        // Five typed characters give the budget of 2 the cheap path needs.
        let expensiveRule = SpellingCorrectionRule(
            source: "𐑨𐑑𐑨", replacement: "𐑦𐑑𐑦", position: .any, symmetric: false, weight: 5.0
        )
        let cheapRule = SpellingCorrectionRule(
            source: "𐑨", replacement: "𐑦", position: .any, symmetric: false, weight: 1.0
        )
        let trie = makeTrie([("𐑕𐑚𐑦𐑑𐑦", 500)])

        let results = trie.lookUpUnderIGC("𐑕𐑚𐑨𐑑𐑨", rules: [expensiveRule, cheapRule]).corrections

        #expect(results.count == 1)
        #expect(results.first?.word == "𐑕𐑚𐑦𐑑𐑦")
        #expect(results.first?.substitutionCount == 2)
        #expect(results.first?.score == expectedScore(
            frequency: 500, editWeight: 2.0, completedLength: 5, typedLength: 5))
    }

    @Test func cheaperTwoEditWordOutranksPricierOneEditWord() {
        // The ranking counterpart: DIFFERENT words at equal frequency, one
        // reached by two cheap edits (2 × 1.0), the other by one expensive
        // edit (5.0). Lower total weight wins even with MORE edits:
        //   𐑕𐑚𐑦𐑑𐑦 = log(500) − 2.0 ≈ 4.215
        //   𐑕𐑚𐑧𐑑𐑨 = log(500) − 5.0 ≈ 1.215
        let expensiveRule = SpellingCorrectionRule(
            source: "𐑨", replacement: "𐑧", position: .any, symmetric: false, weight: 5.0
        )
        let cheapRule = SpellingCorrectionRule(
            source: "𐑨", replacement: "𐑦", position: .any, symmetric: false, weight: 1.0
        )
        let trie = makeTrie([("𐑕𐑚𐑦𐑑𐑦", 500), ("𐑕𐑚𐑧𐑑𐑨", 500)])

        let results = trie.lookUpUnderIGC("𐑕𐑚𐑨𐑑𐑨", rules: [expensiveRule, cheapRule]).corrections

        #expect(results.map(\.word) == ["𐑕𐑚𐑦𐑑𐑦", "𐑕𐑚𐑧𐑑𐑨"])
        #expect(results.map(\.substitutionCount) == [2, 1])
    }

    // MARK: - KIT/FLEECE ↔ 𐑾 compound confusion rules

    @Test func kitForCompoundIanCorrectsToReally() {
        // Typed 𐑮𐑦𐑤𐑦 (plain KIT for the 𐑾 compound) must reach 𐑮𐑾𐑤𐑦
        // (really) via the new 𐑦 → 𐑾 rule — previously unreachable: no rule
        // bridged 𐑦 to 𐑾 mid-word. Baseline weight, one edit.
        let trie = makeTrie([("𐑮𐑾𐑤𐑦", 500)])

        let results = trie.lookUpUnderIGC("𐑮𐑦𐑤𐑦", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑮𐑾𐑤𐑦"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 500, substitutions: 1, completedLength: 4, typedLength: 4))
    }

    @Test func fleeceForCompoundIanCorrectsToReally() {
        // Typed 𐑮𐑰𐑤𐑦 (FLEECE for the 𐑾 compound) must reach 𐑮𐑾𐑤𐑦 via the
        // new 𐑰 → 𐑾 rule. Baseline weight, one edit.
        let trie = makeTrie([("𐑮𐑾𐑤𐑦", 500)])

        let results = trie.lookUpUnderIGC("𐑮𐑰𐑤𐑦", rules: SpellingCorrectionRules.directedRules).corrections

        #expect(results.map(\.word) == ["𐑮𐑾𐑤𐑦"])
        #expect(results.first?.substitutionCount == 1)
        #expect(results.first?.score == expectedScore(
            frequency: 500, substitutions: 1, completedLength: 4, typedLength: 4))
    }
}

private extension AutocompleteTrie {
    /// Every query in this file, under the complete IGC closure. Where the
    /// walk must NOT complete a ligature is tested only if a query can see one.
    func lookUpUnderIGC(
        _ typedWord: String,
        rules: [SpellingCorrectionRule],
        adjacencyNeighbors: [Character: Set<Character>] = [:],
        maxResults: Int = AutocompleteTrie.defaultMaxCorrections
    ) -> LookupResult {
        lookUp(typedWord, rules: rules, adjacencyNeighbors: adjacencyNeighbors,
               reachableLigatures: TestLigatures.igc, maxResults: maxResults)
    }
}
