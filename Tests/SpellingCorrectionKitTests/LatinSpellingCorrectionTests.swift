//
//  LatinSpellingCorrectionTests.swift
//  SpellingCorrectionKitTests
//
//  The Latin correction walk: which words a misspelling reaches, and how they
//  rank.
//
//  Most vocabularies hold the intended words and the words the shipped
//  dictionary ranked near the top of the pool for the same inputs, at their
//  shipped frequencies and padded to its corpus total: a data change cannot
//  move these, and an engine change still meets the competition that
//  mattered. The few that state a narrower competition say what they hold.
//  What the shipped data must deliver is in `ShippedDictionaryDataChecks`.
//
//  Asserted on the ranked pool rather than on any keyboard's strip. The
//  auto-apply DECISION — whether the keyboard replaces what the user typed —
//  is a host policy and is tested with the host.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct LatinSpellingCorrectionTests {

    private func topCorrections(for typed: String, in trie: AutocompleteTrie) -> [String] {
        trie.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections.map { $0.word }
    }

    private static let classic = TestTrie.synthetic([
        "received": 17_604, "receive": 12_349, "receiving": 5_767, "deceive": 2_743,
        "believe": 210_477, "believed": 15_424, "believing": 7_253, "believable": 1_191,
        "weird": 78_317, "wired": 2_468, "weirdo": 1_527, "wires": 4_496, "separate": 15_246,
        "separated": 6_667, "desperate": 19_211, "separation": 3_719, "that": 6_973_431,
        "they": 3_060_204, "there": 2_298_968, "that's": 2_097_025, "definitely": 71_524,
        "defiantly": 120, "definite": 3_634, "like": 2_175_331, "lying": 69_658,
        "occurred": 5_238, "occurrence": 885, "accrued": 65, "accursed": 737, "address": 32_992,
        "arrest": 34_752, "addresses": 2_780, "arrested": 25_170, "occasion": 11_144,
        "occasionally": 5_064, "location": 22_282, "tomorrow": 248_112, "tomorrows": 335,
        "to-morrow": 161, "until": 216_759, "let": 954_106, "untold": 700, "attendance": 1_903,
        "attendances": 24, "at": 2_431_398, "tendencies": 1_009, "responsible": 36_781,
        "responsibility": 28_183,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    @Test(arguments: [
        ("recieve", "receive"),        // ie → ei (the DictionaryLookup gate case)
        ("beleive", "believe"),        // ei → ie
        ("wierd", "weird"),            // ie → ei
        ("seperate", "separate"),      // e → a
        ("thet", "that"),              // e → a on a top-frequency word
        ("definately", "definitely"),  // a → i (weak-vowel triangle)
        ("occured", "occurred"),       // r → rr expansion
        ("adress", "address"),         // d → dd expansion
        ("ocasion", "occasion"),       // c → cc expansion
        ("tomorow", "tomorrow"),       // r → rr expansion
        ("untill", "until"),           // structural double-letter collapse
        ("attendence", "attendance"),  // ence → ance
        ("responsable", "responsible"),// able → ible
    ])
    func classicMisspellingSurfacesCorrectionInTopTwo(typed: String, correct: String) {
        let corrections = topCorrections(for: typed, in: Self.classic)
        #expect(corrections.contains(correct),
                "\(typed) should correct to \(correct); got \(corrections)")
    }

    private static let rareTarget = TestTrie.synthetic([
        "foot": 44_457, "photo": 32_757, "football": 25_398, "photos": 23_035,
        "thought": 345_062, "though": 129_422, "thoughts": 25_436, "through": 359_283,
        "sorry": 818_019, "word": 164_776, "words": 98_234, "sordid": 1_354, "that": 6_973_431,
        "they": 3_060_204, "that's": 2_097_025, "they're": 928_295, "food": 127_657,
        "sort": 107_881,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// RARE-target corrections: the rule coverage is present — the correction
    /// is in the walk's ranked pool — but the unified frequency ranking can
    /// place a commoner one-edit alternative above it in the top-2 ("foto" →
    /// food/foot by deletion outrank the rare "photo", freq 1053). The retired
    /// baked path surfaced these only because its phantom misspelling nodes
    /// were leaves with NO competing candidates; under the unified engine,
    /// frequency decides — the same deliberate design Shavian ships. These
    /// cases pin the REACHABILITY guarantee.
    @Test(arguments: [
        ("foto", "photo"),             // f → ph into a rare word
        ("thout", "thought"),          // t → ght; though/that rank higher
        ("sord", "word"),              // s → w adjacency; the corpus has
                                       // words (24399) and sort (19539)
                                       // narrowly above word (19313)
        ("thay", "they"),              // demoted from the top-2 table above:
                                       // "that" wins because y → t costs the
                                       // same as a → e. The owner's fix is a
                                       // weight — "y-t is less likely than
                                       // e-a" — deferred until the inflection
                                       // work makes calibration worthwhile
    ])
    func rareTargetCorrectionIsReachableInRankedPool(typed: String, correct: String) {
        let pool = Self.rareTarget.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains(correct),
                "\(typed) must reach \(correct) in the ranked pool; got \(pool.prefix(6))")
    }

    // MARK: - Fat-finger (QWERTY adjacency) corrections: one case per
    // adjacency class. None of these is one rule application from its
    // correction — only the adjacency map reaches it.

    private static let fatFinger = TestTrie.synthetic([
        "hello": 405_534, "yellow": 20_893, "fellow": 20_609, "telling": 131_641,
        "the": 22_761_659, "they": 3_060_204, "he": 5_516_364, "here": 3_138_591,
        "computer": 47_672, "computers": 8_561, "computed": 103, "quick": 77_390,
        "quickly": 62_072, "suicide": 31_261, "quack": 1_603, "with": 3_806_977,
        "without": 288_540, "sighs": 68_281, "either": 77_219, "home": 359_566, "bones": 23_625,
        "bone": 19_522, "homes": 11_820, "Theo": 5_348, "Theresa": 3_523,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    @Test(arguments: [
        ("gello", "hello"),            // same-row slip, g beside h
        ("yhe", "the"),                // same-row slip on the top row, y beside t
        ("cimputer", "computer"),      // same-row slip, i beside o (no i↔o rule)
        ("auick", "quick"),            // diagonal slip, a under q
        ("sith", "with"),              // diagonal slip, s under w
        ("bome", "home"),              // vertical slip, b under h
    ])
    func fatFingerSlipSurfacesCorrectionInTopTwo(typed: String, correct: String) {
        let corrections = topCorrections(for: typed, in: Self.fatFinger)
        #expect(corrections.contains(correct),
                "\(typed) should correct to \(correct); got \(corrections)")
    }

    // MARK: - Walk improvements the baked path never had

    @Test func doubledKeySlipIsCorrectedByDeletion() {
        // "thhe" was never a baked entry (not one rule application from any
        // word); the walk's deletion edit — which Latin gains from the shared
        // engine — removes the stray h.
        #expect(topCorrections(for: "thhe", in: Self.fatFinger).contains("the"))
    }

    // MARK: - Phantom-entry wart fix

    private static let bakedPair = TestTrie.synthetic([
        "that": 6_973_431, "that's": 2_097_025, "the": 22_761_659, "this": 5_723_903,
        "they": 3_060_204, "think": 1_129_120,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    @Test func formerBakedMisspellingStillOffersItsCorrection() {
        // The baked pair was "tha" → "the", but the owner wants the zero-edit
        // completion: "tha->that is desirable". "the" costs an a → e edit and
        // stays in the pool behind it.
        #expect(topCorrections(for: "tha", in: Self.bakedPair).first == "that")

        let pool = Self.bakedPair.preTruncationCorrections(
            for: "tha",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains("the"), "the baked pair's target must stay reachable; got \(pool.prefix(6))")
    }

    // MARK: - Dropped inaudible suffix letters (silent e / elided -al-)
    //
    // The most-attested class on published common-misspelling lists that the
    // rule table previously did not encode: the dropped letters need the
    // correction to be LONGER than what was typed, and the walk has no
    // free-standing insertion transition — only a substitution rule whose
    // replacement outgrows its source can lengthen a word. Before the
    // ly ↔ ely / cly ↔ cally / -eable rules, some of these corrections were
    // top-2-reachable anyway, but only as WEAK derivations: two deletions
    // (weight 12) landing on a shared prefix whose completion list happens to
    // contain the intended word — surfacing only because nothing else
    // competes. So these cases pin the DERIVATION, not mere presence: the
    // correction must arrive as a single cheap rule edit. Verified by
    // reverting the rules: every case fails without them (three had no top-2
    // correction at all; the rest surfaced with substitutionCount 2) — except
    // "truely", where a single DELETION also reaches "truly" at count 1, so
    // its assertions hold either way; it stays here to document the symmetric
    // direction, whose real contribution is ranking weight (2.0 vs deletion's
    // 6.0 — the min-merge keeps the cheaper rule derivation).

    private static let droppedSuffix = TestTrie.synthetic([
        "definitely": 71_524, "definition": 4_132, "definitive": 1_331, "decently": 584,
        "absolutely": 84_856, "absolution": 670, "absolute": 10_696, "absolutism": 32,
        "completely": 72_777, "completion": 1_314, "completing": 1_058, "compelling": 1_403,
        "immediately": 44_176, "immediate": 8_061, "mimed": 21, "Italy": 13_890, "dimmed": 106,
        "unfortunately": 29_849, "in": 7_198_280, "fortunately": 6_660, "on": 4_476_342,
        "unfortunate": 8_869, "lovely": 67_236, "lively": 4_065, "Lily": 15_256,
        "loving": 10_819, "truly": 31_514, "true": 213_314, "like": 2_175_331, "grueling": 448,
        "lying": 69_658, "noticeable": 709, "not": 4_259_685, "Isabel": 5_127, "changeable": 211,
        "Chang": 6_138, "able": 147_205, "basically": 26_461, "basic": 12_130, "life": 624_596,
        "publicly": 3_150, "public": 59_687, "ally": 6_793, "all": 3_075_965, "you": 28_787_591,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    @Test(arguments: [
        ("definitly", "definitely"),      // dropped silent e before -ly
        ("absolutly", "absolutely"),
        ("completly", "completely"),
        ("immediatly", "immediately"),
        ("unfortunatly", "unfortunately"),
        ("lovly", "lovely"),
        ("truely", "truly"),              // reverse: intrusive e before -ly
        ("noticable", "noticeable"),      // dropped e after soft c before -able
        ("changable", "changeable"),      // dropped e after soft g before -able
        ("basicly", "basically"),         // elided -al- in -ically adverbs
        ("publically", "publicly"),       // reverse: intrusive -al-
    ])
    func droppedInaudibleSuffixLettersSurfaceAsOneRuleEdit(typed: String, correct: String) {
        let corrections = Self.droppedSuffix.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections
        let match = corrections.first { $0.word == correct }
        #expect(match != nil,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(match?.substitutionCount == 1,
                "\(typed) → \(correct) must be one rule edit, not a multi-deletion derivation")
    }

    // MARK: - Suffix morphology (Latinate spelling the writer cannot hear)
    //
    // /ʃən/ is spelled -tion or -sion by an etymology the writer has no
    // access to ("extention"); consonant-y stems take -ies the writer
    // regularizes to -ys ("companys"); the -ious/-ous choice is likewise
    // etymological ("religous" dropping the i, "mischievious" intruding one
    // by analogy). Verified against the shipped dictionary: tion ↔ sion and
    // ious ↔ ous connect one real word pair between them (serious ↔ serous,
    // freq 32 — harmless), ys → ies three trivial ones.

    private static let suffixMorphology = TestTrie.synthetic([
        "extension": 3_572, "extensions": 674, "extinction": 2_088, "suspension": 3_141,
        "suspensions": 127, "Sue": 12_493, "pension": 4_911, "religious": 12_536,
        "religiously": 277, "like": 2_175_331, "lying": 69_658, "life": 624_596,
        "mischievous": 1_107, "mischievously": 39,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// Cases where no deletion derivation can mimic the rule (the correction
    /// is not reachable by dropping typed characters onto a prefix of the
    /// target), so presence-at-one-edit pins the rule itself. All fail
    /// without their rule. "mischievious" is the exception, kept for
    /// coverage: deleting the intrusive i also reaches "mischievous" at one
    /// edit, so for that case the rule contributes ranking weight, not
    /// reachability (same situation as "truely" above).
    @Test(arguments: [
        ("extention", "extension"),
        ("suspention", "suspension"),
        ("religous", "religious"),
        ("religously", "religiously"),
        ("mischievious", "mischievous"),
    ])
    func suffixMorphologySlipSurfacesAsOneRuleEdit(typed: String, correct: String) {
        let corrections = Self.suffixMorphology.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections
        let match = corrections.first { $0.word == correct }
        #expect(match != nil,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(match?.substitutionCount == 1,
                "\(typed) → \(correct) must be one rule edit, not a multi-edit derivation")
    }

    private static let iesPlural = TestTrie.synthetic([
        "companies": 11_033, "company": 108_073, "so": 2_393_793, "she": 2_778_359,
        "families": 22_338, "family": 294_543, "familiar": 23_348, "stories": 34_792,
        "starts": 40_438, "story": 164_040,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// Regularized -ys plurals. Deletion CAN mimic these at one edit (drop
    /// the s, land on the singular, bubble the -ies plural as a completion),
    /// so the load-bearing assertion is the TOP slot: without the rule the
    /// singular wins (companys → company); with it the intended plural must,
    /// because the rule reaches it for baseline weight 3.0 against the
    /// deletion derivation's 6.0.
    @Test(arguments: [
        ("companys", "companies"),
        ("familys", "families"),
        ("storys", "stories"),
    ])
    func regularizedYsPluralAutoCorrectsToTheIesPlural(typed: String, correct: String) {
        let top = topCorrections(for: typed, in: Self.iesPlural)
        #expect(top.first == correct,
                "\(typed) must auto-correct to \(correct); got \(top)")
    }

    // MARK: - Omitted silent letters and the b doubling gap
    //
    // The letters people omit are the ones they cannot hear: the silent h of
    // wh- ("wich", "wether", "wat" are canonical list entries), the silent c
    // of acqu- ("aquire", "aquaintance"), and the second b of a double
    // ("rabit", "abreviation" — b was missing from the doubling expansions,
    // an arbitrary gap like the c and d the parity work closed). None of
    // these is deletion-mimickable: the correction is longer than what was
    // typed. All fail without their rule.

    private static let silentLetter = TestTrie.synthetic([
        "which": 422_483, "wish": 89_937, "wishes": 8_385, "witch": 18_890, "wether": 155,
        "we": 6_755_687, "there": 2_298_968, "whether": 59_993, "there've": 1_991_871,
        "weather": 26_703, "acquaintance": 3_748, "acquaintances": 1_240, "aqua": 458,
        "instance": 10_359, "rabbit": 12_525, "rabbits": 3_785, "arbiter": 307, "arbitrary": 731,
        "rubbish": 10_172, "rubbishy": 20, "Ruby": 6_112, "she": 2_778_359, "abbreviation": 174,
        "abbreviations": 92, "abbreviating": 16, "wen": 1_884, "went": 321_824,
        "want": 1_087_933, "when": 883_413, "wanted": 353_159, "with": 3_806_977,
        "water": 192_863, "what": 6_900_164, "watch": 96_305, "squire": 2_046, "acquire": 1_970,
        "square": 12_562, "acquired": 1_888,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    @Test(arguments: [
        ("wich", "which"),
        ("wether", "whether"),        // typed form is itself a word (a ram);
                                      // stays valid, correction only offered
        ("aquaintance", "acquaintance"),
        ("rabit", "rabbit"),
        ("rubish", "rubbish"),
        ("abreviation", "abbreviation"),
    ])
    func omittedSilentLetterSurfacesAsOneRuleEdit(typed: String, correct: String) {
        let corrections = Self.silentLetter.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections
        let match = corrections.first { $0.word == correct }
        #expect(match != nil,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(match?.substitutionCount == 1,
                "\(typed) → \(correct) must be one rule edit")
    }

    private static let insertion = TestTrie.synthetic([
        "government": 61_646, "governments": 2_415, "governing": 427, "governance": 311,
        "over": 482_705, "mention": 23_095, "different": 174_657, "differently": 9_453,
        "difference": 49_743, "fifteenth": 347, "something": 1_038_638, "son": 325_997,
        "thing": 697_528, "things": 503_642, "smoothing": 171, "Sam": 80_423,
        "question": 133_811, "questions": 81_928, "auction": 6_058, "equation": 2_866,
        "auctioneer": 579, "remember": 181_681, "remembered": 10_712, "remembrance": 900,
        "rem": 341, "ever": 444_088, "Rem": 340, "re": 23_488, "member": 27_112,
        "interesting": 65_055, "interestingly": 669, "in": 7_198_280, "treating": 9_054,
        "interacting": 560, "knowledge": 22_822, "know": 2_217_811, "legend": 13_418,
        "knowledgeable": 656, "legs": 42_152, "library": 16_307, "liberty": 10_080,
        "liberties": 1_152, "livery": 339, "Liberia": 248, "familiar": 23_348,
        "families": 22_338, "familiarity": 505, "family": 294_543, "guarantee": 7_891,
        "guaranteed": 2_651, "granted": 9_369, "tarantella": 73, "garage": 17_502,
        "surprise": 56_172, "surprised": 36_342, "surprising": 7_225, "us": 1_074_826,
        "prise": 14_499, "surprisingly": 3_458, "conscious": 5_197, "consciousness": 6_735,
        "conclusion": 7_018, "obviously": 53_527, "temperature": 12_455, "temperatures": 3_033,
        "temper": 8_040, "true": 213_314, "there": 2_298_968, "three": 366_626, "rhythm": 7_224,
        "rhythmic": 1_638, "Ruth": 9_836, "me": 6_444_985, "my": 4_938_948,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// No rule covers these: the walk inserts the omitted letter itself.
    @Test(arguments: [
        ("goverment", "government"),
        ("diffrent", "different"),
        ("somthing", "something"),
        ("qustion", "question"),
        ("remeber", "remember"),
        ("intresting", "interesting"),
        ("knowlege", "knowledge"),
        ("libary", "library"),
        ("familar", "familiar"),
        ("garantee", "guarantee"),
        ("suprise", "surprise"),
        ("concious", "conscious"),
        ("temperture", "temperature"),
        ("rythm", "rhythm"),
    ])
    func omittedLetterIsRestoredByOneInsertion(typed: String, correct: String) {
        let corrections = Self.insertion.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections
        #expect(corrections.first?.word == correct,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(corrections.first?.substitutionCount == 1)
    }

    private static let transposition = TestTrie.synthetic([
        "again": 590_019, "against": 165_033, "vagina": 4_905, "a": 14_333_787, "giant": 15_055,
        "avian": 232, "ago": 229_751, "and": 10_572_938, "answer": 89_502, "answers": 19_708,
        "Anderson": 7_602, "an": 1_449_181, "were": 1_315_964, "insert": 871, "because": 880_112,
        "be": 4_197_790, "cause": 68_441, "caused": 20_271, "of": 8_915_110, "chase": 12_004,
        "help": 438_562, "hello": 405_534, "hell": 304_275, "helping": 37_362, "people": 884_765,
        "peoples": 3_226, "purple": 7_465, "purples": 77, "pope": 7_014, "let": 954_106,
        "first": 656_387, "firstly": 2_037, "frost": 4_455, "trust": 89_061, "frosty": 1_305,
        "feisty": 1_105, "could": 1_111_837, "couldn't": 233_368, "cloud": 10_666,
        "clouds": 10_761, "color": 32_837, "guard": 33_827, "guards": 18_230, "gourd": 663,
        "garden": 26_948, "gourds": 139,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// No rule covers these swaps: the walk transposes the pair itself.
    @Test(arguments: [
        ("agian", "again"),
        ("anwser", "answer"),
        ("becuase", "because"),
        ("hepl", "help"),
        ("poeple", "people"),
        ("frist", "first"),
        ("colud", "could"),
        ("gaurd", "guard"),
    ])
    func swappedPairIsRestoredByOneTransposition(typed: String, correct: String) {
        let corrections = Self.transposition.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections
        #expect(corrections.first?.word == correct,
                "\(typed) should correct to \(correct); got \(corrections.map(\.word))")
        #expect(corrections.first?.substitutionCount == 1)
    }

    /// Silent-letter cases whose intended word the unified frequency ranking
    /// legitimately keeps out of the two visible slots — same deliberate
    /// design as `rareTargetCorrectionIsReachableInRankedPool`. "wen" is a
    /// valid word whose zero-edit completions ("went") outscore any penalized
    /// correction; "wat"'s completions "watch" (207949) and "water" (193014)
    /// outrank even the enormous "what" once the 4.0 silent-letter weight is
    /// subtracted — a user mid-typing "wat" plausibly is heading there;
    /// "aquire"'s pool is topped by "squire" (one adjacency edit into a word
    /// of comparable frequency) and by "acquire"'s own inflections bubbling
    /// off the landing. These pin reachability at one rule edit.
    @Test(arguments: [
        ("wen", "when"),
        ("wat", "what"),
        ("aquire", "acquire"),
    ])
    func crowdedSilentLetterCorrectionIsReachableInRankedPool(typed: String, correct: String) {
        let pool = Self.silentLetter.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        )
        let match = pool.first { $0.word == correct }
        #expect(match != nil,
                "\(typed) must reach \(correct) in the ranked pool; got \(pool.prefix(6).map(\.word))")
        #expect(match?.substitutionCount == 1,
                "\(typed) → \(correct) must be one rule edit")
    }

    // MARK: - Omitted apostrophe (separator insertion)
    //
    // The user's negated contractions: typing "dont" must reach "don't". These
    // pin REACHABILITY in the ranked pool, not top-2 placement: where a
    // contraction ranks is a matter of its frequency against the word reached
    // by DELETING the same character, which is data, not walk tuning.

    private static let contractions = TestTrie.synthetic([
        "don't": 4_132_617, "Don": 3_375_312, "the": 22_761_659, "to": 10_918_665, "wont": 2_949,
        "won't": 468_005, "want": 1_087_933, "wanted": 353_159, "cant": 2_905,
        "can't": 1_159_931, "can": 3_797_570, "isn't": 429_536, "instead": 71_571,
        "instance": 10_359, "wasn't": 312_240, "aren't": 178_286, "parents": 110_206,
        "parent": 10_204, "weren't": 88_427, "we": 6_755_687, "rent": 20_476, "were": 1_315_964,
        "not": 4_259_685, "didn't": 1_100_643, "identity": 15_281, "identify": 10_478,
        "doesn't": 471_037, "downstairs": 21_436, "downstream": 527, "hasn't": 70_449,
        "hadn't": 44_545, "has": 1_035_310, "haven't": 236_827, "having": 206_106,
        "haven": 258_463, "handy": 6_634, "couldn't": 233_368, "could": 1_111_837,
        "shouldn't": 117_029, "wouldn't": 288_422, "would": 1_340_070, "mustn't": 17_276,
        "must": 576_832, "mustang": 1_773, "needn't": 5_234, "needing": 5_238, "need": 394_638,
        "i'm": 4_385_245, "in": 7_198_280, "mind": 228_172, "i've": 1_182_073, "even": 744_051,
        "over": 482_705, "you're": 2_331_773, "yours": 140_553, "yourself": 302_013,
        "they're": 928_295, "there": 2_298_968, "there've": 1_991_871, "that's": 2_097_025,
        "that": 6_973_431, "so": 2_393_793, "what's": 419_583, "whatever": 180_082,
        "what": 6_900_164, "o'clock": 22_301, "clock": 23_436, "a": 14_333_787,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// Every negated contraction, paired with the apostrophe-less form the user
    /// actually types.
    @Test(arguments: [
        ("dont", "don't"),
        ("wont", "won't"),
        ("cant", "can't"),
        ("isnt", "isn't"),
        ("wasnt", "wasn't"),
        ("arent", "aren't"),
        ("werent", "weren't"),
        ("didnt", "didn't"),
        ("doesnt", "doesn't"),
        ("hasnt", "hasn't"),
        ("havent", "haven't"),
        ("hadnt", "hadn't"),
        ("couldnt", "couldn't"),
        ("shouldnt", "shouldn't"),
        ("wouldnt", "wouldn't"),
        ("mustnt", "mustn't"),
        ("neednt", "needn't"),
    ])
    func omittedApostropheReachesTheContraction(typed: String, contraction: String) {
        let pool = Self.contractions.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains(contraction),
                "\(typed) must reach \(contraction) in the ranked pool; got \(pool.prefix(8))")
    }

    /// Non-negated contractions and lexical apostrophe forms travel the same
    /// transition.
    @Test(arguments: [
        ("im", "i'm"),    // stored lowercase in the dictionary
        ("ive", "i've"),  // ditto
        ("youre", "you're"),
        ("theyre", "they're"),
        ("thats", "that's"),
        ("whats", "what's"),
        ("oclock", "o'clock"),
    ])
    func omittedApostropheReachesOtherContractions(typed: String, contraction: String) {
        let pool = Self.contractions.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains(contraction),
                "\(typed) must reach \(contraction) in the ranked pool; got \(pool.prefix(8))")
    }

    // MARK: - Deletion cost (`deletionEditWeight`)
    //
    // Deletion is the only edit that DISCARDS a keystroke instead of
    // reinterpreting it, so it carries the heaviest weight. Two directions have
    // to be pinned, and they pull against each other:
    //
    //  - deletion must still REACH the words only it can reach (a stray
    //    character that doubles nothing), which is gated by edit COUNT and so
    //    is weight-invariant; and
    //  - it must not WIN the auto-applied slot when the user typed the right
    //    number of characters, which is purely a matter of weight.
    //
    // The second is the one that needs load-bearing cases. Reverting the weight
    // to the old rule baseline (3.0) must make this section FAIL —
    // `deletionDoesNotDiscardAWholeWordToReachAShortening` does, on every case.

    private static let stray = TestTrie.synthetic([
        "the": 22_761_659, "they": 3_060_204, "Theo": 5_348, "Theresa": 3_523,
        "about": 1_838_803, "to": 10_918_665, "Tom": 60_515, "people": 884_765, "peoples": 3_226,
        "peopling": 10, "because": 880_112, "be": 4_197_790, "cause": 68_441, "even": 744_051,
        "caused": 20_271, "working": 138_016, "work": 429_727, "world": 370_620,
        "workout": 2_338, "house": 307_441, "House": 76_876, "houses": 17_876,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// Deletion must still do the job only it can do: remove a stray character
    /// that doubles nothing. Reachability here is gated by edit COUNT, never by
    /// weight, so these hold at every weight that leaves deletion enabled —
    /// they pin the transition's existence, not its cost.
    @Test(arguments: [
        ("thhe", "the"),          // doubled key (also reachable by collapse)
        ("aboutt", "about"),      // doubled key at the end
        ("peopple", "people"),    // doubled key mid-word
        ("becausse", "because"),  // doubled key in a longer word
        ("worjk", "work"),        // stray finger, doubles nothing
        ("housse", "house"),      // doubled key against a capitalized twin
    ])
    func strayCharacterIsStillRemovedByDeletion(typed: String, correct: String) {
        #expect(topCorrections(for: typed, in: Self.stray).contains(correct),
                "\(typed) should still reach \(correct); got \(topCorrections(for: typed, in: Self.stray))")
    }

    private static let sameLength = TestTrie.synthetic([
        "want": 1_087_933, "wanted": 353_159, "warn": 13_941, "warning": 19_877, "Wanda": 3_186,
        "wander": 3_419, "work": 429_727, "working": 138_016, "Worksop": 7, "Workington": 6,
        "about": 1_838_803, "labour": 4_888, "favour": 31_659, "an": 1_449_181, "our": 1_267_646,
        "arbour": 510, "hours": 151_156, "world": 370_620, "worlds": 7_827, "workforce": 626,
        "wolf": 17_866, "first": 656_387, "firstly": 2_037, "fired": 20_191, "friar": 1_089,
        "friars": 248, "fire": 150_138, "should": 823_711, "shouldn't": 117_029,
        "shoulder": 16_523, "shoulders": 9_678, "whole": 180_405, "souls": 11_454,
        "Abbott": 1_975, "anything": 640_206, "another": 365_421, "a": 14_333_787,
        "bottle": 37_812, "bottom": 28_246, "people": 884_765, "peoples": 3_226, "peopling": 10,
        "poplar": 383, "popular": 18_896, "because": 880_112, "be": 4_197_790, "cause": 68_441,
        "casual": 4_642, "caused": 20_271, "causing": 9_655, "of": 8_915_110, "computer": 47_672,
        "computers": 8_561, "computed": 103, "compute": 577, "computation": 172,
        "hello": 405_534, "yellow": 20_893, "fellow": 20_609, "telling": 131_641,
        "fellows": 6_186, "gallons": 1_992,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// The class the heavy weight exists to protect: the user typed the RIGHT
    /// NUMBER of characters and got one wrong. The fix is a substitution, and
    /// the auto-applied slot must not instead be a shortening that throws one
    /// of their keystrokes away. Each of these is invalid as typed, so
    /// auto-apply is live and slot 2 is what gets committed on space.
    ///
    /// These cases are NOT weight-sensitive — verified: all of them already win
    /// by substitution at the old 3.0 baseline, because a single adjacency slip
    /// leaves the trie path intact from the second character on and no cheap
    /// shortening competes. They document the class; they do not pin the weight.
    /// `deletionDoesNotDiscardAWholeWordToReachAShortening` is what pins it.
    @Test(arguments: [
        ("wanr", "want"),
        ("wprk", "work"),
        ("abour", "about"),
        ("worlf", "world"),
        ("firsr", "first"),
        ("shoule", "should"),
        ("aboyt", "about"),
        ("peopla", "people"),
        ("becausa", "because"),
        ("cimputer", "computer"),
        ("gello", "hello"),
    ])
    func sameLengthTypoIsFixedBySubstitutionNotByShortening(typed: String, correct: String) {
        let top = topCorrections(for: typed, in: Self.sameLength)
        #expect(top.first == correct,
                "\(typed) must auto-correct to \(correct), not to a shortening; got \(top)")
        #expect(top.first?.count == typed.count,
                "the winning correction must keep every typed character")
    }

    private static let shortening = TestTrie.synthetic([
        "a": 14_333_787, "lot": 411_660, "alto": 699, "Alton": 432, "slot": 2_606,
        "altogether": 5_089, "intact": 5_064, "infection": 7_108, "infected": 3_988,
        "in": 7_198_280, "fact": 124_995, "infect": 948, "factory": 20_341, "case": 215_269,
        "incident": 17_267, "cases": 24_023, "encased": 246, "invasion": 6_544, "invade": 2_062,
        "a lot": 0,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// A deletion must not discard a whole COMMON WORD to reach a shortening.
    ///
    /// The device-reported defect: typing `alot ` committed `lot`, silently
    /// dropping the `a`. `lot` is reached by deleting the user's first
    /// character, and at the old weight 6.0 that scored log(411660) − 6.0 =
    /// 6.928 — rank 1, and close enough to the top to take the auto-apply slot.
    /// Deleting an entire word cost exactly what removing one stray keystroke
    /// costs, because the weight is flat per edit.
    ///
    /// Pins the OFFERED SLOTS, not a raw pool rank, and the distinction is
    /// load-bearing. `Lot` and `lot` share frequency 411660 in the shipped data
    /// (an upstream artefact), so they occupy adjacent ranks with identical
    /// scores; an assertion on the lowercase form's rank alone is satisfied at
    /// the OLD weight by its capitalized twin sitting above it, and pins
    /// nothing. What harmed the user is the shortening reaching a suggestion
    /// slot at all, so that is what this asserts — case-insensitively, since
    /// either spelling committed is the same lost keystroke.
    ///
    /// Asserted on the capped correction list the bar draws slots 2–3 from,
    /// rather than on validity, which is a different question. At the
    /// shipped 8.0 no form of the shortening is offered; at 6.0 both are.
    @Test(arguments: [
        ("alot", "lot"),        // the reported case: `a` is a whole word
        ("infact", "fact"),     // `in` likewise
        ("incase", "case"),     // `in` likewise
    ])
    func deletionDoesNotDiscardAWholeWordToReachAShortening(typed: String, shortening: String) {
        let pool = Self.shortening.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map(\.word)
        #expect(pool.contains(shortening),
                "\(shortening) must still be REACHABLE from \(typed) — this pins its rank, not its removal")

        let offered = Self.shortening.lookUp(
            typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).corrections.map(\.word)
        #expect(!offered.contains { $0.lowercased() == shortening.lowercased() },
                "\(typed) must not OFFER the shortening \(shortening) — it discards a whole word; got \(offered)")
    }

    private static let transposedPair = TestTrie.synthetic([
        "about": 1_838_803, "about-face": 93, "another": 365_421, "a": 14_333_787, "bout": 9_588,
        "but": 3_617_053, "leave": 290_974, "leaves": 20_208, "alive": 122_833,
        "leaving": 115_958, "large": 37_371, "friend": 308_204, "friends": 230_464,
        "refined": 1_643, "fried": 7_671, "fiend": 1_514, "school": 240_157, "schools": 10_469,
        "scholar": 3_176, "should": 823_711, "scholarship": 5_324, "heart": 213_914,
        "hearts": 20_232, "hear": 279_435, "the": 22_761_659, "Harry": 45_204, "to": 10_918_665,
        "water": 192_863, "waters": 9_732, "Warren": 6_474, "Waterloo": 1_041, "warren": 2_355,
        "dream": 80_089, "dreams": 45_244, "frame": 10_871, "framed": 1_950, "drawn": 9_490,
        "light": 80_353, "lights": 35_701, "flight": 38_504, "slight": 6_900, "slightly": 11_474,
        "country": 125_731, "countryside": 4_491, "countries": 11_055, "county": 17_598,
        "courtyard": 2_581, "straight": 68_370, "straighten": 2_984, "straits": 735,
        "Street": 49_644, "strait": 545, "street": 48_363, "human": 98_427, "humans": 22_912,
        "oh": 2_298_308, "man": 1_173_189, "ever": 444_088, "every": 388_520, "Everest": 1_678,
        "even": 744_051, "Vere": 174, "egress": 215, "fire": 150_138, "fired": 20_191,
        "fierce": 4_761, "fiery": 2_267, "first": 656_387, "looks": 208_093, "looked": 78_077,
        "look": 615_135, "so": 2_393_793, "she": 2_778_359, "sweet": 93_526, "sweetie": 31_295,
        "sewer": 3_307, "sweat": 11_635, "sewers": 1_472, "sweater": 6_711, "sound": 78_244,
        "sounds": 55_578, "wound": 13_531, "wounds": 11_721, "sooner": 25_236, "they": 3_060_204,
        "text": 19_730, "Texas": 13_351, "x-ray": 4_786, "Theo": 5_348, "love": 514_770,
        "find": 461_997, "here": 3_138_591, "are": 4_203_821, "drama": 14_284, "little": 512_987,
        "right": 1_264_863, "see": 910_503,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// A TRANSPOSED PAIR ("abuot" for "about") is the hardest same-length case:
    /// it breaks the trie path at TWO positions, and a cheap deletion can reach
    /// a far commoner SHORTER word — the one named in each comment, which won
    /// these at a 3.0 deletion weight when the cases were chosen.
    ///
    /// They no longer pin the weight: at 3.0 every case still holds (measured
    /// 2026-12-01, on the shipped trie and on this vocabulary alike). They
    /// document the class.
    @Test(arguments: [
        ("abuot", "about"),        // 3.0 → "but"
        ("laeve", "leave"),        // 3.0 → "love"
        ("rfiend", "friend"),      // 3.0 → "find"
        ("cshool", "school"),      // 3.0 → "should"
        ("haert", "heart"),        // 3.0 → "here"
        ("watre", "water"),        // 3.0 → "are"
        ("draem", "dream"),        // 3.0 → "drama"
        ("lihgt", "light"),        // 3.0 → "little"
        ("counrty", "country"),    // 3.0 → "county"
        ("striaght", "straight"),  // 3.0 → "right"
        ("uhman", "human"),        // 3.0 → "man"
        ("evre", "ever"),          // 3.0 → "even"
        ("fier", "fire"),          // 3.0 → "first"
        ("lokos", "looks"),        // 3.0 → "look"
        ("sewet", "sweet"),        // 3.0 → "see"
    ])
    func transposedPairIsFixedInPlaceNotByShortening(typed: String, correct: String) {
        let top = topCorrections(for: typed, in: Self.transposedPair)
        #expect(top.first == correct,
                "\(typed) must auto-correct to \(correct), not to a shortening; got \(top)")
        #expect(top.first?.count == typed.count,
                "the winning correction must keep every typed character")
    }

    /// "suond" is the transposed pair whose rival is a LENGTHENING, not a
    /// shortening: the plural "sounds" leads the singular. That does not
    /// offend the guarantee above — no typed character is discarded — so the
    /// owner accepts it, "as long as sound is in pole position". Held here
    /// rather than in the table so the other cases keep the stricter reading.
    ///
    /// The plural's edge is the deferred half: "the gap for plurals should
    /// probably be widened … once the regular inflections are dropped
    /// upstream". Until then "sound" leads the same-length readings.
    @Test func aTransposedPairMayBeLedByItsOwnPlural() {
        let typed = "suond"
        let top = topCorrections(for: typed, in: Self.transposedPair)
        #expect(top.first?.count ?? 0 >= typed.count,
                "the winner must not discard a typed character; got \(top)")
        #expect(top.first { $0.count == typed.count } == "sound",
                "sound must lead the same-length readings; got \(top)")
    }

    /// The honest boundary of what a weight can do. "thex" still auto-corrects
    /// to "the" rather than "they": "the" is the commonest word in English
    /// (~4.1M here) and the log-frequency gap to "they" is far wider than the
    /// 3-nat spread between the deletion weight and the rule baseline. No
    /// setting of `deletionEditWeight` that leaves deletion useful can close
    /// it — this is frequency, not edit cost.
    ///
    /// Pinned rather than hidden so the limitation is visible if someone
    /// revisits the weight expecting it to fix cases of this shape. The
    /// intended word does still reach slot 3, so it stays tappable.
    @Test func aVeryHighFrequencyShorteningCanStillWinTheAutoAppliedSlot() {
        let top = topCorrections(for: "thex", in: Self.transposedPair)
        #expect(top.first == "the")
        #expect(top.contains("they"), "the full-length reading must remain offered")
    }

    // MARK: - Hyphen and space insertion
    //
    // Every case below was selected so that the JOINED form is NOT itself a
    // dictionary entry, so the correction is unambiguously right and nothing
    // legitimate competes on the typed spelling.

    private static let hyphenated = TestTrie.synthetic([
        "x-ray": 4_786, "x-rays": 2_390, "crayon": 505, "t-shirt": 5_219, "t-shirts": 2_276,
        "shirt": 30_183, "no-one": 15_212, "none": 80_315, "money": 471_643, "no": 2_885_123,
        "one": 1_824_803, "bye-bye": 7_218, "bye-byes": 34, "bye": 125_544, "so-called": 6_929,
        "so": 2_393_793, "called": 213_493, "long-term": 3_403, "long": 302_953, "terms": 20_999,
        "brand-new": 5_151, "brand": 12_380, "new": 508_486, "good-looking": 5_762,
        "good": 1_741_195, "looking": 326_550, "old-fashioned": 6_596, "old": 431_911,
        "fashioned": 1_081, "vice": 6_641, "version": 13_814, "verse": 3_313, "versatile": 651,
        "viva": 1_960, "zip": 3_913, "code": 34_745, "codes": 4_282, "sip": 3_089,
        "wind": 45_571, "shear": 310, "shears": 325, "winds": 6_181, "hear": 279_435,
        "heart": 213_914, "righthand": 28, "right-hand": 1_633, "right-handed": 470,
        "right": 1_264_863, "hand": 202_980, "hands": 176_045, "vice versa": 0, "viva voce": 0,
        "zip code": 0, "wind shear": 0,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    @Test(arguments: [
        ("xray", "x-ray"),
        ("tshirt", "t-shirt"),
        ("noone", "no-one"),
        ("byebye", "bye-bye"),
        ("socalled", "so-called"),
        ("longterm", "long-term"),
        ("brandnew", "brand-new"),
        ("goodlooking", "good-looking"),
        ("oldfashioned", "old-fashioned"),
    ])
    func runTogetherCompoundReachesItsHyphenatedEntry(typed: String, hyphenated: String) {
        let pool = Self.hyphenated.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains(hyphenated),
                "\(typed) must reach \(hyphenated); got \(pool.prefix(8))")
    }

    /// The Latin-only multi-word case. Multi-word entries carry frequency 0, so
    /// they are pinned for REACHABILITY in the ranked pool rather than for
    /// top-2 placement — a freq-0 entry floors to `unknownFrequencyFloor` and
    /// cannot outrank common words on score.
    @Test(arguments: [
        ("viceversa", "vice versa"),
        ("vivavoce", "viva voce"),
        ("zipcode", "zip code"),
        ("windshear", "wind shear"),
    ])
    func runTogetherPhraseReachesItsMultiWordEntry(typed: String, phrase: String) {
        let pool = Self.hyphenated.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.contains(phrase),
                "\(typed) must reach \(phrase); got \(pool.prefix(8))")
    }

    /// THE OTHER HALF, and the negative control for the rule above: a hyphen the
    /// DICTIONARY attests is still produced, because there the separator is read
    /// from a real trie edge rather than synthesized.
    ///
    /// Without this, "never synthesize a hyphen" could be satisfied by dropping
    /// hyphens altogether, which would silently destroy `right-hand`. Pinned as
    /// an ORDERING — the attested hyphen must outrank the grafted space for the
    /// same input — so it fails if grafting ever starts winning here.
    @Test func anAttestedHyphenOutranksAGraftedSpaceForTheSameInput() {
        let pool = Self.hyphenated.preTruncationCorrections(
            for: "righthand",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map(\.word)

        guard let hyphenated = pool.firstIndex(of: "right-hand"),
              let spaced = pool.firstIndex(of: "right hand") else {
            Issue.record("both renderings must be present for this to discriminate; got \(pool.prefix(6))")
            return
        }
        #expect(hyphenated < spaced,
                "the dictionary's `right-hand` must outrank the grafted `right hand`; got \(pool.prefix(6))")
    }

    // MARK: - Hyphen removal

    private static let hyphenRemoval = TestTrie.synthetic([
        "e-mail": 8_903, "email": 4_452, "emails": 1_211, "cooperate": 5_228, "cooperated": 377,
        "cooperation": 5_539, "cooperative": 1_944, "something": 1_038_638, "some": 1_165_920,
        "thing": 697_528, "things": 503_642, "to-day": 158, "today": 359_040, "to": 10_918_665,
        "day": 617_674, "days": 253_171,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// Removing a hyphen the user typed, at the cheap separator weight.
    ///
    /// Pins the DERIVATION rather than presence: the joined word must cost
    /// exactly one edit. Reaching it by ordinary deletion would also put it in
    /// the pool, so presence alone would pass without removal existing at all —
    /// what distinguishes them is the cost, and one edit at
    /// `separatorInsertionEditWeight` is only achievable through the removal
    /// transition.
    @Test(arguments: [
        ("e-mail", "email"),
        ("co-operate", "cooperate"),
        ("some-thing", "something"),
        ("to-day", "today"),
    ])
    func aTypedHyphenIsRemovedToReachTheJoinedEntry(typed: String, joined: String) {
        let pool = Self.hyphenRemoval.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        )
        guard let correction = pool.first(where: { $0.word == joined }) else {
            Issue.record("\(typed) must reach \(joined) by hyphen removal; got \(pool.prefix(6).map(\.word))")
            return
        }
        #expect(correction.substitutionCount == 1,
                "\(joined) must cost exactly the one removal edit; got \(correction.substitutionCount)")
    }

    // MARK: - Affix reachability without grafting
    //
    // Affix GRAFTING (composing a root landing with a suffix landing) was
    // investigated and deliberately not built — see the "AFFIX GRAFTING" note on
    // `insertableSeparators`. It rests on two measurements: that inflected forms
    // are stored whole, a data check in `ShippedDictionaryDataChecks`, and that
    // a typo inside one corrects without affix machinery, pinned here.

    private static let inflected = TestTrie.synthetic([
        "walking": 48_776, "willing": 36_712, "walling": 181, "teachers": 10_214,
        "teacher": 53_004, "so": 2_393_793, "she": 2_778_359, "quickly": 62_072,
        "you": 28_787_591, "your": 4_610_945, "York": 65_880, "quick": 77_390, "lying": 69_658,
        "Yang": 8_005, "helpful": 10_173, "helpfully": 60, "help": 438_562, "full": 129_735,
        "like": 2_175_331, "receiving": 5_767, "deceiving": 1_761, "recovering": 2_743,
        "receiving-set": 0, "separately": 2_522, "desperately": 4_973, "separate": 15_246,
        "life": 624_596, "occurring": 913, "according": 42_026, "accruing": 43, "curing": 747,
        "assuring": 240, "of": 8_915_110,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// A typo INSIDE an inflected form already corrects, top of the pool, with
    /// no affix machinery: the root is corrected by the ordinary rule/adjacency
    /// walk and the suffix rides along as part of the stored entry. This is the
    /// correction half of the no-grafting case.
    ///
    /// Pinned at rank 0 of the PRE-TRUNCATION pool rather than merely "present":
    /// presence would still pass if grafting later flooded the pool with
    /// decompositions and pushed the real word down, which is exactly the
    /// regression the fan-out measurement predicts.
    @Test(arguments: [
        ("walkinng", "walking"),      // doubled key inside the root
        ("teechers", "teachers"),     // vowel slip inside the root
        ("quicklyy", "quickly"),      // doubled key on the suffix
        ("helpfull", "helpful"),      // doubled key at the affix boundary
        ("recieving", "receiving"),   // ie → ei under a suffix
        ("seperately", "separately"), // e → a under a suffix
        ("occuring", "occurring"),    // r → rr expansion under a suffix
    ])
    func typoInsideAnInflectedFormCorrectsWithoutGrafting(typed: String, correct: String) {
        let pool = Self.inflected.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map { $0.word }
        #expect(pool.first == correct,
                "\(typed) must correct to \(correct) at the top of the pool; got \(pool.prefix(6))")
    }

    private static let reentry = TestTrie.synthetic([
        "blue": 66_928, "green": 37_849, "Greene": 3_182, "greens": 1_588, "grenade": 3_674,
        "open": 136_479, "access": 25_880, "accessory": 1_330, "one": 1_824_803, "cat": 51_175,
        "lover": 24_842, "act": 59_183, "Carl": 20_851, "over": 482_705, "lovers": 10_769,
        "coffee": 89_650, "shop": 49_106, "shopping": 17_226, "ship": 68_512, "shoot": 63_586,
        "deckchair": 42, "deckchairs": 26, "desk": 27_820, "chair": 30_273, "tree": 49_009,
        "house": 307_441, "greenhouse": 1_692, "House": 76_876, "free": 127_446, "red": 104_836,
        "greener": 683, "do": 3_100_564, "Don": 3_375_312, "used": 165_494, "user": 2_261,
        "users": 1_735, "useful": 15_524, "time": 1_450_942, "that": 6_973_431, "I": 26_848_063,
        "it": 13_631_703, "is": 7_400_675, "this": 5_723_903, "the": 22_761_659,
        "they": 3_060_204, "thesis": 2_761, "can": 3_797_570, "you": 28_787_591, "see": 910_503,
        "it's": 5_660_018, "seeing": 81_504, "sedition": 323, "not": 4_259_685, "my": 4_938_948,
        "Iris": 4_262, "myself": 240_460, "its": 180_594, "we": 6_755_687, "have": 2_700_295,
        "to": 10_918_665, "go": 1_821_991, "good": 1_741_195, "God": 524_840, "too": 1_022_558,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// The reachability the patch exists to deliver. Every `typed` here is
    /// verified ABSENT from the dictionary (asserted, not assumed), and so is
    /// its space-joined form — neither spelling is a single entry, so ONLY root
    /// re-entry can produce the candidate. DIRECTED CHANGE: the expected
    /// rendering is space-joined rather than hyphenated, following the reversal
    /// recorded on `rootReentrySeparator`; the cases are otherwise untouched.
    ///
    /// Pins the DERIVATION, not mere presence: the candidate must carry exactly
    /// one edit (the re-entry itself) and must be the joined text, which no
    /// other transition in the walk can synthesize.
    @Test(arguments: [
        ("bluegreen", "blue green"),
        ("openaccess", "open access"),
        ("catlover", "cat lover"),
        ("coffeeshop", "coffee shop"),
        ("deskchair", "desk chair"),
        ("treehouse", "tree house"),
    ])
    func compoundOfTwoDistinctEntriesIsReachedByRootReentry(typed: String, separated: String) {
        #expect(!Self.reentry.suggestions(for: typed).isValidWord,
                "\(typed) must NOT be an entry, or separator insertion could reach it and this proves nothing")
        #expect(!Self.reentry.suggestions(for: separated).isValidWord,
                "\(separated) must NOT be a single entry either, or separator insertion already reached it")

        let pool = Self.reentry.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        )
        guard let compound = pool.first(where: { $0.word == separated }) else {
            Issue.record("\(typed) should reach \(separated) by root re-entry; got \(pool.prefix(6).map(\.word))")
            return
        }
        #expect(compound.substitutionCount == 1,
                "\(separated) must cost exactly the one re-entry edit; got \(compound.substitutionCount)")
    }

    /// Re-entry RECURSES, and a composition stays within
    /// `rootReentryMaximumParts`.
    ///
    /// This previously asserted at most ONE re-entry per walk, on the grounds
    /// that a third part "would open the unbounded n-way split of the input".
    /// Both halves of that were wrong. The split is bounded by the input —
    /// every re-entry consumes at least one typed character, so an n-character
    /// word yields at most n parts — and a re-entry costs about what one
    /// ordinary edge descent costs, because it descends only the root children
    /// MATCHING THE TYPED CHARACTER rather than fanning out over the root.
    ///
    /// So `bluegreenred` -> `blue green red` is a correct three-word split, not
    /// a defect. What still needs guarding is unbounded recursion, and that is
    /// what this now pins.
    ///
    /// The real limit on depth is the SCORE, not this cap: each extra part
    /// multiplies in another probability below 1, and the candidate lengthens
    /// against a superlinear length penalty. The cap is a runaway guard set far
    /// above anything real input reaches.
    @Test(arguments: ["bluegreenred", "openaccessuser"])
    func rootReentryStaysWithinTheMaximumPartCount(typed: String) {
        let pool = Self.reentry.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map(\.word)
        for word in pool {
            // Entries that are themselves multi-word are not re-entry products,
            // but they cannot exceed the cap either, so counting every
            // separator is the stricter and simpler check.
            let parts = word.filter { $0 == AutocompleteTrie.rootReentrySeparator }.count + 1
            #expect(parts <= AutocompleteTrie.rootReentryMaximumParts,
                    "\(word) has \(parts) parts — above rootReentryMaximumParts")
        }
    }

    /// That re-entry recurses AT ALL — the joined-words repair behind
    /// `timethati` -> `time that I`.
    ///
    /// The cap test above is an upper bound, so it cannot see this: strip the
    /// recursion and every candidate collapses to two parts, which is still
    /// `<= rootReentryMaximumParts` and still green. Nothing else asserted a
    /// three-part split exists, so the feature was undefended.
    ///
    /// Each `typed` is verified absent from the dictionary, and so is its
    /// space-joined form — a multi-word entry would be reachable by plain
    /// descent and would prove nothing about re-entry.
    ///
    /// `substitutionCount` is the derivation pin and the reason presence alone
    /// would be too weak: one re-entry joins two parts, so an N-part split must
    /// cost exactly N-1 edits. A candidate reaching the same text by any other
    /// route carries a different count.
    @Test(arguments: [
        ("timethati", "time that I", 2),        // the owner's stated case
        ("thisisthe", "this is the", 2),
        ("canyouseeit", "can you see it", 3),   // four parts
        ("itisnotmy", "it is not my", 3),
        ("wehavetogo", "we have to go", 3),
    ])
    func rootReentryRecursesToSplitARunOfThreeOrMoreJoinedWords(
        typed: String, separated: String, reentryEdits: Int
    ) {
        #expect(!Self.reentry.suggestions(for: typed).isValidWord,
                "\(typed) must NOT be an entry, or there is nothing to split")
        #expect(!Self.reentry.suggestions(for: separated).isValidWord,
                "\(separated) must NOT be a single entry, or plain descent reaches it")

        let pool = Self.reentry.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        )
        guard let split = pool.first(where: { $0.word == separated }) else {
            Issue.record("\(typed) must reach \(separated) by recursive root re-entry; got \(pool.prefix(8).map(\.word))")
            return
        }
        #expect(split.substitutionCount == reentryEdits,
                "\(separated) must cost exactly its \(reentryEdits) re-entry edits; got \(split.substitutionCount)")
    }

    /// `a lot` as a frequency-0 entry and as its two attested halves.
    private static let aLot = TestTrie.synthetic([
        "a": 14_333_787, "lot": 411_660, "a lot": 0,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// A spelling reachable BOTH as a dictionary entry and as a composition is
    /// kept at the better-evidenced score — the composition's, when the entry is
    /// frequency-0 and the composition's halves are attested.
    ///
    /// `a lot` is the case. It exists as an entry (frequency 0, so floored to
    /// `unknownFrequencyFloor`) AND composes from `a` (14333787) + `lot`
    /// (411660). The entry route scores log(2) − 0.25 − 0.1 = 0.343; the
    /// composition scores 4.641. The dedup must keep 4.641: a candidate backed
    /// by two real frequencies beats the same spelling backed by a floor.
    ///
    /// Pinned because the criterion is easy to get wrong in the obvious
    /// direction — preferring the CHEAPER derivation (fewest edits, or lowest
    /// weight) would keep the floored 0.343 and throw the good candidate away.
    /// The margin is wide (4.3 nats), so this discriminates sharply.
    @Test func compositionOutscoresAFlooredDictionaryEntryOfTheSameSpelling() {
        let pool = Self.aLot.preTruncationCorrections(
            for: "alot",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        )
        let aLot = pool.first { $0.word == "a lot" }
        #expect(aLot != nil, "alot must reach 'a lot' at all; got \(pool.prefix(6).map(\.word))")
        // Comfortably above the floored entry route (0.343) and below any
        // plausible mis-scoring; the composed value is ~4.64.
        #expect((aLot?.score ?? 0) > 3.0,
                "'a lot' must be kept at its COMPOSED score (~4.64), not the floored entry score (0.343); got \(aLot?.score ?? 0)")
    }

    private static let decomposition = TestTrie.synthetic([
        "into": 655_747, "in": 7_198_280, "to": 10_918_665, "onto": 31_052, "too": 1_022_558,
        "inform": 10_997, "unto": 4_877, "info": 4_533, "within": 55_199, "with": 3_806_977,
        "watching": 73_039, "we": 6_755_687, "think": 1_129_120, "sighing": 8_734,
        "thing": 697_528, "without": 288_540, "out": 2_499_199, "our": 1_267_646,
        "outside": 76_810, "outta": 25_290, "ours": 28_853, "ought": 34_342, "upon": 47_699,
        "up": 2_420_741, "on": 4_476_342, "one": 1_824_803, "Upton": 379, "pond": 5_843,
        "pony": 5_698, "Pong": 575,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// The precondition the guard above rests on: these decompositions really do
    /// outrank the correctly-typed word in the ranked pool. Without this, the
    /// auto-apply assertions could pass merely because nothing competes, and the
    /// suite would be guarding an empty set.
    ///
    /// `cannot` and `today` were dropped rather than fixed: the owner ruled the
    /// assertion wrong about the language, not about the code, since a user
    /// typing `today` means `today`. The four left are not thereby vindicated —
    /// the same objection may apply to them and nobody has checked.
    @Test(arguments: [
        ("into", "in to"), ("within", "with in"),
        ("without", "with out"), ("upon", "up on"),
    ])
    func poolRanksTheDecompositionAboveTheTypedWord(typed: String, decomposition: String) {
        let pool = Self.decomposition.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map(\.word)
        #expect(pool.first == decomposition,
                "\(typed) should rank \(decomposition) top of the pool, or the auto-apply guard tests nothing; got \(pool.prefix(4))")
    }

    // MARK: - Transposed adjacent letters (Group J)
    //
    // The commonest typing error there is: the fingers arrive in the wrong
    // order. Each of these is one two-character substitution (`ab` → `ba`)
    // against a real trie edge — the same multi-character substitution the
    // Shavian table has always used, no new machinery.
    //
    // Membership was decided by sweeping all 594 ordered digraphs in the
    // shipped dictionary and scoring words recovered; a direction is admitted
    // on win mass alone, provided it is not already reachable at one edit
    // through an existing group. See the Group J comment in
    // `LatinSpellingCorrectionRules`.
    //
    // Valid→valid fan-out is NOT a membership test. An earlier revision
    // excluded any swap connecting two common real words, which cost the table
    // its best rules; that criterion is retired, because such a swap can be
    // offered but never applied over correct typing. The guard for it is
    // `correctlyTypedWordIsNeverReplacedByATransposedTwin` below.

    /// The intended words alone: these pin the swap derivation, not a ranking.
    private static let digraphTargets = TestTrie.synthetic([
        "actually": 279_595, "after": 509_304, "against": 165_033, "and": 10_572_938,
        "around": 229_646, "back": 1_084_625, "because": 880_112, "better": 294_266,
        "bring": 186_752, "business": 215_855, "can": 3_797_570, "come": 981_273,
        "coming": 357_382, "crazy": 188_767, "different": 174_657, "first": 656_387,
        "four": 5_174_060, "friend": 308_204, "from": 1_709_582, "get": 2_018_073,
        "going": 1_512_704, "have": 2_700_295, "heart": 213_914, "help": 438_562,
        "how": 2_140_365, "into": 655_747, "just": 3_313_869, "last": 499_883, "let": 954_106,
        "like": 2_175_331, "little": 512_987, "look": 615_135, "love": 514_770, "make": 727_486,
        "more": 672_979, "much": 487_776, "must": 576_832, "name": 433_978, "need": 394_638,
        "never": 930_831, "night": 556_318, "only": 731_875, "people": 884_765, "place": 409_541,
        "please": 760_613, "problem": 232_325, "question": 133_811, "really": 1_174_710,
        "school": 240_157, "second": 168_514, "should": 823_711, "since": 178_607,
        "something": 1_038_638, "start": 112_338, "still": 631_335, "straight": 68_370,
        "take": 947_129, "talk": 366_572, "that": 6_973_431, "the": 22_761_659,
        "then": 1_275_502, "they": 3_060_204, "think": 1_129_120, "this": 5_723_903,
        "through": 359_283, "time": 1_450_942, "together": 302_404, "told": 296_635,
        "too": 1_022_558, "trying": 301_215, "understand": 262_840, "until": 216_759,
        "very": 906_667, "want": 1_087_933, "was": 4_401_531, "what": 6_900_164, "when": 883_413,
        "which": 422_483, "with": 3_806_977, "work": 429_727, "wrong": 356_101,
        "you": 28_787_591, "your": 4_610_945,
    ])

    /// Pins the DERIVATION, not mere presence. Several of these are ALSO
    /// reachable without the rule — a transposition breaks the trie path at two
    /// positions, so two adjacency slips or a deletion-plus-completion can
    /// sometimes arrive at the same word — but only as a two-edit derivation.
    /// Requiring `substitutionCount == 1` is what distinguishes "the rule did
    /// this" from "something else happened to reach it", which is exactly the
    /// mistake a contains-only assertion would wave through.
    @Test(arguments: [
        ("hte", "the"),            // ht → th
        ("htis", "this"),
        ("wiht", "with"),
        ("whcih", "which"),        // ci → ic
        ("muhc", "much"),          // hc → ch
        ("shcool", "school"),
        ("thsi", "this"),          // si → is
        ("adn", "and"),            // dn → nd
        ("yuo", "you"),            // uo → ou
        ("tiem", "time"),          // em → me
        ("ocme", "come"),          // oc → co
        ("thnik", "think"),        // ni → in
        ("gonig", "going"),
        ("wnat", "want"),          // na → an
        ("firts", "first"),        // ts → st
        ("fisrt", "first"),        // sr → rs
        ("thta", "that"),          // ta → at
        ("watn", "want"),          // tn → nt
        ("ilke", "like"),          // il → li
        ("sicne", "since"),        // cn → nc
        ("atcually", "actually"),  // tc → ct
        ("tihs", "this"),          // ih → hi
        ("realyl", "really"),      // yl → ly
        ("wsa", "was"),            // sa → as
        ("hsould", "should"),      // hs → sh
        ("rpoblem", "problem"),    // rp → pr
        ("aronud", "around"),      // nu → un
        ("questoin", "question"),  // oi → io
        ("plaese", "please"),      // ae → ea
        ("agaisnt", "against"),    // sn → ns
        ("epople", "people"),      // ep → pe
        ("toegther", "together"),  // eg → ge
        ("unedrstand", "understand"), // ed → de
        ("frmo", "from"),          // mo → om
        ("coimng", "coming"),      // im → mi
        ("hlep", "help"),          // le → el
        ("tlod", "told"),          // lo → ol
        ("wtih", "with"),          // ti → it
        ("rtying", "trying"),      // rt → tr

        // Reinstated by the retirement of the valid→valid membership clause.
        // Every one of these was unreachable while that criterion stood.
        ("teh", "the"),            // eh → he — the commonest typo in English
        ("tehy", "they"),
        ("firend", "friend"),      // ir → ri — the class the old criterion cost
        ("birng", "bring"),
        ("taht", "that"),          // ah → ha
        ("waht", "what"),
        ("ahve", "have"),
        ("jsut", "just"),          // su → us
        ("msut", "must"),
        ("goign", "going"),        // gn → ng
        ("somethign", "something"),
        ("aorund", "around"),      // or → ro
        ("thorugh", "through"),
        ("worng", "wrong"),
        ("atke", "take"),          // at → ta
        ("undersatnd", "understand"),
        ("haev", "have"),          // ev → ve
        ("evry", "very"),
        ("neevr", "never"),
        ("idfferent", "different"),// id → di
        ("whne", "when"),          // ne → en
        ("thne", "then"),
        ("elt", "let"),            // el → le
        ("peopel", "people"),
        ("littel", "little"),
        ("mroe", "more"),          // ro → or
        ("wrok", "work"),
        ("relaly", "really"),      // la → al
        ("tlak", "talk"),
        ("acn", "can"),            // ac → ca
        ("beacuse", "because"),
        ("itme", "time"),          // it → ti
        ("sitll", "still"),
        ("untill", "until"),
        ("becaues", "because"),    // es → se
        ("afetr", "after"),        // et → te
        ("betetr", "better"),
        ("yoru", "your"),          // ru → ur
        ("foru", "four"),
        ("statr", "start"),        // tr → rt
        ("heatr", "heart"),
        ("bcak", "back"),          // ca → ac
        ("plcae", "place"),
        ("alst", "last"),          // al → la
        ("palce", "place"),
        ("amke", "make"),          // am → ma
        ("carzy", "crazy"),        // ar → ra
        ("staright", "straight"),
        ("olok", "look"),          // ol → lo
        ("olve", "love"),
        ("nede", "need"),          // de → ed
        ("gte", "get"),            // te → et
        ("bceause", "because"),    // ce → ec
        ("sceond", "second"),
        ("oto", "too"),            // ot → to
        ("inot", "into"),
        ("isnce", "since"),        // is → si
        ("buisness", "business"),
        ("anme", "name"),          // an → na
        ("inght", "night"),        // in → ni
        ("ohw", "how"),            // oh → ho
        ("noly", "only"),          // no → on
    ])
    func transposedDigraphSurfacesAsOneRuleEdit(typed: String, correct: String) {
        let pool = Self.digraphTargets.preTruncationCorrections(
            for: typed,
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        )
        let match = pool.first { $0.word == correct }
        #expect(match != nil,
                "\(typed) should reach \(correct); got \(pool.prefix(6).map(\.word))")
        #expect(match?.substitutionCount == 1,
                "\(typed) → \(correct) must be the one swap edit, not a multi-edit derivation")
    }

    private static let digraphCommon = TestTrie.synthetic([
        "the": 22_761_659, "they": 3_060_204, "he": 5_516_364, "Theo": 5_348, "here": 3_138_591,
        "hate": 83_090, "this": 5_723_903, "hits": 8_593, "this'll": 3_463, "his": 1_640_695,
        "history": 69_119, "think": 1_129_120, "thinking": 188_042, "thing": 697_528,
        "thinly": 232, "thanking": 2_677, "with": 3_806_977, "without": 288_540,
        "white": 111_811, "whites": 3_218, "Whitney": 3_781, "whit": 1_363, "which": 422_483,
        "whichever": 2_389, "Wusih": 16, "while": 228_612, "chihuahua": 401, "Chihuahua": 400,
        "first": 656_387, "firstly": 2_037, "farts": 1_792, "gifts": 10_998, "forts": 430,
        "you": 28_787_591, "your": 4_610_945, "yup": 13_494, "Youtube": 2_445, "York": 65_880,
        "Yukon": 520, "that": 6_973_431, "Ethel": 3_271, "ethics": 3_222, "that's": 2_097_025,
        "taut": 352, "Tahiti": 938, "tattoo": 11_407, "Thatcham": 22, "just": 3_313_869,
        "justice": 36_481, "Justin": 13_578, "Sutton": 2_707,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// The cases that must WIN the auto-applied slot, not merely be reachable.
    /// These are the highest-frequency targets in the class, where a
    /// transposition of a very common word should be repaired outright.
    @Test(arguments: [
        ("hte", "the"),
        ("htis", "this"),
        ("thnik", "think"),
        ("wiht", "with"),
        ("whcih", "which"),
        ("firts", "first"),
        ("yuo", "you"),
        ("teh", "the"),        // reinstated with eh → he
        ("taht", "that"),      // reinstated with ah → ha
        ("jsut", "just"),      // reinstated with su → us
    ])
    func commonTransposedWordAutoCorrects(typed: String, correct: String) {
        let top = topCorrections(for: typed, in: Self.digraphCommon)
        #expect(top.first == correct,
                "\(typed) must auto-correct to \(correct); got \(top)")
    }

    // MARK: - Lowercase wins an exact tie (#230)

    /// `Lot` and `lot` at ONE frequency: the tie the cases below are about.
    private static let lotTie = TestTrie.synthetic([
        "a": 14_333_787, "lot": 411_660, "Lot": 411_660, "a lot": 0, "alto": 699,
    ], corpusTotal: TestTrie.shippedLatinCorpusTotal)

    /// `alot` offered `a Lot` — the proper noun — ahead of `a lot`.
    ///
    /// Not a scoring bug: `Lot` and `lot` carried the SAME corpus frequency
    /// (411660), so both derivations score identically to the last decimal and
    /// the sort fell through to its deterministic fallback, which compares code
    /// points and puts uppercase first. A capitalised twin sharing a spelling and
    /// a frequency is almost always a proper noun, and mid-sentence the common
    /// word is what was meant.
    @Test func lowercaseWinsAnExactTieWithItsCapitalisedTwin() {
        let ranked = topCorrections(for: "alot", in: Self.lotTie)

        guard let lot = ranked.firstIndex(where: { $0.lowercased() == "a lot" }),
              let capitalised = ranked.firstIndex(of: "a Lot") else {
            Issue.record("Expected both casings in the pool; got \(ranked.prefix(6))")
            return
        }
        #expect(lot < capitalised, "The common word leads its proper-noun twin; got \(ranked.prefix(4))")
    }

    /// The same rule one word down: bare `lot` before `Lot`. Read from the
    /// pool, since the two offered slots go to the compounds.
    @Test func theBareWordLeadsItsProperNounTwin() {
        let ranked = Self.lotTie.preTruncationCorrections(
            for: "alot",
            rules: LatinSpellingCorrectionRules.directedRules,
            adjacencyNeighbors: LatinKeyboardAdjacency.qwertyNeighbors,
            reachableLigatures: [:]
        ).map(\.word)

        guard let lower = ranked.firstIndex(of: "lot"), let upper = ranked.firstIndex(of: "Lot") else {
            Issue.record("Expected both casings in the pool; got \(ranked.prefix(6))")
            return
        }
        #expect(lower < upper, "got \(ranked.prefix(6))")
    }

    /// The tiebreak must not disturb words that merely differ in case at a
    /// DIFFERENT score — only exact ties are reordered.
    @Test func adifferentlyScoredCandidateKeepsItsPlace() {
        let ranked = topCorrections(for: "alot", in: Self.lotTie)

        #expect(ranked.first?.lowercased() == "a lot",
                "The highest-scoring candidate still leads; got \(ranked.prefix(3))")
    }

    /// `sorted(by:)` needs a strict weak order; the twin rule once made a
    /// cycle, `Beninese` < `Braunton` < `beninese` < `Beninese`, so equal
    /// scores came out in whatever order the sort happened to visit them.
    @Test func rankingIsAStrictTotalOrder() {
        let tied = ["Beninese", "Braunton", "beninese", "Lot", "lot", "LOT", "bra", "Bra"].map {
            SpellingCorrection(word: $0, substitutionCount: 1, typedEndingCount: 0, score: 0.5)
        }
        let corrections = tied + [
            SpellingCorrection(word: "lot", substitutionCount: 1, typedEndingCount: 1, score: 0.5),
            SpellingCorrection(word: "lot", substitutionCount: 2, typedEndingCount: 0, score: 0.5),
            SpellingCorrection(word: "Braunton", substitutionCount: 1, typedEndingCount: 0, score: 0.7),
        ]
        let ranksAhead = SpellingCorrection.ranksAhead
        for a in corrections {
            #expect(!ranksAhead(a, a), "irreflexive: \(a)")
            for b in corrections where a != b {
                #expect(ranksAhead(a, b) != ranksAhead(b, a), "exactly one leads: \(a), \(b)")
                for c in corrections where ranksAhead(a, b) && ranksAhead(b, c) {
                    #expect(ranksAhead(a, c), "transitive: \(a) < \(b) < \(c)")
                }
            }
        }
        #expect(ranksAhead(tied[2], tied[0]), "the lowercase twin leads at an exact tie (#230)")
    }
}
