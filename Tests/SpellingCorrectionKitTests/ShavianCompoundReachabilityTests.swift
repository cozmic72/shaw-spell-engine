//
//  ShavianCompoundReachabilityTests.swift
//  SpellingCorrectionKitTests
//
//  Compound and hyphen reachability, and the confusable-letter rules, in the
//  Shavian correction pool, over synthetic vocabularies at the shipped
//  frequencies. Whether the whole dictionary still ranks these swaps first is
//  a data check, in `ShippedDictionaryDataChecks`.
//
//  What the keyboard then DOES with a candidate — auto-apply or offer — is a
//  host decision and is tested with the host.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct ShavianCompoundReachabilityTests {

    private static let hyphenatedEntries = TestTrie.synthetic([
        "𐑧𐑒𐑕-𐑮𐑱": 4_875, "𐑑𐑰-𐑖𐑻𐑑": 5_260, "𐑯𐑴-𐑢𐑳𐑯": 15_212, "𐑚𐑲-𐑚𐑲": 14_436,
        "𐑕𐑴-𐑒𐑷𐑤𐑛": 6_929, "𐑤𐑪𐑙-𐑑𐑻𐑥": 3_403, "𐑚𐑮𐑨𐑯𐑛-𐑯𐑿": 5_151,
        "𐑜𐑫𐑛-𐑤𐑫𐑒𐑦𐑙": 5_762,
    ])

    private static let joinedEntries = TestTrie.synthetic([
        "𐑥𐑱𐑒𐑳𐑐": 12_393, "𐑚𐑨𐑒𐑳𐑐": 11_798,
    ])

    /// The parts every re-entry case composes from, and no compound of them.
    private static let compoundParts = TestTrie.synthetic([
        "𐑒𐑴𐑤𐑛": 99_034, "𐑷𐑤𐑥𐑴𐑕𐑑": 148_405, "𐑷𐑤": 3_544_787, "𐑥𐑴𐑕𐑑": 283_006,
        "𐑢𐑻𐑛𐑟": 98_242, "𐑮𐑱𐑭𐑤": 39, "𐑤𐑱𐑛𐑦": 147_121, "𐑕𐑑𐑮𐑰𐑑": 48_363,
        "𐑥𐑰𐑑𐑦𐑙": 97_361, "𐑓𐑪𐑤𐑴": 96_529, "𐑕𐑧𐑒𐑕": 96_626, "𐑕𐑧𐑯𐑕": 96_442,
        "𐑑𐑲𐑥": 1_454_164, "𐑞𐑨𐑑": 10_203_742, "𐑲": 27_205_606, "𐑞𐑦𐑕": 5_739_788,
        "𐑦𐑟": 7_400_675, "𐑞": 22_761_659, "𐑤𐑲𐑒": 2_983_027, "𐑦𐑑": 13_631_703,
        "𐑒𐑨𐑯": 3_826_118, "𐑿": 28_802_313, "𐑕𐑰": 1_879_135, "𐑢𐑰": 6_762_877,
        "𐑣𐑨𐑝": 4_764_010, "𐑑𐑵": 1_787_122, "𐑢𐑧𐑯𐑑": 321_824,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    /// Only the hyphenated entry spells the joined form, so it is the only
    /// reading. No adjacency map is passed: the shipped Shavian keyboard has no
    /// adjacency table, so this is the live configuration.
    @Test(arguments: [
        ("𐑧𐑒𐑕𐑮𐑱", "𐑧𐑒𐑕-𐑮𐑱"),            // x-ray
        ("𐑑𐑰𐑖𐑻𐑑", "𐑑𐑰-𐑖𐑻𐑑"),            // t-shirt
        ("𐑯𐑴𐑢𐑳𐑯", "𐑯𐑴-𐑢𐑳𐑯"),            // no-one
        ("𐑚𐑲𐑚𐑲", "𐑚𐑲-𐑚𐑲"),              // bye-bye
        ("𐑕𐑴𐑒𐑷𐑤𐑛", "𐑕𐑴-𐑒𐑷𐑤𐑛"),          // so-called
        ("𐑤𐑪𐑙𐑑𐑻𐑥", "𐑤𐑪𐑙-𐑑𐑻𐑥"),          // long-term
        ("𐑚𐑮𐑨𐑯𐑛𐑯𐑿", "𐑚𐑮𐑨𐑯𐑛-𐑯𐑿"),        // brand-new
        ("𐑜𐑫𐑛𐑤𐑫𐑒𐑦𐑙", "𐑜𐑫𐑛-𐑤𐑫𐑒𐑦𐑙"),      // good-looking
    ])
    func runTogetherCompoundReachesItsHyphenatedShavianEntry(
        typed: String, hyphenated: String
    ) {
        let pool = Self.hyphenatedEntries.preTruncationCorrections(
            for: typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains(hyphenated),
                "\(typed) must reach \(hyphenated); got \(pool.prefix(8))")
    }

    /// Hyphen removal in Shavian — the same transition and the same weight as
    /// the Latin cases, exercised through the other script to pin that the code
    /// path really is script-agnostic.
    ///
    /// Pins the DERIVATION (exactly one edit), not presence: ordinary deletion
    /// would also reach the joined word, so only the cost distinguishes them.
    @Test(arguments: [
        ("𐑥𐑱𐑒-𐑳𐑐", "𐑥𐑱𐑒𐑳𐑐"),        // make-up  -> makeup
        ("𐑚𐑨𐑒-𐑳𐑐", "𐑚𐑨𐑒𐑳𐑐"),        // back-up  -> backup
    ])
    func aTypedShavianHyphenIsRemovedToReachTheJoinedEntry(typed: String, joined: String) {
        let pool = Self.joinedEntries.preTruncationCorrections(
            for: typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        )
        guard let correction = pool.first(where: { $0.word == joined }) else {
            Issue.record("\(typed) must reach \(joined) by hyphen removal; got \(pool.prefix(6).map(\.word))")
            return
        }
        #expect(correction.substitutionCount == 1,
                "\(joined) must cost exactly the one removal edit; got \(correction.substitutionCount)")
    }

    // MARK: - Shape and GOOSE/FOOT confusion

    /// The intended words, and what the shipped dictionary ranks at the top of
    /// the pool for these inputs both with the confusable-pair rules and
    /// without them — the words a swap must beat.
    private static let confusables = TestTrie.synthetic([
        "𐑛𐑴𐑯𐑑": 4_132_617, "𐑛𐑴𐑥𐑛": 93, "𐑛𐑴𐑥": 3_519, "𐑑": 17_099_834, "𐑛𐑴𐑥𐑱𐑯": 2_069,
        "𐑑𐑵": 1_787_122, "𐑛𐑴𐑑𐑦𐑙": 261, "𐑤𐑧𐑑𐑕": 433_288, "𐑮𐑨𐑑𐑕": 11_046,
        "·𐑨𐑤𐑑𐑕𐑣𐑲𐑥𐑼": 2_014, "𐑓𐑤𐑨𐑑𐑕": 2_230, "𐑤𐑨𐑑𐑦𐑯": 10_223, "𐑕𐑤𐑨𐑑𐑕": 237,
        "𐑤𐑨𐑑𐑦𐑕": 170, "𐑐𐑤𐑨𐑑𐑕": 122, "𐑔𐑨𐑙𐑒": 773_577, "𐑔𐑨𐑙𐑒𐑕": 395_690,
        "𐑐𐑤𐑰𐑟": 842_687, "𐑐𐑤𐑰𐑟𐑛": 23_158, "𐑚𐑮𐑰𐑟": 6_478, "𐑚𐑤𐑰𐑛𐑟": 1_129,
        "𐑚𐑤𐑰𐑐": 23_861, "𐑚𐑤𐑰𐑛𐑦𐑙": 20_017, "𐑚𐑰𐑟": 6_622, "𐑤𐑰𐑟": 294,
        "𐑚𐑰𐑟𐑢𐑨𐑒𐑕": 357, "𐑩𐑚𐑬𐑑": 2_487_348, "𐑩𐑚𐑬𐑑-𐑓𐑱𐑕": 102, "𐑩": 14_333_787,
        "𐑐𐑬𐑑": 607, "𐑐𐑬𐑑𐑦𐑙": 518, "𐑓𐑬𐑯𐑛": 337_382, "𐑓𐑬𐑯𐑛𐑱𐑖𐑩𐑯": 9_122,
        "𐑝𐑬𐑛": 1_450, "𐑴𐑯𐑤𐑦": 887_363, "𐑴𐑯": 352_542, "𐑮𐑦𐑑𐑻𐑯": 89_451,
        "𐑮𐑦𐑥𐑧𐑥𐑚𐑼": 358_291, "𐑴𐑯𐑦𐑙": 1_532, "𐑤𐑫𐑒𐑦𐑙": 326_550,
        "𐑤𐑫𐑒𐑦𐑙-𐑜𐑤𐑭𐑕": 83, "·𐑤𐑵𐑒𐑩𐑕": 12_659, "𐑤𐑵𐑟𐑦𐑙": 38_585, "𐑤𐑫𐑒": 1_348_467,
        "𐑦𐑙𐑜𐑤𐑦𐑖": 55_677, "𐑒𐑵𐑦𐑙": 1_609, "·𐑤𐑵": 14_221, "𐑒𐑦𐑙": 118_230, "𐑤𐑵": 5_893,
        "𐑑𐑮𐑵𐑔": 148_389, "𐑑𐑮𐑵𐑔𐑓𐑩𐑤": 1_650, "·𐑑𐑮𐑫𐑼𐑴": 266, "·𐑑𐑮𐑫𐑣𐑰𐑘𐑴": 214,
    ], corpusTotal: TestTrie.shippedShavianGBCorpusTotal)

    /// One letter swapped for the one it is confusable with, in a word common
    /// enough that nothing should outrank it.
    ///
    /// A real gate: remove a pair's row and its cases go red — a deletion,
    /// completion or re-entry reaches another word instead, or nothing is
    /// offered at all. So does pricing a row past what its cases' rivals score
    /// (measured: 𐑯/𐑥 and 𐑤/𐑮 fail at 15, not at 10). The knee each weight sits
    /// at is measured over a typo corpus (see the weight constants); these
    /// cases do not pin it.
    ///
    /// `𐑤𐑵𐑒𐑦𐑙` is the exception, kept deliberately: it reaches looking first
    /// with or without 𐑵/𐑫, by two other edits, so it pins that the pair's
    /// pricing does not break a case that already works.
    @Test(arguments: [
        ("𐑛𐑴𐑥𐑑", "𐑛𐑴𐑯𐑑"),        // don't, 𐑥 for 𐑯
        ("𐑤𐑨𐑑𐑕", "𐑤𐑧𐑑𐑕"),        // lets, 𐑨 for 𐑧
        ("𐑔𐑧𐑙𐑒", "𐑔𐑨𐑙𐑒"),        // thank, 𐑧 for 𐑨
        ("𐑚𐑤𐑰𐑟", "𐑐𐑤𐑰𐑟"),        // please, 𐑚 for 𐑐
        ("𐑩𐑐𐑬𐑑", "𐑩𐑚𐑬𐑑"),        // about, 𐑐 for 𐑚
        ("𐑝𐑬𐑯𐑛", "𐑓𐑬𐑯𐑛"),        // found, 𐑝 for 𐑓
        ("𐑴𐑯𐑮𐑦", "𐑴𐑯𐑤𐑦"),        // only, 𐑮 for 𐑤
        ("𐑤𐑵𐑒𐑦𐑙", "𐑤𐑫𐑒𐑦𐑙"),      // looking, 𐑵 for 𐑫
        ("𐑑𐑮𐑫𐑔", "𐑑𐑮𐑵𐑔"),        // truth, 𐑫 for 𐑵
    ])
    func aConfusableLetterSwapIsCorrectedToTheIntendedWord(typed: String, intended: String) {
        #expect(!Self.confusables.suggestions(for: typed).isValidWord,
                "\(typed) must NOT itself be an entry, or there is nothing to correct")

        let top = Self.confusables.lookUp(
            typed,
            rules: SpellingCorrectionRules.directedRules,
            reachableLigatures: [:],
            maxResults: 5
        ).corrections.map(\.word)
        #expect(top.first == intended,
                "\(typed) must correct to \(intended); got \(top)")
    }

    // MARK: - Affix reachability without grafting (Shavian half)
    //
    // The Latin counterparts live in `LatinSpellingCorrectionTests`; see the
    // "AFFIX GRAFTING" note on `insertableSeparators` for the measurements.
    // Shavian matters independently here because its affixes are PHONETIC, not
    // orthographic — English `-s` is 𐑕 after a voiceless stem and 𐑟 after a
    // voiced one — so a plain string-suffix graft is not even the right shape.

    /// DIRECTED CHANGE: the expected rendering is now space-joined rather than
    /// hyphenated, following the reversal recorded on `rootReentrySeparator`.
    /// The cases and the derivation assertion are otherwise untouched.
    ///
    /// Arbitrary two-word compounds: neither the joined form NOR the separated
    /// form is an entry (both asserted), so only root re-entry can
    /// produce the candidate. These pairings are deliberately arbitrary rather
    /// than idiomatic — that IS the requirement being tested, that it must be
    /// possible to join any-string-of-words.
    @Test(arguments: [
        ("𐑒𐑴𐑤𐑛𐑷𐑤𐑥𐑴𐑕𐑑", "𐑒𐑴𐑤𐑛 𐑷𐑤𐑥𐑴𐑕𐑑"),   // cold + almost
        ("𐑢𐑻𐑛𐑟𐑮𐑱𐑭𐑤", "𐑢𐑻𐑛𐑟 𐑮𐑱𐑭𐑤"),         // words + real
        ("𐑤𐑱𐑛𐑦𐑕𐑑𐑮𐑰𐑑", "𐑤𐑱𐑛𐑦 𐑕𐑑𐑮𐑰𐑑"),       // lady + street
        ("𐑥𐑰𐑑𐑦𐑙𐑓𐑪𐑤𐑴", "𐑥𐑰𐑑𐑦𐑙 𐑓𐑪𐑤𐑴"),       // meeting + follow
        ("𐑕𐑧𐑒𐑕𐑕𐑧𐑯𐑕", "𐑕𐑧𐑒𐑕 𐑕𐑧𐑯𐑕"),           // sex + sense
    ])
    func arbitraryShavianCompoundIsReachedByRootReentry(
        typed: String, separated: String
    ) {
        #expect(!Self.compoundParts.suggestions(for: typed).isValidWord,
                "\(typed) must NOT be an entry, or this proves nothing")
        #expect(!Self.compoundParts.suggestions(for: separated).isValidWord,
                "\(separated) must NOT be a single entry, or separator insertion already reached it")

        let pool = Self.compoundParts.preTruncationCorrections(
            for: typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        )
        guard let compound = pool.first(where: { $0.word == separated }) else {
            Issue.record("\(typed) must reach \(separated) by root re-entry; got \(pool.prefix(8).map(\.word))")
            return
        }
        // Pins the DERIVATION: exactly the one re-entry edit, which no other
        // transition in the walk can produce for a separator that is in no key.
        #expect(compound.substitutionCount == 1,
                "\(separated) must cost exactly the one re-entry edit; got \(compound.substitutionCount)")
    }

    /// Re-entry RECURSES in Shavian as in Latin, and a composition stays within
    /// `rootReentryMaximumParts`.
    ///
    /// This previously asserted at most ONE re-entry per walk, on the grounds
    /// that a third part "would open the unbounded n-way split of the input".
    /// The split is in fact bounded by the input — every re-entry consumes at
    /// least one typed character — so `𐑒𐑴𐑤𐑛𐑷𐑤𐑥𐑴𐑕𐑑` -> `𐑒𐑴𐑤𐑛 𐑷𐑤 𐑥𐑴𐑕𐑑`
    /// is a correct three-word split rather than a defect. What still needs
    /// guarding is unbounded recursion.
    ///
    /// Depth is limited by the SCORE, not by this cap: each part multiplies in
    /// another probability below 1 (see `composedLogFrequency`). The cap is a
    /// runaway guard sitting far above anything real input reaches.
    @Test(arguments: ["𐑒𐑴𐑤𐑛𐑷𐑤𐑥𐑴𐑕𐑑", "𐑢𐑻𐑛𐑟𐑮𐑱𐑭𐑤"])
    func shavianRootReentryStaysWithinTheMaximumPartCount(typed: String) {
        let pool = Self.compoundParts.preTruncationCorrections(
            for: typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).map(\.word)
        for word in pool {
            let parts = word.filter { $0 == AutocompleteTrie.rootReentrySeparator }.count + 1
            #expect(parts <= AutocompleteTrie.rootReentryMaximumParts,
                    "\(word) has \(parts) parts — above rootReentryMaximumParts")
        }
    }

    /// That re-entry recurses AT ALL, in Shavian. The Latin counterpart carries
    /// the full rationale; the short of it is that the cap test above is an
    /// upper bound and stays green when the recursion is removed, because two
    /// parts is also `<= rootReentryMaximumParts`.
    ///
    /// Each `typed` is asserted absent, and so is its space-joined form, so
    /// only re-entry can produce the candidate. `substitutionCount` pins the
    /// derivation: one re-entry per join, so a three-part split costs two.
    ///
    /// Passes `shavianLengthPenaltyExponent` rather than taking the signature's
    /// Latin default — a Shavian assertion scored on the Latin curve would
    /// silently stop describing the shipped configuration the moment the two
    /// exponents diverge.
    @Test(arguments: [
        ("𐑑𐑲𐑥𐑞𐑨𐑑𐑲", "𐑑𐑲𐑥 𐑞𐑨𐑑 𐑲"),        // time that i
        ("𐑞𐑦𐑕𐑦𐑟𐑞", "𐑞𐑦𐑕 𐑦𐑟 𐑞"),          // this is the
        ("𐑲𐑤𐑲𐑒𐑦𐑑", "𐑲 𐑤𐑲𐑒 𐑦𐑑"),          // i like it
        ("𐑒𐑨𐑯𐑿𐑕𐑰", "𐑒𐑨𐑯 𐑿 𐑕𐑰"),          // can you see
        ("𐑢𐑰𐑣𐑨𐑝𐑑𐑵", "𐑢𐑰 𐑣𐑨𐑝 𐑑𐑵"),        // we have to
        ("𐑢𐑧𐑯𐑑𐑑𐑵𐑞", "𐑢𐑧𐑯𐑑 𐑑𐑵 𐑞"),        // went to the
    ])
    func shavianRootReentryRecursesToSplitARunOfThreeJoinedWords(
        typed: String, separated: String
    ) {
        #expect(!Self.compoundParts.suggestions(for: typed).isValidWord,
                "\(typed) must NOT be an entry, or there is nothing to split")
        #expect(!Self.compoundParts.suggestions(for: separated).isValidWord,
                "\(separated) must NOT be a single entry, or plain descent reaches it")

        let pool = Self.compoundParts.preTruncationCorrections(
            for: typed,
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        )
        guard let split = pool.first(where: { $0.word == separated }) else {
            Issue.record("\(typed) must reach \(separated) by recursive root re-entry; got \(pool.prefix(8).map(\.word))")
            return
        }
        #expect(split.substitutionCount == 2,
                "\(separated) must cost exactly its two re-entry edits; got \(split.substitutionCount)")
    }

    /// DIRECTED CHANGE. This test previously pinned the opposite — that root
    /// re-entry synthesizes ONLY a hyphen, never a space. That decision has been
    /// reversed: a grafted separator is by construction one the dictionary does
    /// not attest for this compound, so it must not make a hyphen's spelling
    /// claim. See `rootReentrySeparator`.
    ///
    /// The ONE-RENDERING half of the original assertion is kept and is still the
    /// point: exactly one of the two spellings may be emitted, because the
    /// separator is synthesized and there is no signal to rank a twin. Only the
    /// polarity flips — the space is now the attested-by-construction one and
    /// the hyphen is the forbidden twin.
    @Test func shavianRootReentrySynthesizesASpaceAndNeverAHyphenatedTwin() {
        #expect(AutocompleteTrie.rootReentrySeparator == " ")
        let pool = Self.compoundParts.preTruncationCorrections(
            for: "𐑒𐑴𐑤𐑛𐑷𐑤𐑥𐑴𐑕𐑑",
            rules: SpellingCorrectionRules.directedRules,
            lengthPenaltyExponent: AutocompleteTrie.shavianLengthPenaltyExponent,
            reachableLigatures: [:]
        ).map(\.word)
        #expect(pool.contains("𐑒𐑴𐑤𐑛 𐑷𐑤𐑥𐑴𐑕𐑑"),
                "the space-joined compound must be reachable, or this guards nothing")
        #expect(!pool.contains("𐑒𐑴𐑤𐑛-𐑷𐑤𐑥𐑴𐑕𐑑"),
                "no hyphenated twin may be synthesized; got \(pool.prefix(6))")
    }

    /// The duplicate-slot problem hyphen-only grafting was avoiding rather than
    /// solving, now that both transitions can spell the same string.
    ///
    /// When a compound is reachable BOTH by root re-entry (graft `each` + ` ` +
    /// `other`) and by edge-backed separator insertion (descend the space edge
    /// of the real entry `each other`), the two are different landings that
    /// produce identical text. Before the separator changed they rendered
    /// differently and the collision was invisible; now one spelling must appear
    /// exactly ONCE in the pool, or a single hypothesis eats two of the three
    /// visible suggestion slots.
    @Test func aCompoundReachableByBothTransitionsAppearsOnlyOnceInThePool() {
        let trie = TestTrie.synthetic(
            ["each": 211_943, "other": 572_005, "each other": 0],
            corpusTotal: TestTrie.shippedLatinCorpusTotal
        )

        let pool = trie.preTruncationCorrections(
            for: "eachother",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }

        #expect(pool.contains("each other"),
                "reachable by both transitions, or this guards nothing; got \(pool.prefix(6))")
        #expect(pool.filter { $0 == "each other" }.count == 1,
                "one spelling is one candidate; got \(pool.prefix(6))")
    }
}
