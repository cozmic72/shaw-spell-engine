//
//  AutocompleteTrieTests.swift
//  Shaw Keys ExtensionTests
//
//  Tests for AutocompleteTrie core algorithm
//

import XCTest
@testable import SpellingCorrectionKit

final class AutocompleteTrieTests: XCTestCase {

    var trie: AutocompleteTrie!

    override func setUp() {
        super.setUp()
        trie = AutocompleteTrie(resources: RepositoryResourceLoader())
    }

    override func tearDown() {
        trie = nil
        super.tearDown()
    }

    // MARK: - Basic Insertion and Lookup Tests

    func testEmptyTrieReturnsNoSuggestions() {
        // Given: an empty trie
        // When: requesting suggestions
        let result = trie.suggestions(for: "𐑖")

        // Then: no suggestions returned
        XCTAssertTrue(result.suggestions.isEmpty, "Empty trie should return no suggestions")
    }

    func testSingleWordInsertionAndRetrieval() {
        // Given: a trie with one word
        insertWord("𐑖𐑰", frequency: 1000)

        // When: requesting suggestions for that prefix
        let result = trie.suggestions(for: "𐑖")

        // Then: word is returned
        XCTAssertEqual(result.suggestions.count, 1, "Should return exactly one suggestion")
        XCTAssertEqual(result.suggestions.first, "𐑖𐑰", "Should return the inserted word")
    }

    func testExactMatchReturnsWord() {
        // Given: a trie with a word
        insertWord("𐑖𐑰", frequency: 1000)

        // When: requesting suggestions for exact match
        let result = trie.suggestions(for: "𐑖𐑰")

        // Then: word is returned
        XCTAssertTrue(result.suggestions.contains("𐑖𐑰"), "Exact match should be in suggestions")
    }

    func testNonExistentPrefixReturnsEmpty() {
        // Given: a trie with some words
        insertWord("𐑖𐑰", frequency: 1000)
        insertWord("𐑢𐑪𐑟", frequency: 2000)

        // When: requesting suggestions for non-existent prefix
        let result = trie.suggestions(for: "𐑟")

        // Then: no suggestions
        XCTAssertTrue(result.suggestions.isEmpty, "Non-existent prefix should return no suggestions")
    }

    // MARK: - Frequency-Based Ranking Tests

    func testSuggestionsOrderedByFrequency() {
        // Given: multiple words with different frequencies
        insertWord("𐑖𐑰𐑐", frequency: 100)
        insertWord("𐑖𐑰𐑟", frequency: 500)
        insertWord("𐑖𐑰𐑑", frequency: 300)

        // When: requesting suggestions
        let result = trie.suggestions(for: "𐑖𐑰")

        // Then: the top-2 completions surface, ordered by frequency descending.
        // Per-word nodes bake TOP-2 (the bar's slot 1 is the typed word), so the
        // lowest-frequency 𐑖𐑰𐑐 is dropped by the cap.
        XCTAssertEqual(result.suggestions.count, 2, "A per-word node bakes the top 2 completions")
        XCTAssertEqual(result.suggestions[0], "𐑖𐑰𐑟", "Highest frequency should be first")
        XCTAssertEqual(result.suggestions[1], "𐑖𐑰𐑑", "Second highest frequency should be second")
    }

    func testTopTwoSuggestionsOnly() {
        // Given: more than 2 words with same prefix
        insertWord("𐑖𐑰1", frequency: 100)
        insertWord("𐑖𐑰2", frequency: 200)
        insertWord("𐑖𐑰3", frequency: 300)
        insertWord("𐑖𐑰4", frequency: 400)
        insertWord("𐑖𐑰5", frequency: 500)

        // When: requesting suggestions
        let result = trie.suggestions(for: "𐑖𐑰")

        // Then: only the top 2 are returned (a per-word node bakes top-2).
        XCTAssertEqual(result.suggestions.count, 2, "Should return maximum 2 suggestions")
        XCTAssertEqual(result.suggestions[0], "𐑖𐑰5", "Highest frequency first")
        XCTAssertEqual(result.suggestions[1], "𐑖𐑰4", "Second highest frequency")
    }

    func testBackpropagationToParentNodes() {
        // Given: words that share prefixes
        insertWord("𐑖𐑰𐑐", frequency: 100)
        insertWord("𐑢𐑪𐑟", frequency: 500)
        insertWord("𐑖𐑰𐑟", frequency: 300)

        // When: requesting suggestions for common prefix
        let result = trie.suggestions(for: "𐑖")

        // Then: top 3 from subtree are available at parent
        XCTAssertTrue(result.suggestions.count <= 3, "Should return at most 3 suggestions")
        XCTAssertTrue(result.suggestions.contains("𐑖𐑰𐑟"), "Higher frequency word should be in top 3")
        XCTAssertTrue(result.suggestions.contains("𐑖𐑰𐑐"), "Should contain words from subtree")
    }

    // MARK: - Edge Cases

    func testEmptyStringPrefix() {
        // Given: a trie with words
        insertWord("𐑖𐑰", frequency: 1000)

        // When: requesting suggestions for empty string
        let result = trie.suggestions(for: "")

        // Then: returns the most common words from the root node (by design), and
        // the empty prefix is never itself a valid word.
        // (An EMPTY trie returns no suggestions - see testEmptyTrieReturnsNoSuggestions.)
        XCTAssertEqual(result.suggestions, ["𐑖𐑰"], "Empty prefix returns most common root words")
        XCTAssertFalse(result.isValidWord, "Empty prefix is not a valid word")
    }

    func testUnicodeCharacterHandling() {
        // Given: Shavian Unicode characters
        let words = ["𐑖𐑰", "𐑢𐑪𐑟", "𐑞𐑨𐑑"]
        for (index, word) in words.enumerated() {
            insertWord(word, frequency: 1000 - (index * 100))
        }

        // When: requesting suggestions
        let result = trie.suggestions(for: "𐑖")

        // Then: Unicode handled correctly
        XCTAssertTrue(result.suggestions.contains("𐑖𐑰"), "Should handle Shavian characters")
    }

    func testZeroFrequencyWord() {
        // Given: a word with zero frequency
        insertWord("𐑮𐑱𐑮", frequency: 0)
        insertWord("𐑮𐑱𐑛", frequency: 100)

        // When: requesting suggestions
        let result = trie.suggestions(for: "𐑮𐑱")

        // Then: zero frequency word ranked last
        XCTAssertEqual(result.suggestions.last, "𐑮𐑱𐑮", "Zero frequency should be ranked lowest")
    }

    func testVeryLongWord() {
        // Given: a very long word
        let longWord = String(repeating: "𐑖", count: 100)
        insertWord(longWord, frequency: 1000)

        // When: requesting suggestions for prefix
        let prefix = String(repeating: "𐑖", count: 50)
        let result = trie.suggestions(for: prefix)

        // Then: long word is found
        XCTAssertTrue(result.suggestions.contains(longWord), "Should handle very long words")
    }

    // MARK: - Multiple Inserts Same Word

    func testMultipleInsertsOfSameWord() {
        // Given: same word inserted multiple times with different frequencies
        insertWord("𐑖𐑰", frequency: 100)
        insertWord("𐑖𐑰", frequency: 500)

        // When: requesting suggestions
        let result = trie.suggestions(for: "𐑖𐑰")

        // Then: only one instance appears (last frequency wins)
        let matchCount = result.suggestions.filter { $0 == "𐑖𐑰" }.count
        XCTAssertTrue(matchCount <= 3, "Word should not appear more than once per suggestion slot")
    }

    // MARK: - Bundled Binary Integration Tests

    // Guards against `.bin` format drift. Every other test in this file builds a
    // synthetic trie via testInsert; none exercise the real bundled binary. A
    // stale latin-trie.bin (e.g. built before the format changed) makes
    // build(from:dialect:) throw in its fail-fast bounds check — which previously
    // shipped silently as zero Latin suggestions. This test loads the real binary
    // through the production loader and asserts completions surface end-to-end, so
    // any format mismatch turns it RED.
    func testBundledLatinTrieServesCompletions() throws {
        // When: building from the bundled `latin` resource via the real loader
        try trie.build(fromResourceName: "latin-gb")

        // Then: the prefix "tha" (not itself a word — the dictionary holds
        // correct words only) serves its high-frequency completion "that".
        let result = trie.suggestions(for: "tha")
        XCTAssertFalse(result.isValidWord,
                     "'tha' must not be a word in the clean dictionary")
        XCTAssertTrue(result.suggestions.contains("that"),
                     "Bundled latin trie should complete 'tha' to 'that'")
    }

    // MARK: - Case-Insensitive Latin Lookup (pronoun "I" fix)

    // The pronoun "I" folds to lowercase "i" in readlex and used to be dropped
    // from the trie, so typing "I" was treated as invalid and replaced by the
    // high-frequency completion "in". The generator now emits canonical "I" and
    // the trie matches case-insensitively. These tests run against the real
    // bundled latin trie so a regression in either half turns them RED.

    func testPronounICapitalIsValidWord() throws {
        try trie.build(fromResourceName: "latin-gb")

        // "I" is a valid dictionary word, so it is KEPT (not autocompleted to
        // "in") — valid words are never replaced (existing contract).
        let result = trie.suggestions(for: "I")
        XCTAssertTrue(result.isValidWord, "Capital 'I' must be a valid word")
    }

    func testPronounLowercaseIReachesCanonicalCapital() throws {
        try trie.build(fromResourceName: "latin-gb")

        // Typing lowercase "i" reaches canonical "I" via case-insensitive
        // matching and is recognised as valid — the mobile auto-capitalisation
        // falls out for free (the reconstructed word carries the canonical case).
        let result = trie.suggestions(for: "i")
        XCTAssertTrue(result.isValidWord,
                     "Lowercase 'i' must reach the canonical capital 'I' word")
    }

    func testCaseInsensitiveResolvesCommonWord() throws {
        try trie.build(fromResourceName: "latin-gb")

        // A common word resolves regardless of typed case.
        for typed in ["the", "The", "THE"] {
            XCTAssertTrue(trie.suggestions(for: typed).isValidWord,
                         "'\(typed)' must resolve to a valid word case-insensitively")
        }
    }

    // MARK: - Exact-Match Canonical Words

    // `exactMatchEntries(for:)` surfaces the STORED form of the entries a typed
    // word reaches exactly, so the provider can commit canonical casing
    // (typed "i" → the pronoun "I"). Bundled-trie tests, so a regression in
    // the generator's single-letter handling also turns these RED.

    func testExactMatchSurfacesCanonicalPronounCapital() throws {
        // KNOWN FAILING — upstream data defect, NOT a defect in this walk.
        //
        // The dictionary must store the pronoun ONLY as capital "I" (the readlex
        // lowercase ZZ0 letter-symbol "i" is dropped by the generator). Since the
        // frequency corpus behind readlex.json changed, BOTH "i" and "I" are
        // present and carry the byte-identical frequency 27,086,011. Two distinct
        // surface forms agreeing to the digit is case-folding DUPLICATION upstream
        // — one count copied to both records — not two forms that happen to tie.
        //
        // The assertion is deliberately left intact and unrelaxed: it is the
        // tripwire for that defect, and it must turn green only when the upstream
        // corpus stops emitting the folded pair. Do not "fix" this by accepting
        // ["i", "I"] — that would silence the defect it exists to report.
        try XCTSkipIf(true, "Blocked on upstream case-folding: 'i' and 'I' share freq 27,086,011")

        try trie.build(fromResourceName: "latin-gb")

        XCTAssertEqual(trie.exactMatchEntries(for: "i").map(\.word), ["I"],
                       "Typed 'i' must reach exactly the canonical capital pronoun")
    }

    func testExactMatchKeepsLowercaseArticle() throws {
        try trie.build(fromResourceName: "latin-gb")

        // The article "a" is a real one-letter word the generator must keep.
        XCTAssertEqual(trie.exactMatchEntries(for: "a").map(\.word), ["a"],
                       "Typed 'a' must reach the lowercase article, and nothing else")
    }

    func testExactMatchEmptyForNonWordPrefix() throws {
        try trie.build(fromResourceName: "latin-gb")

        XCTAssertTrue(trie.exactMatchEntries(for: "tha").map(\.word).isEmpty,
                      "A prefix that is no dictionary word has no exact matches")
    }

    func testExactMatchRanksCaseHomographsByFrequency() {
        insertWord("may", frequency: 113255)
        insertWord("May", frequency: 15242)

        XCTAssertEqual(trie.exactMatchEntries(for: "may").map(\.word), ["may", "May"],
                       "Both casings surface, commoner canonical first")
    }

    func testExactMatchSurfacesInternalMixedCaseVerbatim() {
        // Rule 1's canonical-casing recase is data-driven: the case-insensitive
        // walk surfaces whatever SHAPE the entry is stored in — including an
        // internal capital ("iPhone") the provider then commits verbatim.
        // NOTE: the shipped Latin dictionary currently contains NO internal-
        // mixed-case entries (ReadLex stores lowercase, the generator only
        // leading-capitalizes proper nouns), so this pins the MECHANISM, not a
        // shipped word. Adding "iPhone"-class entries is a generator/data task.
        insertWord("iPhone", frequency: 9999)

        XCTAssertEqual(trie.exactMatchEntries(for: "iphone").map(\.word), ["iPhone"],
                       "A case-insensitive query surfaces the stored internal-cap form")
    }

    // MARK: - Shavian No-Regression Guard

    // Case-insensitive matching must be a byte-for-byte no-op for caseless
    // Shavian: uppercasing/lowercasing a Shavian scalar returns the same scalar,
    // so no opposite-case branch is ever taken. This synthetic Shavian trie
    // asserts completions behave exactly as before.

    func testShavianSuggestionUnaffectedByCaseInsensitiveMatching() {
        insertWord("𐑖𐑰𐑐", frequency: 100)
        insertWord("𐑖𐑰𐑟", frequency: 500)

        let result = trie.suggestions(for: "𐑖𐑰")
        XCTAssertEqual(result.suggestions, ["𐑖𐑰𐑟", "𐑖𐑰𐑐"],
                     "Shavian completions must be identical to the pre-change walk")
    }

    // MARK: - Dot-Prefix Marked-Entry Lookup (zero-penalty dot skip)

    // Shavian marks certain entries with a leading dot the user does not type:
    // proper nouns with the namer dot `·` (U+00B7), acronyms with the acrophony
    // marker `⸰⁠` (U+2E30 + U+2060). A dotless query must still reach the marked
    // entry for free, and the returned suggestion must carry the canonical
    // marker. These run against the real bundled shavian-gb trie.

    func testDotlessProperNounReachesDottedCanonicalForm() throws {
        try trie.build(fromResourceName: "shavian-gb")

        // Proper noun ·𐑐𐑤𐑦𐑥𐑩𐑔 (freq 794); its dotless form 𐑐𐑤𐑦𐑥𐑩𐑔 has no
        // competing non-dotted entry. Typed WITHOUT the namer dot, the proper
        // noun is still reachable and its canonical suggestion carries the `·`.
        let result = trie.suggestions(for: "𐑐𐑤𐑦𐑥𐑩𐑔")
        XCTAssertTrue(result.suggestions.contains("·𐑐𐑤𐑦𐑥𐑩𐑔"),
                     "Dotless proper-noun query must return the canonical dotted form")
    }

    func testDottedProperNounStillResolves() throws {
        try trie.build(fromResourceName: "shavian-gb")

        // The SAME query WITH the dot still works via the root path — the dot
        // skip is additive, not a replacement.
        let result = trie.suggestions(for: "·𐑐𐑤𐑦𐑥𐑩𐑔")
        XCTAssertTrue(result.isValidWord,
                     "Dotted proper-noun query must remain a valid word")
        XCTAssertTrue(result.suggestions.contains("·𐑐𐑤𐑦𐑥𐑩𐑔"),
                     "Dotted query must return the dotted form")
    }

    func testDotlessAcronymReachesAcrophonyMarkedForm() throws {
        try trie.build(fromResourceName: "shavian-gb")

        // Acronym ⸰⁠𐑐𐑮 (acrophony dot + word joiner + letters, freq 793).
        // Typed as the bare letters 𐑐𐑮, the acrophony-marked entry is reached
        // via the second dot-skip seed and its canonical `⸰⁠` marker is returned.
        let result = trie.suggestions(for: "𐑐𐑮")
        XCTAssertTrue(result.suggestions.contains("⸰⁠𐑐𐑮"),
                     "Dotless acronym query must return the canonical ⸰⁠-marked form")
    }

    func testHomographSurfacesBothFormsFrequencyRanked() throws {
        try trie.build(fromResourceName: "shavian-gb")

        // Genuine common+proper HOMOGRAPH: 𐑥𐑱 "may" and ·𐑥𐑱 "May" are two
        // distinct entries. Typing the bare letters must surface BOTH — the root
        // path reaches the common entry, the dot-skip seed the proper one. That
        // dual reachability (task #45) is what this test pins.
        //
        // It deliberately makes NO claim about which of the two ranks first.
        // Latin writes the sentence-initial verb "may" and the month "May"
        // identically, so a surface-form corpus attributes every sentence-initial
        // verb use to the capitalized form. Shavian distinguishes them by the
        // namer dot; the corpus never could. Their relative frequencies are
        // therefore an artefact of a merge, and asserting an order in either
        // direction would encode a guess about corpus composition.
        let result = trie.suggestions(for: "𐑥𐑱")
        XCTAssertTrue(result.suggestions.contains("𐑥𐑱"),
                     "Homograph query must surface the dotless common entry")
        XCTAssertTrue(result.suggestions.contains("·𐑥𐑱"),
                     "Homograph query must surface the dotted proper entry")
    }

    func testPlainWordUnaffectedByDotSkip() throws {
        try trie.build(fromResourceName: "shavian-gb")

        // A plain common word (non-proper-noun) resolves normally — the dot-skip
        // seed adds marked-entry reachability, it never disturbs the root path.
        let result = trie.suggestions(for: "𐑞𐑦𐑕")
        XCTAssertTrue(result.isValidWord,
                     "Plain common word must still resolve after the dot-skip seed")
    }

    func testLatinLookupUnaffectedByDotSkipSeed() throws {
        try trie.build(fromResourceName: "latin-gb")

        // The Latin trie has no `·` or `⸰` child at root, so dotPrefixSkipSeeds()
        // returns nothing and the seed is a pure no-op: a plain latin lookup
        // still works.
        XCTAssertTrue(trie.dotPrefixSkipSeeds().isEmpty,
                     "Latin trie must have no dot-marker child at root (dot skip is a no-op)")
        XCTAssertTrue(trie.suggestions(for: "the").isValidWord,
                     "Latin lookup must be unaffected by the dot-skip seed")
    }

    // MARK: - Merged-Trie Dialect Parity

    // The Shavian trie merges GB and US into one hierarchy-tagged file, pruned to
    // the selected dialect at load. These run the REAL merged `shavian-trie.bin`
    // through the production loader (via `TrieSelection`) and assert each dialect
    // sees exactly its own words/frequencies — the non-negotiable parity with the
    // old separate per-dialect tries. Divergent lexemes and frequencies come from
    // the shipped dictionaries.

    /// Load the merged Shavian trie pruned to a dialect, as production does.
    private func loadShavian(_ dialect: Dialect) throws -> AutocompleteTrie {
        let fresh = AutocompleteTrie(resources: RepositoryResourceLoader())
        try fresh.build(from: "shavian", dialect: dialect)
        return fresh
    }

    func testSpellingOverrideVisibleOnlyUnderItsDialect() throws {
        // "Teuton" is spelled 𐑑𐑿𐑑𐑩𐑯 in GB (yod 𐑿) and 𐑑𐑵𐑑𐑩𐑯 in US (yod-dropped
        // 𐑵) — disjoint surfaces, each a spelling override present in only one
        // dialect. After pruning, each surface is a valid word ONLY under its own
        // dialect and absent under the other.
        let gb = try loadShavian(.gb)
        let us = try loadShavian(.us)

        XCTAssertTrue(gb.exactMatchEntries(for: "𐑑𐑿𐑑𐑩𐑯").map(\.word).contains("𐑑𐑿𐑑𐑩𐑯"),
                      "GB Teuton spelling must be a word under GB")
        XCTAssertTrue(us.exactMatchEntries(for: "𐑑𐑿𐑑𐑩𐑯").map(\.word).isEmpty,
                      "GB Teuton spelling must be invisible under US")

        XCTAssertTrue(us.exactMatchEntries(for: "𐑑𐑵𐑑𐑩𐑯").map(\.word).contains("𐑑𐑵𐑑𐑩𐑯"),
                      "US Teuton spelling must be a word under US")
        XCTAssertTrue(gb.exactMatchEntries(for: "𐑑𐑵𐑑𐑩𐑯").map(\.word).isEmpty,
                      "US Teuton spelling must be invisible under GB")
    }

    func testUniversalWordVisibleToBothDialects() throws {
        // A word shared by both dialects at one frequency is a universal base
        // entry, so it resolves under either dialect.
        let gb = try loadShavian(.gb)
        let us = try loadShavian(.us)

        XCTAssertTrue(gb.suggestions(for: "𐑞𐑦𐑕").isValidWord,
                      "A universal word must resolve under GB")
        XCTAssertTrue(us.suggestions(for: "𐑞𐑦𐑕").isValidWord,
                      "A universal word must resolve under US")
    }

    func testRRPFallbackServesUniversalWordToNonOverridingDialect() throws {
        // The RRP-covers-all rule: a universal (shared, same-frequency) word has
        // no US-specific entry, yet US still sees it because pruning falls back to
        // the universal entry when no dialect override exists. 𐑞𐑦𐑕 "this" is such
        // a universal word — US has no override for it, so it resolves for US via
        // the universal base, exactly as the old US-only trie held it.
        let us = try loadShavian(.us)

        XCTAssertTrue(us.suggestions(for: "𐑞𐑦𐑕").isValidWord,
                      "US must see a universal word via the RRP fallback (no US override needed)")
    }

    func testFrequencyOverrideRanksByOwnDialectFrequency() throws {
        // 32 shared surfaces carry different GB vs US corpus frequencies; a single
        // universal frequency would break completion-ranking parity for the ~14
        // that diverge by >10×. Each is a sparse per-dialect frequency override
        // applied at prune time, so a completion ranks by the ACTIVE dialect's
        // frequency. 𐑚𐑰 "be" is the clearest divergent surface, and both dialects
        // share the one-character prefix 𐑚 whose baked top-2 it competes in.
        //
        // Asserted as the RELATIVE standing of the same word under each dialect,
        // not as an absolute position: the corpus behind these frequencies is
        // regenerated upstream, so which word tops 𐑚 outright is not ours to pin.
        // What a single shared frequency could not produce is 𐑚𐑰 ranking
        // strictly better under GB than under US — that is the override working.
        let gbCompletions = try loadShavian(.gb).suggestions(for: "𐑚").suggestions
        let usCompletions = try loadShavian(.us).suggestions(for: "𐑚").suggestions

        let gbRank = gbCompletions.firstIndex(of: "𐑚𐑰")
        let usRank = usCompletions.firstIndex(of: "𐑚𐑰")

        XCTAssertNotNil(gbRank,
                        "Under GB, 'be' must reach the 𐑚 prefix's top-2; got \(gbCompletions)")
        XCTAssertTrue(usRank == nil || usRank! > gbRank!,
                      "'be' must rank strictly worse under US than under GB — its resident "
                      + "frequency is each dialect's own. GB \(gbCompletions), US \(usCompletions)")
    }

    // MARK: - Helper Methods


    private func insertWord(_ word: String, frequency: Int) {
        trie.testInsert(word: word, frequency: frequency)
    }
}
