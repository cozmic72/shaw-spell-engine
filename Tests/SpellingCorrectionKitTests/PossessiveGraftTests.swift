//
//  PossessiveGraftTests.swift
//  SpellingCorrectionKitTests
//
//  The inflection graft: forms the dictionaries do not store, MOUNTED into the
//  built trie as shared suffix subtries and reached by the correction walk.
//
//  The endings, the stems licensed to take them and the irregulars readlex
//  rules out are all decided by the BUILD (tools/build_trie.py, exercised by
//  tools/test_graft_licensing.py). What these assert is the other half: that
//  the walk reaches a mounted form, prices it, spells it back correctly, and
//  vouches for it as a word.
//
//  On the fixture tries, built by that same build from a handful of stems at
//  their shipped frequencies and the plural, possessive and `--like` records.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct PossessiveGraftTests {

    private static let shavianTrie = try! TestTrie.fixture("shavian-gb")
    private static let latinTrie = try! TestTrie.fixture("latin-gb")

    /// The full ranked pool for a Shavian input.
    private func shavianPool(for typed: String) -> [String] {
        Self.shavianTrie.preTruncationCorrections(
            for: typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).map { $0.word }
    }

    private func latinPool(for typed: String) -> [String] {
        Self.latinTrie.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
    }

    /// The corrections actually OFFERED for a Latin input — the pool after the
    /// `maxResults` cap, which is the list the user sees rather than the whole
    /// ranked pool the other helpers return.
    private func latinOffered(for typed: String) -> [String] {
        Self.latinTrie.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections.map { $0.word }
    }

    private func shavianOffered(for typed: String) -> [String] {
        Self.shavianTrie.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).corrections.map { $0.word }
    }

    /// Whether the walk reports `typed` as correctly spelled.
    private func latinValidity(of typed: String) -> Bool {
        Self.latinTrie.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).isValidWord
    }

    private func shavianValidity(of typed: String) -> Bool {
        Self.shavianTrie.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).isValidWord
    }

    /// Whether the LEXICAL descent — the plain autocomplete path, which knows
    /// nothing of grafts — spells `surface`. A composed surface must not, or
    /// the graft is being reported as a stored entry.
    private func isLexical(_ trie: AutocompleteTrie, _ surface: String) -> Bool {
        trie.suggestions(for: surface).isValidWord
    }

    // MARK: - The endings the build mounts

    @Test func shavianMountsTheEndingTheStemsFinalSoundCallsFor() {
        // 𐑛𐑪𐑜 ends voiced (plain 𐑟), 𐑚𐑪𐑕 in a sibilant (the schwa form), and
        // 𐑒𐑨𐑑 voiceless (𐑕). One phonological choice, spelled by the config.
        //
        // Read through the POSSESSIVE for the sibilant stem: 𐑚𐑪𐑕𐑩𐑟 is an
        // attested entry, so the build refuses to mount it a second time and
        // the apostrophe form is where the ending choice still shows.
        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜𐑟"))
        #expect(shavianPool(for: "𐑚𐑪𐑕").contains("𐑚𐑪𐑕'𐑩𐑟"))
        #expect(shavianPool(for: "𐑒𐑨𐑑").contains("𐑒𐑨𐑑𐑕"))
    }

    @Test func shavianMountsTheFourFormsTheOwnerAskedFor() {
        // -𐑩𐑟, -𐑟, -'𐑩𐑟, -'𐑟 across the voicing classes: the apostrophe is an
        // independent axis, so each stem yields its ending both ways.
        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜𐑟"))
        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜'𐑟"))
        #expect(shavianPool(for: "𐑒𐑨𐑑").contains("𐑒𐑨𐑑𐑕"))
        #expect(shavianPool(for: "𐑚𐑪𐑕").contains("𐑚𐑪𐑕'𐑩𐑟"))
    }

    @Test func shavianMountsThePluralPossessive() {
        // The plural possessive is the trailing apostrophe alone: a plural
        // already ends in its sibilant.
        #expect(shavianPool(for: "𐑛𐑪𐑜𐑟").contains("𐑛𐑪𐑜𐑟'"))
    }

    @Test func latinMountsBothNumbers() {
        #expect(latinPool(for: "dog").contains("dog's"))
        #expect(latinPool(for: "dogs").contains("dogs'"))
    }

    @Test func aStemThatCouldNotBePluralIsNotGivenThePluralPossessive() {
        // `dog'` and `𐑛𐑪𐑜'` are not words. The plural possessive is the
        // trailing apostrophe alone, and only a stem that could already be
        // plural takes it.
        #expect(!latinPool(for: "dog").contains("dog'"))
        #expect(!shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜'"))
    }

    @Test func anSFinalStemTakesThePossessiveItsTagsLicense() {
        // `boss` is tagged NN1 and not NN2, so the SINGULAR possessive mounts
        // and the plural possessive does not. The build's part-of-speech
        // licence is what draws that line — the runtime walk it replaced had no
        // tags and offered `boss'` off the spelling alone.
        #expect(latinPool(for: "boss").contains("boss's"))
        #expect(!latinPool(for: "boss").contains("boss'"))
        // `dogs` IS tagged NN2, so its plural possessive does mount.
        #expect(latinPool(for: "dogs").contains("dogs'"))
    }

    @Test func latinNeverMountsAnApostropheFreePossessive() {
        // Latin's possessive rules carry only "'" as a separator, so no bare
        // possessive exists. `dogs` IS mounted off `dog` — as the PLURAL.
        #expect(latinPool(for: "dog").contains("dogs"))
        #expect(latinPool(for: "dog").contains("dog's"))
    }

    // MARK: - A composed surface is NOT a stored entry

    /// The separation the whole mounted design rests on. A composed surface is
    /// reachable — priced, off a stem, by the correction walk — while the
    /// LEXICAL descent that answers "is this in the dictionary" does not follow
    /// a mount at all. Getting this wrong reports every inflection as a stored
    /// word at no price.
    @Test func aComposedSurfaceIsReachableButNotStored() {
        #expect(latinPool(for: "dog").contains("dog's"))
        #expect(!isLexical(Self.latinTrie, "dog's"))
        #expect(isLexical(Self.latinTrie, "dog"))

        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜'𐑟"))
        #expect(!isLexical(Self.shavianTrie, "𐑛𐑪𐑜'𐑟"))
        #expect(isLexical(Self.shavianTrie, "𐑛𐑪𐑜"))
    }

    // MARK: - A composed surface names its stem

    /// What lets a possessive take its stem's capital or namer dot: the
    /// lookup reports the stem a composed form was mounted off.
    @Test func aComposedSurfaceNamesTheStemItWasMountedOff() {
        let latin = Self.latinTrie.lookUp("dog's", rules: [], reachableLigatures: [:])
        #expect(latin.exactMatches.isEmpty)
        #expect(latin.composedStem?.endingLength == 2)
        #expect(latin.composedStem?.exactMatches.map(\.word) == ["dog"])
        #expect(latin.composedStem?.composedWords == ["dog's"])

        let shavian = Self.shavianTrie.lookUp("𐑛𐑪𐑜'𐑟", rules: [], reachableLigatures: [:])
        #expect(shavian.composedStem?.exactMatches.map(\.word) == ["𐑛𐑪𐑜"])
        #expect(shavian.composedStem?.composedWords == ["𐑛𐑪𐑜'𐑟"])
    }

    /// The stem's matches are ALL its spellings, not only those composing the
    /// typed form: "roses" is composed off "rose" alone, but "Rose" is still a
    /// spelling of the stem — whether it takes the plural is a separate question.
    @Test func aComposedStemCarriesEverySpellingOfItsLetters() {
        let stem = Self.latinTrie.lookUp("roses", rules: [], reachableLigatures: [:]).composedStem

        #expect(stem?.exactMatches.map(\.word) == ["Rose", "rose"])
        #expect(stem?.composedWords == ["roses"])
    }

    // MARK: - Latin

    @Test func latinCompletesTheSingularPossessive() {
        #expect(latinPool(for: "dog").contains("dog's"))
    }

    @Test func latinCompletesThePluralPossessive() {
        #expect(latinPool(for: "dogs").contains("dogs'"))
    }

    @Test func latinReachesAPossessiveTheUserHasBegunTyping() {
        // The apostrophe is typed, and the lexicon has no `dog'` path: only the
        // mount carries the walk to the form.
        #expect(latinPool(for: "dog'").contains("dog's"))
    }

    @Test func latinReachesAFullyTypedPossessive() {
        #expect(latinPool(for: "cat'").contains("cat's"))
    }

    // MARK: - Shavian

    @Test func shavianCompletesAVoicedStemsPossessive() {
        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜'𐑟"))
    }

    @Test func shavianCompletesASibilantStemsPossessiveWithSchwa() {
        #expect(shavianPool(for: "𐑚𐑪𐑕").contains("𐑚𐑪𐑕'𐑩𐑟"))
    }

    @Test func shavianCompletesAVoicelessStemsPossessive() {
        #expect(shavianPool(for: "𐑒𐑨𐑑").contains("𐑒𐑨𐑑'𐑕"))
    }

    @Test func shavianCompletesThePluralPossessive() {
        // 𐑛𐑪𐑜𐑟 (dogs) is itself a dictionary entry; its possessive is not.
        #expect(shavianPool(for: "𐑛𐑪𐑜𐑟").contains("𐑛𐑪𐑜𐑟'"))
    }

    @Test func shavianReachesAPossessiveTheUserHasBegunTyping() {
        #expect(shavianPool(for: "𐑛𐑪𐑜'").contains("𐑛𐑪𐑜'𐑟"))
    }

    // MARK: - Prefix-only

    @Test func aTypedApostropheIsNeverDroppedByAMountedForm() {
        // Having committed to the apostrophe, the user gets no mounted form
        // spelled without it: an ending CONTINUES what was typed, never
        // replaces it. `𐑛𐑪𐑜𐑟` is reachable, but by the walk's deletion
        // transition rather than through a mount, so the test names the forms
        // the mount adds instead of the pool as a whole.
        let pool = shavianPool(for: "𐑛𐑪𐑜'")
        #expect(pool.contains("𐑛𐑪𐑜'𐑟"))
        #expect(!pool.contains("𐑛𐑪𐑜'𐑕"))
    }

    @Test func everyMountedFormExtendsAStemWithAConfiguredEnding() {
        // A mounted form may compose with the walk's other edits, so it need
        // not extend the TYPED text — `𐑛𐑪𐑜'𐑟` reaches `𐑛𐑷𐑜'𐑟` via a vowel
        // rule. What must hold is that each apostrophe-bearing candidate ends
        // in an ending the config sanctions, never a free-hand string.
        // Single words only: root re-entry also puts apostrophes into the pool
        // (`𐑛𐑪𐑜 '𐑩𐑥`, joining the entry `'𐑩𐑥`), and that is a compound the
        // graft had no hand in.
        let sanctionedEndings = ["𐑟", "'𐑟", "𐑩𐑟", "'𐑩𐑟", "𐑕", "'𐑕", "'"]
        let apostropheForms = shavianPool(for: "𐑛𐑪𐑜'𐑟")
            .filter { $0.contains("'") && !$0.contains(" ") }
        #expect(!apostropheForms.isEmpty)
        #expect(apostropheForms.allSatisfy { form in
            sanctionedEndings.contains { form.hasSuffix($0) }
        })
    }

    // MARK: - Penalties, not gates

    @Test func anAttestedPluralOutranksTheMountedFormThatSpellsIt() {
        // 𐑛𐑪𐑜𐑟 is BOTH the attested plural of 𐑛𐑪𐑜 (76328) and a surface the
        // build mounts off it. The attested reading must win, and must win ON
        // EVIDENCE — the graft is penalized, not forbidden.
        let scored = Self.shavianTrie.preTruncationCorrections(
            for: "𐑛𐑪𐑜",
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).first { $0.word == "𐑛𐑪𐑜𐑟" }
        #expect(scored != nil)
        // Reached at zero edits: the trie's own completion, not the graft's
        // one-edit derivation, is what survives the min-merge.
        #expect(scored?.substitutionCount == 0)
    }

    @Test func aMountedFormCostsExactlyOneEdit() {
        let mounted = Self.latinTrie.preTruncationCorrections(
            for: "dog",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).first { $0.word == "dog's" }
        #expect(mounted?.substitutionCount == 1)
    }

    /// An ending is the user's only when they typed the character that opens
    /// it: one the walk completes or inserts is the correction's.
    @Test(arguments: [("dog", 0), ("dogs", 0), ("dgo's", 1)])
    func anEndingCountsAsTypedOnlyWhenTheUserTypedIt(typed: String, typedEndings: Int) {
        let mounted = Self.latinTrie.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).first { $0.word == "dog's" }
        #expect(mounted?.typedEndingCount == typedEndings,
                "\(typed) -> dog's; got \(String(describing: mounted))")
    }

    /// The score of the Latin correction `typed` -> `word`, if pooled.
    private func latinScore(of word: String, correcting typed: String) -> Double? {
        Self.latinTrie.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).first { $0.word == word }?.score
    }

    /// A graft completes the landing like any completion, so below a
    /// corrected landing it pays the charge for completing a correction.
    @Test func aGraftBelowACorrectedStemPaysForCompletingACorrection() throws {
        let tolerance = 1e-9
        let stem = try #require(Self.latinTrie.wordNodeIndex(for: "dog"))
        let slipWeight = Self.latinTrie.logFrequency(ofStoredWordAt: stem)
            - (try #require(latinScore(of: "dog", correcting: "dgo")))
        let completed = try #require(latinScore(of: "dog's", correcting: "dog"))
        let completedAfterASlip = try #require(latinScore(of: "dog's", correcting: "dgo"))
        #expect(abs(completed - slipWeight - AutocompleteTrie.correctedCompletionWeight - completedAfterASlip) < tolerance)
    }

    /// An insertion that crosses a mount crosses it as a graft: the form scores
    /// at its mount's price, less a letter's insertion — an ending
    /// changes the word's grammar, so its apostrophe is not a skipped
    /// punctuation key. Each case is measured against the same form reached
    /// with nothing inserted.
    @Test func anInsertionCrossesAMountAsAGraft() throws {
        let tolerance = 1e-9
        // The apostrophe that opens the ending is the inserted edge.
        let completed = try #require(latinScore(of: "dog's", correcting: "dog"))
        let insertedIntoMount = try #require(latinScore(of: "dog's", correcting: "dogs"))
        let oneCharacterCompletion = AutocompleteTrie.lengthPenalty(
            for: 1, exponent: AutocompleteTrie.latinLengthPenaltyExponent)
        #expect(abs(insertedIntoMount
                    - (completed + oneCharacterCompletion - AutocompleteTrie.letterInsertionEditWeight))
                < tolerance)
        // The s is inserted, and the typed apostrophe then opens the ending.
        let typedApostrophe = try #require(latinScore(of: "cats'", correcting: "cats"))
        let pairedWithMount = try #require(latinScore(of: "cats'", correcting: "cat'"))
        #expect(abs(pairedWithMount - (typedApostrophe - AutocompleteTrie.letterInsertionEditWeight))
                < tolerance)
    }

    /// A transposition spanning a mount crosses it as a graft, measured against
    /// the same form completed from its stem with nothing swapped. The swapped
    /// pair is the stem's last letter and the apostrophe opening the ending.
    @Test func aTranspositionCrossesAMountAsAGraft() throws {
        let completed = try #require(latinScore(of: "dog's", correcting: "dog"))
        let swappedAcrossMount = try #require(latinScore(of: "dog's", correcting: "do'gs"))
        let oneCharacterCompletion = AutocompleteTrie.lengthPenalty(
            for: 1, exponent: AutocompleteTrie.latinLengthPenaltyExponent)
        #expect(abs(swappedAcrossMount
                    - (completed + oneCharacterCompletion - AutocompleteTrie.transpositionEditWeight))
                < 1e-9)
    }

    /// One inflection per word, from BOTH directions: a stem offers exactly the
    /// endings mounted on it, and a form already carrying one offers no second.
    ///
    /// The bound is structural — a subtrie spells one ending and mounts nothing
    /// of its own — so the guard lives in the build
    /// (`refuse_mounts_inside_a_subtrie`) rather than on every edge the walk
    /// descends. This is the behaviour that would show if it ever slipped.
    ///
    /// `--like` is a productive derivation the owner wants offered, so
    /// `teacher-like` is one step, not a chain; a possessive on it would be.
    @Test func anInflectionNeverChains() {
        #expect(latinPool(for: "teacher").filter { $0.hasPrefix("teacher") }
            == ["teachers", "teacher's", "teacher-like"])
        #expect(!latinPool(for: "teacher-like").contains("teacher-like's"))
        #expect(!latinPool(for: "dog's").contains("dog's's"))
        #expect(!shavianPool(for: "𐑛𐑪𐑜'𐑟").contains("𐑛𐑪𐑜'𐑟'𐑟"))
    }

    // MARK: - The plural, in the same graft

    @Test func theSuffixSetMountsThePluralAlongsideThePossessives() {
        // One graft, one suffix set: the plural is a member of it, not a
        // second feature grafted beside it.
        #expect(latinPool(for: "dog").contains("dogs"))
        #expect(latinPool(for: "dog").contains("dog's"))
        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜𐑟"))
        #expect(shavianPool(for: "𐑛𐑪𐑜").contains("𐑛𐑪𐑜'𐑟"))
    }

    @Test func theGraftReachesAPluralTheDictionaryDoesNotStore() {
        #expect(latinPool(for: "teacher").contains("teachers"))
        #expect(!isLexical(Self.latinTrie, "teacher's"))
    }

    @Test func aGeneratedPluralThatCollidesWithAStoredOneKeepsTheStoredReading() {
        // The collision everyone expects to be a problem and is not. `dogs` is
        // attested (37558) and the shadowing refusal in the build keeps it out
        // of the mounted set, so the pool dedups to one `dogs` at zero edits.
        let offered = latinOffered(for: "dog")
        #expect(offered.filter { $0 == "dogs" }.count == 1)
        let stored = Self.latinTrie.preTruncationCorrections(
            for: "dog",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).first { $0.word == "dogs" }
        #expect(stored?.substitutionCount == 0)
    }

    /// The possessive's lower weight (from its family's count, in
    /// tools/affix_weights.py), on the stems where it is the ONLY thing
    /// deciding.
    ///
    /// Where a stem's plural is ATTESTED it wins on evidence — it is a zero-edit
    /// dictionary hit — and the weight decides nothing. These three have no
    /// attested plural, so plural and possessive are both mounts priced off the
    /// same stem reading, and the apostrophe is exempt from `lengthPenalty`:
    /// with equal weights they tie, and `enrichment's` leads
    /// on spelling alone. That is the failure the owner named — "I don't want
    /// the possessives to suddenly rush to the front".
    @Test func aPluralLeadsThePossessiveEvenWhenNeitherIsAttested() {
        for stem in ["enrichment", "horseradish", "effacement"] {
            let pool = latinPool(for: stem)
            let plural = pool.firstIndex { $0.hasPrefix(stem) && !$0.contains("'") }
            let possessive = pool.firstIndex(of: stem + "'s")
            #expect(plural != nil, "\(stem) must reach a mounted plural")
            #expect(possessive != nil, "\(stem) must reach a mounted possessive")
            if let plural, let possessive {
                #expect(plural < possessive,
                        "\(stem): the plural must lead; got \(pool.prefix(3))")
            }
        }
    }

    @Test func aSharedSpellingReadsAsThePluralNotThePossessive() {
        // Shavian spells the apostrophe-free singular possessive exactly as it
        // spells the plural, so the two share ONE mounted ending and the user
        // is offered one spelling rather than two of the same thing.
        #expect(shavianPool(for: "𐑛𐑪𐑜").filter { $0 == "𐑛𐑪𐑜𐑟" }.count == 1)
    }

    // MARK: - Validity, where the walk lands

    /// Landing where an ending FINISHES is the word being valid.
    ///
    /// The property the whole graft exists to protect: a keyboard that quotes a
    /// correctly-typed `dog's` and offers to correct it is the defect the graft
    /// was built to remove. Nothing asks a separate question — only a node an
    /// ending terminates at is recorded, and it is recorded as word FORMATION
    /// rather than as a slip, so a path built of grafts alone still reports a
    /// correct spelling.
    @Test func aFormTheGraftSpellsIsAValidWord() {
        for typed in ["dog's", "dogs'", "boss's", "girls"] {
            #expect(latinValidity(of: typed),
                    "\(typed) is correctly spelled and must not be reported as a slip")
        }
        for typed in ["𐑛𐑪𐑜𐑟", "𐑛𐑪𐑜'𐑟", "𐑛𐑪𐑜𐑟'"] {
            #expect(shavianValidity(of: typed),
                    "\(typed) is correctly spelled and must not be reported as a slip")
        }
    }

    /// A half-typed ending is NOT a word. `dog'` passes THROUGH a mounted
    /// subtrie without finishing an ending, so no node vouches for it — the
    /// same distinction `isWord` draws in the dictionary, drawn in the graft.
    @Test func aStemPlusAPartialEndingIsNotAValidWord() {
        #expect(!latinValidity(of: "dog'"))
        #expect(!shavianValidity(of: "𐑛𐑪𐑜'"))
    }

    // MARK: - Where the possessive ranks

    // What the possessive's lower weight is FOR. The tests above assert
    // reachability, which survives any penalty short of the edit budget.
    //
    // The requirement is two-sided — "more penalty than the plurals but not too
    // much more" — so each test below must fail in BOTH directions. Asserting
    // the OFFERED window rather than a score is what achieves that: too small a
    // gap reverses the pair, too large a one pushes the possessive out of
    // the window altogether.

    @Test func aStemOffersItsPluralFirstAndItsPossessiveSecond() {
        // Real stems, each with an attested plural far commoner than it: dog
        // 125769/dogs 37558, girl 402557/girls 159061, book 107904/books 41563.
        for stem in ["dog", "girl", "book"] {
            #expect(latinOffered(for: stem) == [stem + "s", stem + "'s"])
        }
    }

    @Test func aShavianStemOffersItsPluralFirstAndItsPossessiveSecond() {
        // 𐑛𐑪𐑜 (dog) takes the voiced ending, 𐑚𐑫𐑒 (book) the voiceless one, so
        // the pair is spelled by the config rather than fixed.
        #expect(shavianOffered(for: "𐑛𐑪𐑜") == ["𐑛𐑪𐑜𐑟", "𐑛𐑪𐑜'𐑟"])
        #expect(shavianOffered(for: "𐑚𐑫𐑒") == ["𐑚𐑫𐑒𐑕", "𐑚𐑫𐑒'𐑕"])
    }

    @Test func aBareStemNeverPutsItsPossessiveFirst() {
        // "I don't want the possessives to suddenly rush to the front when I
        // type 𐑛𐑪𐑜" — stated as the failure mode to design against, so it is
        // pinned separately from the pair above and on more stems.
        for stem in ["dog", "girl", "book", "friend", "teacher", "student"] {
            #expect(latinOffered(for: stem).first != stem + "'s")
        }
        #expect(shavianOffered(for: "𐑛𐑪𐑜").first != "𐑛𐑪𐑜'𐑟")
    }

    @Test func aPossessiveStaysWithinReachOfItsPlural() {
        // The other edge: penalized enough to lose to the plural, never enough
        // to strand the user who did want it. Nothing may come between the two.
        for stem in ["dog", "girl", "book", "friend", "teacher", "student"] {
            let pool = latinPool(for: stem)
            let plural = pool.firstIndex(of: stem + "s")
            let possessive = pool.firstIndex(of: stem + "'s")
            #expect(plural != nil)
            #expect(possessive != nil)
            if let plural, let possessive {
                #expect(possessive == plural + 1)
            }
        }
    }

    @Test func theGraftDoesNotFireOnAnUnattestedStem() {
        // `zzq` spells no word, so there is no possessive of it to offer.
        #expect(!latinPool(for: "zzq").contains("zzq's"))
    }

    // MARK: - Apostrophe fold/restore

    @Test func aCurlyApostropheComesBackCurly() {
        // The graft changes the apostrophe COUNT between input and output — the
        // case the per-string restore design was chosen to survive.
        #expect(latinPool(for: "dog\u{2019}").contains("dog\u{2019}s"))
        #expect(!latinPool(for: "dog\u{2019}").contains("dog's"))
    }

    @Test func aGraftedApostropheFollowsAStraightTypedOne() {
        #expect(latinPool(for: "dog'").contains("dog's"))
    }

    @Test func aStemTypedWithNoApostropheYieldsTheDictionarysStraightOne() {
        // Nothing in the input says which style the user prefers, so the
        // canonical U+0027 stands.
        #expect(latinPool(for: "dog").contains("dog's"))
    }
}
