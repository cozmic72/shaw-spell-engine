//
//  LatinSpellingCorrectionRulesTests.swift
//  Shaw Keys CoreTests
//
//  Tests that the Latin spelling correction rule table exposes rules with
//  correct fields, and that its directed expansion covers the retired
//  build-tool rule file's misspelling classes. Shape tests only — correction
//  behaviour over the real dictionary lives in LatinSpellingCorrectionTests.
//

import Testing
@testable import SpellingCorrectionKit

struct LatinSpellingCorrectionRulesTests {

    // MARK: - Table presence

    @Test func tableIsNotEmpty() {
        #expect(!LatinSpellingCorrectionRules.rules.isEmpty)
    }

    @Test func canonicalTableHasExpectedRuleCount() {
        // A: 6 vowel pairs + B: 1 (ie/ei) + C: 12 expansions + 1 structural
        // + D: 4 consonant confusions + E: 1 (er/re) + F: 2 suffix pairs
        // + G: 4 dropped-inaudible-suffix rules + H: 3 suffix morphology
        // + I: 2 omitted silent letters = 36
        // + J: 55 measured transposed-digraph swaps = 91
        #expect(LatinSpellingCorrectionRules.rules.count == 109)
    }

    /// Look up a literal rule by its typed→correct source and replacement.
    private func literalRule(source: String, replacement: String) -> SpellingCorrectionRule? {
        LatinSpellingCorrectionRules.rules.first {
            $0.kind == .literal && $0.source == source && $0.replacement == replacement
        }
    }

    // MARK: - Specific rules present with correct fields

    @Test func vowelConfusionIsSymmetricAnyAtBaseline() {
        let rule = literalRule(source: "a", replacement: "e")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == true)
        #expect(rule?.weight == SpellingCorrectionRule.baselineWeight)
    }

    @Test func ieEiConfusionIsCheaperThanBaseline() {
        let rule = literalRule(source: "ie", replacement: "ei")
        #expect(rule != nil)
        #expect(rule?.symmetric == true)
        #expect(rule?.weight == LatinSpellingCorrectionRules.weightHomophonePairConfusion)
        #expect(LatinSpellingCorrectionRules.weightHomophonePairConfusion
                < SpellingCorrectionRule.baselineWeight)
    }

    @Test func consonantDoublingExpansionsAreOneWay() {
        // Typed single → correct double must be literal one-way rules (the
        // reverse direction is the structural collapse, not a literal pair).
        for consonant in ["s", "t", "l", "n", "m", "p", "r", "f", "g", "c", "d", "b"] {
            let rule = literalRule(source: consonant, replacement: consonant + consonant)
            #expect(rule != nil, "missing \(consonant) → \(consonant + consonant) expansion")
            #expect(rule?.symmetric == false)
            #expect(rule?.weight == LatinSpellingCorrectionRules.weightConsonantDoubling)
        }
    }

    /// Latin carries one explicit collapse row per doubling English
    /// orthography actually uses — not a generic rule that collapsed ANY
    /// doubled letter.
    ///
    /// Membership is measured against the shipped dictionary, not guessed.
    /// `ee` and `oo` are in it because they are the second and third commonest
    /// doublings in English after `ll`. `yy`, `ww`, `hh` and `kk` are in for
    /// the opposite reason: English does not spell them, but the letters end
    /// very common words, so a doubled final keystroke is an ordinary slip —
    /// and their rarity in the orthography is exactly what makes the collapse
    /// unambiguous (1 real-word collision each at most, against 105 for `ee`).
    /// `vv`, `ii`, `uu` and `aa` stay out (savvy, skiing, vacuum, aardvark),
    /// and `jj`/`qq` do not occur at all; those fall back to deletion.
    @Test func latinCollapseRowsCoverTheAttestedDoublings() {
        let collapses = LatinSpellingCorrectionRules.rules.filter {
            $0.source.count == 2
                && $0.replacement.count == 1
                && $0.source.first == $0.source.last
                && $0.source.first == $0.replacement.first
        }
        let sources = Set(collapses.map(\.source))
        #expect(sources == ["ll", "ss", "tt", "rr", "nn", "pp", "ff", "mm",
                            "gg", "dd", "cc", "bb", "zz", "ee", "oo",
                            "yy", "ww", "hh", "kk"])
        for rule in collapses {
            #expect(rule.weight == LatinSpellingCorrectionRules.weightConsonantDoubling,
                    "\(rule.source) must carry the doubling weight")
            #expect(!rule.symmetric,
                    "\(rule.source) collapse is one-way; the expansion rows carry the reverse")
        }
        // The generic mechanism's shape must not return.
        #expect(!LatinSpellingCorrectionRules.rules.contains { $0.source.isEmpty })
    }

    @Test func silentGhtIsDearerThanBaseline() {
        let rule = literalRule(source: "t", replacement: "ght")
        #expect(rule != nil)
        #expect(rule?.symmetric == true)
        #expect(rule?.weight == LatinSpellingCorrectionRules.weightSilentGht)
        #expect(LatinSpellingCorrectionRules.weightSilentGht
                > SpellingCorrectionRule.baselineWeight)
    }

    @Test func droppedInaudibleSuffixRulesAreCheaperThanBaseline() {
        // ly ↔ ely and cly ↔ cally carry both attested directions; the -eable
        // expansions are one-way (the e after soft c/g is dropped, never
        // intruded). All final-anchored, all at the inaudible-letters weight.
        let symmetric = [("ly", "ely"), ("cly", "cally")]
        let oneWay = [("cable", "ceable"), ("gable", "geable")]
        for (source, replacement) in symmetric + oneWay {
            let rule = literalRule(source: source, replacement: replacement)
            #expect(rule != nil, "missing \(source) → \(replacement)")
            #expect(rule?.position == .final)
            #expect(rule?.symmetric == symmetric.contains { $0 == (source, replacement) })
            #expect(rule?.weight == LatinSpellingCorrectionRules.weightInaudibleSuffixLetters)
        }
        #expect(LatinSpellingCorrectionRules.weightInaudibleSuffixLetters
                < SpellingCorrectionRule.baselineWeight)
    }

    @Test func suffixMorphologyRulesArePresentAtBaseline() {
        // tion ↔ sion and ous ↔ ious carry both attested misdirections and
        // apply anywhere so inflected/derived forms stay reachable; ys → ies
        // is one-way and final (the reverse error is a different
        // substitution, not this rule's inverse).
        let tion = literalRule(source: "tion", replacement: "sion")
        #expect(tion?.position == .any)
        #expect(tion?.symmetric == true)
        let ious = literalRule(source: "ous", replacement: "ious")
        #expect(ious?.position == .any)
        #expect(ious?.symmetric == true)
        let ys = literalRule(source: "ys", replacement: "ies")
        #expect(ys?.position == .final)
        #expect(ys?.symmetric == false)
        for rule in [tion, ious, ys] {
            #expect(rule?.weight == SpellingCorrectionRule.baselineWeight)
        }
    }

    @Test func omittedSilentLetterRulesAreOneWayAndDearerThanBaseline() {
        // People omit letters they cannot hear; the hypercorrect reverse is
        // not an attested class, so both rules are one-way. wh- is anchored
        // to word-initial position; acqu- applies anywhere so prefixed forms
        // ("reaquire" → "reacquire") stay reachable.
        let wh = literalRule(source: "w", replacement: "wh")
        #expect(wh?.position == .initial)
        #expect(wh?.symmetric == false)
        let acqu = literalRule(source: "aqu", replacement: "acqu")
        #expect(acqu?.position == .any)
        #expect(acqu?.symmetric == false)
        for rule in [wh, acqu] {
            #expect(rule?.weight == LatinSpellingCorrectionRules.weightSilentLetter)
        }
        #expect(LatinSpellingCorrectionRules.weightSilentLetter
                > SpellingCorrectionRule.baselineWeight)
    }

    // MARK: - Directed expansion

    @Test func directedRulesExpandSymmetricPairsBothWays() {
        // Groups A–I: 18 symmetric literals expand to 36 + 17 one-way
        // expansions + 1 structural = 54. Group J adds 18 symmetric (→ 36) and
        // 37 one-way = 73, for 127.
        #expect(LatinSpellingCorrectionRules.directedRules.count == 145)

        // A symmetric pair must appear in both directions.
        let forward = LatinSpellingCorrectionRules.directedRules.contains {
            $0.source == "ie" && $0.replacement == "ei"
        }
        let reverse = LatinSpellingCorrectionRules.directedRules.contains {
            $0.source == "ei" && $0.replacement == "ie"
        }
        #expect(forward && reverse)
    }

    // MARK: - Transposed digraphs (Group J)

    @Test func transposedDigraphRulesAreTheCheapestInTheTable() {
        // The weight ordering is the claim: a motor slip is a likelier
        // explanation of a mismatch than any spelling belief, so this class
        // must undercut every other weighted class in the table.
        let transposed = LatinSpellingCorrectionRules.weightTransposedDigraph
        #expect(transposed < LatinSpellingCorrectionRules.weightHomophonePairConfusion)
        #expect(transposed < LatinSpellingCorrectionRules.weightConsonantDoubling)
        #expect(transposed < LatinSpellingCorrectionRules.weightInaudibleSuffixLetters)
        #expect(transposed < LatinSpellingCorrectionRules.weightSilentLetter)
        #expect(transposed < LatinSpellingCorrectionRules.weightSilentGht)
        #expect(transposed < SpellingCorrectionRule.baselineWeight)
    }

    @Test func transposedDigraphRulesAreTwoCharacterSwaps() {
        // Every rule priced as a transposition must BE one — the replacement is
        // the source reversed — whichever group declares it. This is what makes
        // the class mechanically checkable rather than a list to trust, and it
        // is why the check is by WEIGHT rather than by group: 55 rules in
        // Group J plus `er` ↔ `re`, which Group E declares (centre/center) but
        // which is priced here because a finger swap is its cheaper class.
        // That row satisfies every structural assertion below, which is the
        // evidence it belongs to this class regardless of where it is written.
        let swaps = LatinSpellingCorrectionRules.rules.filter {
            $0.weight == LatinSpellingCorrectionRules.weightTransposedDigraph
        }
        #expect(swaps.count == 56)
        for rule in swaps {
            #expect(rule.kind == .literal)
            #expect(rule.position == .any)
            #expect(rule.source.count == 2, "\(rule.source) is not a digraph")
            #expect(String(rule.source.reversed()) == rule.replacement,
                    "\(rule.source) → \(rule.replacement) is not a transposition")
        }
    }

    /// The swaps measured clean in BOTH directions are the only symmetric ones;
    /// the rest are one-way because only one direction cleared the sweep.
    ///
    /// `er` is in the set because Group E declares it symmetric — both
    /// `centre` → `center` and the reverse are real — and it is priced as a
    /// transposition, so it is caught by the same weight filter. See
    /// `erReIsPricedAsAFingerSwapInASingleRow`.
    @Test func onlyMeasuredBothWaySwapsAreSymmetric() {
        let symmetricSwaps = Set(
            LatinSpellingCorrectionRules.rules
                .filter { $0.weight == LatinSpellingCorrectionRules.weightTransposedDigraph && $0.symmetric }
                .map(\.source)
        )
        #expect(symmetricSwaps == ["ni", "se", "de", "et", "it", "ne", "na", "ra", "ta",
                                   "el", "ro", "la", "il", "si", "ec", "rt", "ac", "ol", "er"])
    }

    /// `ie` ↔ `ei` must NOT be duplicated into Group J — Group B already
    /// carries it, and a second copy would buy nothing while double-counting
    /// the class in every count above.
    @Test func ieEiIsNotDuplicatedIntoTheTransposedGroup() {
        let copies = LatinSpellingCorrectionRules.rules.filter {
            $0.source == "ie" && $0.replacement == "ei"
        }
        #expect(copies.count == 1)
        #expect(copies.first?.weight == LatinSpellingCorrectionRules.weightHomophonePairConfusion)
    }

    /// These high-win swaps are ADMITTED, and their admission is the spec.
    ///
    /// An earlier revision excluded every one of them for connecting a common
    /// correctly-typed word to another real word. That criterion was wrong and
    /// has been retired by direction: a valid→valid connection cannot overwrite
    /// correct typing, because the typed word owns slot 1 and slots 2–3
    /// auto-apply only when the typed word is INVALID. The connection is a
    /// tappable alternative, not a substitution — so it is a ranking question,
    /// not a membership one, and membership is decided on win mass alone.
    ///
    /// Pinned in the positive so the superseded criterion cannot creep back and
    /// silently strip the table's best-scoring rules again.
    @Test(arguments: [
        ("no", "on"),   // no (4374975) ↔ on (4821861)
        ("or", "ro"),   // for (5174060) → fro
        ("it", "ti"),   // it (13631703) ↔ ti
        ("at", "ta"),   // at (2431398) → ta
        ("id", "di"),   // said (818878) → sadi
        ("es", "se"),   // does (478174) → dose
        ("ev", "ve"),   // ever (444088) → veer
        ("ir", "ri"),   // tired (76540) → tried — the class this criterion cost
    ])
    func highWinSwapIsAdmittedDespiteConnectingRealWords(source: String, replacement: String) {
        let admitted = LatinSpellingCorrectionRules.directedRules.contains {
            $0.weight == LatinSpellingCorrectionRules.weightTransposedDigraph
                && $0.source == source && $0.replacement == replacement
        }
        #expect(admitted,
                "\(source) → \(replacement) clears the win-mass floor and must be in the table")
    }

    /// `er` ↔ `re` is carried by ONE row, priced as a FINGER SWAP.
    ///
    /// The pricing is the point, and it supersedes this test's original claim.
    /// A substitution can belong to more than one error class, and the CHEAPEST
    /// APPLICABLE PRICE WINS. This pair has two independent justifications:
    ///
    ///  1. FINGER SWAP — `e` and `r` are adjacent on QWERTY; Group J measured
    ///     this as the highest-scoring swap in English (win mass 15337).
    ///     LAYOUT-DEPENDENT: the reason evaporates on Dvorak.
    ///  2. GB/US ORTHOGRAPHY — `metre`/`meter`, `centre`/`center`,
    ///     `theatre`/`theater`. A spelling difference, not a motor error, so it
    ///     is LAYOUT-INDEPENDENT and holds on every layout.
    ///
    /// So this test guards the row against a specific future mistake: when a
    /// non-QWERTY layout lands, dropping the pair from the swap class because
    /// adjacency no longer applies would silently break the respelling case.
    /// A layout change means reconsidering the PRICE, never removing the ROW.
    ///
    /// This test previously asserted the opposite — that the row must carry
    /// `baselineWeight` — on the grounds that Group J excluded `er` ↔ `re` for
    /// REDUNDANCY (Group E already made those words reachable at one edit).
    /// That reasoning is about REACHABILITY, which is a different question from
    /// pricing, and it left the swap inheriting 3.0 by omission: three times
    /// what every other swap costs. The visible cost was `watre`, where the
    /// one-edit `water` (9.155) lost to the two-edit `what're` (10.867).
    ///
    /// The suite already contradicted itself on this:
    /// `transposedPairIsFixedInPlaceNotByShortening` lists `watre` → `water` as
    /// an expected pass, so one test demanded the outcome another test's
    /// pricing forbade.
    ///
    /// ONE ROW is asserted as an optimization, not a spec: the walk min-merges
    /// derivations by weight, so a duplicate at the same price could never be
    /// the winning derivation and would be dead table. Nothing about the
    /// pricing depends on the row count.
    @Test func erReIsPricedAsAFingerSwapInASingleRow() {
        let copies = LatinSpellingCorrectionRules.rules.filter {
            ($0.source == "er" && $0.replacement == "re")
                || ($0.source == "re" && $0.replacement == "er")
        }
        #expect(copies.count == 1)
        #expect(copies.first?.weight == LatinSpellingCorrectionRules.weightTransposedDigraph)
        #expect(copies.first?.symmetric == true)
    }

    /// The expansion rows are ONE-WAY, so `directed(from:)` must not
    /// manufacture their reverse. The collapse direction is carried by its own
    /// explicit rows instead, and must appear exactly once — not twice, which
    /// is what a symmetric expansion row would produce.
    ///
    /// This previously asserted the collapse direction must NOT exist as a
    /// literal rule at all, on the grounds that a generic structural rule owned
    /// it and "a literal ss → s would double-count it". That mechanism is gone,
    /// so the double-counting risk is now the opposite one: a symmetric
    /// expansion row silently duplicating a collapse row.
    @Test func collapseDirectionAppearsExactlyOnceAndOnlyAsItsOwnRow() {
        let ssCollapses = LatinSpellingCorrectionRules.directedRules.filter {
            $0.source == "ss" && $0.replacement == "s"
        }
        #expect(ssCollapses.count == 1)
        // The expansion row that could have produced a second copy is one-way.
        let ssExpansion = LatinSpellingCorrectionRules.rules.first {
            $0.source == "s" && $0.replacement == "ss"
        }
        #expect(ssExpansion?.symmetric == false)
    }
}
