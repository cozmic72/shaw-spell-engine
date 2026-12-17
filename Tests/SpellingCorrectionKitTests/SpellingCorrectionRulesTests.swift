//
//  SpellingCorrectionRulesTests.swift
//  Shaw Keys CoreTests
//
//  Tests that the T0 spelling correction rule table loads and exposes rules
//  with correct fields. This seam introduces only the data structure, so these
//  tests assert on its shape, not on any correction behaviour.
//

import Testing
@testable import SpellingCorrectionKit

struct SpellingCorrectionRulesTests {

    // MARK: - Table presence

    @Test func tableIsNotEmpty() {
        #expect(!SpellingCorrectionRules.rules.isEmpty)
    }

    @Test func canonicalTableHasExpectedRuleCount() {
        // A tripwire against an accidental edit to the table, not a spec: any
        // deliberate addition updates it. The per-group tally that used to sit
        // here summed to 99 against an asserted 106 — it had drifted twice and
        // was believed, so the number stands alone now.
        #expect(SpellingCorrectionRules.rules.count == 115)
    }

    // MARK: - Specific rules present with correct fields

    /// Look up a literal rule by its typed→correct source and replacement.
    private func literalRule(source: String, replacement: String) -> SpellingCorrectionRule? {
        SpellingCorrectionRules.rules.first {
            $0.kind == .literal && $0.source == source && $0.replacement == replacement
        }
    }

    @Test func groupASchwaRIsSymmetricAny() {
        let rule = literalRule(source: "𐑩𐑮", replacement: "𐑼")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == true)
    }

    @Test func groupAFinalSchwaToErIsAsymmetricFinal() {
        // 𐑩 → 𐑼, final, NOT symmetric — must not be confused with the schwa-r group rule.
        let rule = literalRule(source: "𐑩", replacement: "𐑼")
        #expect(rule != nil)
        #expect(rule?.position == .final)
        #expect(rule?.symmetric == false)
    }

    @Test func groupBYodCoalescenceIsMultiCharGroupSubstitution() {
        // 𐑗𐑵 → 𐑑𐑿 — both sides are multi-character groups.
        let rule = literalRule(source: "𐑗𐑵", replacement: "𐑑𐑿")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == true)
    }

    @Test func groupCVelarNasalHasTwoAsymmetricVariantsFromSameSource() {
        // 𐑯𐑜 → 𐑙 and 𐑯𐑜 → 𐑙𐑜, both NOT symmetric.
        let toNg = literalRule(source: "𐑯𐑜", replacement: "𐑙")
        let toNgG = literalRule(source: "𐑯𐑜", replacement: "𐑙𐑜")
        #expect(toNg?.symmetric == false)
        #expect(toNgG?.symmetric == false)
    }

    /// Schwa insertion is `.any` and cheap.
    ///
    /// This previously asserted `.final`, for `𐑤` alone. Word-final was where
    /// the omission was first noticed, never the real constraint: the schwa is
    /// the letter you skip when you type what you HEAR, and an unstressed vowel
    /// goes under-articulated wherever the syllable falls.
    @Test func syllabicSchwaInsertionIsAnywhereSymmetricAndCheap() {
        for (source, replacement) in [("𐑤", "𐑩𐑤"), ("𐑯", "𐑩𐑯"), ("𐑥", "𐑩𐑥")] {
            let rule = literalRule(source: source, replacement: replacement)
            #expect(rule != nil, "\(source) → \(replacement) must be in the table")
            #expect(rule?.position == .any)
            #expect(rule?.symmetric == true)
            #expect(rule?.weight == SpellingCorrectionRules.weightSchwaInsertion)
        }
        #expect(SpellingCorrectionRules.weightSchwaInsertion
                    < SpellingCorrectionRule.baselineWeight,
                "schwa insertion must be cheaper than the baseline")
    }

    @Test func groupFFinalYIsAsymmetricFinal() {
        let rule = literalRule(source: "𐑰", replacement: "𐑦")
        #expect(rule != nil)
        #expect(rule?.position == .final)
        #expect(rule?.symmetric == false)
    }

    // MARK: - T1 / T2 sample rules

    @Test func t1WrongVowelUnderRIsAsymmetricAny() {
        // 𐑨𐑮 → 𐑸 is a one-way error correction, not a dialect variant.
        let rule = literalRule(source: "𐑨𐑮", replacement: "𐑸")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == false)
    }

    @Test func t1NonRhoticFinalIsSymmetric() {
        // 𐑭 → 𐑸 (final): rhotic/non-rhotic both real, so symmetric.
        let rule = literalRule(source: "𐑭", replacement: "𐑸")
        #expect(rule != nil)
        #expect(rule?.position == .final)
        #expect(rule?.symmetric == true)
    }

    @Test func t1YodDroppingIsSymmetricAny() {
        // 𐑑𐑵 → 𐑑𐑿: American drops yod, British keeps — symmetric conversion.
        let rule = literalRule(source: "𐑑𐑵", replacement: "𐑑𐑿")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == true)
    }

    @Test func t1SuffixIsMultiCharAsymmetricFinal() {
        // 𐑕𐑦𐑩𐑯 → 𐑖𐑩𐑯 — multi-char group, one-way, final.
        let rule = literalRule(source: "𐑕𐑦𐑩𐑯", replacement: "𐑖𐑩𐑯")
        #expect(rule != nil)
        #expect(rule?.position == .final)
        #expect(rule?.symmetric == false)
    }

    @Test func t1SilentLetterCollapseIsInitial() {
        // 𐑢𐑮 → 𐑮 (initial): silent letter, one-way.
        let rule = literalRule(source: "𐑢𐑮", replacement: "𐑮")
        #expect(rule != nil)
        #expect(rule?.position == .initial)
        #expect(rule?.symmetric == false)
    }

    @Test func americanMergerEdgesArePresentAndSymmetric() {
        // The two triangle edges added so LOT(𐑪)/PALM(𐑭)/THOUGHT(𐑷) fully
        // connect — the fix for the typed-𐑭-for-𐑪 "holidays" case.
        let palmToLot = literalRule(source: "𐑭", replacement: "𐑪")
        let thoughtToPalm = literalRule(source: "𐑷", replacement: "𐑭")
        #expect(palmToLot != nil)
        #expect(palmToLot?.position == .any)
        #expect(palmToLot?.symmetric == true)
        #expect(thoughtToPalm != nil)
        #expect(thoughtToPalm?.position == .any)
        #expect(thoughtToPalm?.symmetric == true)
    }

    @Test func americanMergerIsFullyConnectedInDirectedRules() {
        // All six directed edges of the 𐑭/𐑪/𐑷 triangle must be reachable so
        // any dict can correct toward its own form regardless of typed vowel.
        let edges = [("𐑭", "𐑪"), ("𐑪", "𐑭"), ("𐑷", "𐑭"), ("𐑭", "𐑷"),
                     ("𐑷", "𐑪"), ("𐑪", "𐑷")]
        for (source, replacement) in edges {
            let present = SpellingCorrectionRules.directedRules.contains {
                $0.kind == .literal && $0.source == source && $0.replacement == replacement
            }
            #expect(present)
        }
    }

    @Test func t2DiphthongDecompositionIsAsymmetricAny() {
        // 𐑧𐑦 → 𐑱 — one-way decomposition→compound.
        let rule = literalRule(source: "𐑧𐑦", replacement: "𐑱")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == false)
    }

    @Test func t2SyllabicRIsAsymmetricFinal() {
        let rule = literalRule(source: "𐑮", replacement: "𐑼")
        #expect(rule != nil)
        #expect(rule?.position == .final)
        #expect(rule?.symmetric == false)
    }

    // MARK: - Double letters are not a Shavian phenomenon

    /// Shavian carries one collapse row per doubling ATTESTED in the shipped
    /// dictionary, and no more.
    ///
    /// The list is short because Shavian doubles far less than Latin — 0.59% of
    /// entries against 22.9% — not because the phenomenon is absent. This
    /// replaces an assertion that a single GENERIC rule collapsed any doubled
    /// letter in either script; that mechanism priced a doubling English never
    /// uses (`qq` -> `q`) as cheaply as one it uses constantly (`ll` -> `l`).
    ///
    /// 𐑼𐑼 and 𐑦𐑦 are EXCLUDED despite being the two most attested doublings
    /// (141 and 113 types). Both are morphology rather than spelling — the
    /// agentive -𐑼 on an r-coloured stem (𐑥𐑻𐑛𐑼𐑼 "murderer") and -𐑦𐑙 on an
    /// 𐑦-final stem (𐑕𐑑𐑳𐑛𐑦𐑦𐑙 "studying") — so collapsing them destroys a
    /// correctly-spelled word and usually lands on another real one: 109 of 141
    /// for 𐑼𐑼, 15 of 113 for 𐑦𐑦. This test pins that exclusion.
    @Test func shavianCollapseRowsCoverOnlyTheAttestedNonMorphologicalDoublings() {
        let collapses = SpellingCorrectionRules.rules.filter {
            $0.source.count == 2
                && $0.replacement.count == 1
                && $0.source.first == $0.source.last
                && $0.source.first == $0.replacement.first
        }
        #expect(Set(collapses.map(\.source)) == ["𐑯𐑯", "𐑕𐑕", "𐑥𐑥", "𐑽𐑽",
                                                 "𐑒𐑒", "𐑛𐑛", "𐑑𐑑", "𐑐𐑐"])
        for rule in collapses {
            #expect(rule.weight == SpellingCorrectionRules.weightConsonantDoubling)
            #expect(!rule.symmetric, "\(rule.source) collapse is one-way")
        }
        // And no rule may carry an empty source — the generic mechanism's shape.
        #expect(!SpellingCorrectionRules.rules.contains { $0.source.isEmpty })
    }

    // MARK: - Per-rule weights

    @Test func nurseDecompositionWeightOverridesAreApplied() {
        // 𐑳𐑮 → 𐑻 (natural STRUT + r decomposition) is CHEAPER than baseline;
        // 𐑧𐑮 → 𐑻 (Latin-orthography DRESS + r slip) is DEARER — so the
        // likely correction ranks above the unlikely one.
        let strutR = literalRule(source: "𐑳𐑮", replacement: "𐑻")
        let dressR = literalRule(source: "𐑧𐑮", replacement: "𐑻")
        #expect(strutR?.weight == SpellingCorrectionRules.weightNurseFromStrutR)
        #expect(dressR?.weight == SpellingCorrectionRules.weightNurseFromDressR)
        #expect(SpellingCorrectionRules.weightNurseFromStrutR
            < SpellingCorrectionRule.baselineWeight)
        #expect(SpellingCorrectionRules.weightNurseFromDressR
            > SpellingCorrectionRule.baselineWeight)
    }

    @Test func everyRuleWithoutAnOverrideCarriesTheBaselineWeight() {
        // Identified by SOURCE/REPLACEMENT rather than by weight value, so the
        // set stays honest when two overrides share a number: the old filter
        // matched 𐑵↔𐑫 by its 2.0, which the doubling rows also carry, and the
        // clause naming it was dead the day it was written.
        let overriddenPairs: Set<[String]> = [
            ["𐑳𐑮", "𐑻"], ["𐑧𐑮", "𐑻"],   // NURSE decompositions
            ["𐑵", "𐑫"],                  // GOOSE/FOOT
            ["𐑯", "𐑥"], ["𐑧", "𐑨"], ["𐑐", "𐑚"], ["𐑤", "𐑮"],  // re-priced shape pairs
            ["𐑕𐑒", "𐑕𐑜"], ["𐑦𐑒𐑕", "𐑦𐑜𐑟"], ["𐑧𐑒𐑕", "𐑧𐑜𐑟"],  // voicing
            ["𐑨", "𐑭"],                  // trap-bath
            ["𐑕𐑑", "𐑕"],                 // spurious t after s
        ]
        let overridden = SpellingCorrectionRules.rules.filter {
            overriddenPairs.contains([$0.source, $0.replacement])
                || $0.weight == SpellingCorrectionRules.weightConsonantDoubling
                || $0.weight == SpellingCorrectionRules.weightSchwaInsertion
        }
        #expect(overridden.count == 23,
                "two 𐑻 decompositions, eight collapse rows, three schwa insertions, 𐑵↔𐑫, four re-priced shape pairs, three voicing pairs, trap-bath, spurious t")
        for rule in SpellingCorrectionRules.rules where !overridden.contains(rule) {
            #expect(rule.weight == SpellingCorrectionRule.baselineWeight)
        }
    }

    @Test func symmetricExpansionCarriesWeightToBothDirections() {
        // For every symmetric literal rule, the directed table must contain
        // its reverse at the SAME weight — the expansion may never reset a
        // weight to the default.
        for rule in SpellingCorrectionRules.rules where rule.kind == .literal && rule.symmetric {
            let reverse = SpellingCorrectionRules.directedRules.first {
                $0.kind == .literal && $0.source == rule.replacement
                    && $0.replacement == rule.source && $0.position == rule.position
            }
            #expect(reverse?.weight == rule.weight)
        }
    }

    // MARK: - Shape confusion

    /// Shavian reuses one stroke inventory under reflection and rotation, so
    /// each of these is one glyph confused with its own transform.
    ///
    /// Each carries its OWN price, swept individually against a corpus of
    /// typos none of them explains. The weights are written here as LITERALS
    /// rather than as the constants that define them: naming the constant makes
    /// the comparison tautological, so re-pricing a pair would change both sides
    /// at once and the test could never fail.
    @Test(arguments: [
        ("𐑯", "𐑥", 5.0),
        ("𐑧", "𐑨", 4.0),
        ("𐑐", "𐑚", 3.5),
        ("𐑤", "𐑮", 5.0),
        ("𐑓", "𐑝", 3.0),
        ("𐑲", "𐑱", 3.0),
        ("𐑧", "𐑴", 3.0),
    ])
    func shapeConfusionRulesAreSymmetricAnyAtTheirMeasuredWeight(
        source: String, replacement: String, weight: Double
    ) {
        let rule = literalRule(source: source, replacement: replacement)
        #expect(rule != nil, "\(source) ↔ \(replacement) missing from the table")
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == true)
        #expect(rule?.weight == weight)
    }

    /// The four re-priced pairs must stay ABOVE baseline. Each was raised
    /// because at baseline it knocked ordinary transposition and doubling typos
    /// off their correct answers; dropping any back to baseline reintroduces
    /// those demotions.
    @Test func theRepricedShapeConfusionsCostMoreThanBaseline() {
        for weight in [SpellingCorrectionRules.weightNasalShapeConfusion,
                       SpellingCorrectionRules.weightLiquidShapeConfusion,
                       SpellingCorrectionRules.weightOpenVowelShapeConfusion,
                       SpellingCorrectionRules.weightPlosiveShapeConfusion] {
            #expect(weight > SpellingCorrectionRule.baselineWeight)
        }
    }

    /// 𐑵 ↔ 𐑫 is NOT a shape confusion — it scores lowest of any pair
    /// considered on every glyph transform. It is in the table because GOOSE
    /// and FOOT are confusable in the ear, and it is the CHEAPEST pair in the
    /// group because it is the only one that demotes nothing at any weight
    /// swept. This test pins that it is not quietly levelled to baseline.
    @Test func gooseFootConfusionIsCheaperThanTheShapeConfusions() {
        let rule = literalRule(source: "𐑵", replacement: "𐑫")
        #expect(rule != nil)
        #expect(rule?.position == .any)
        #expect(rule?.symmetric == true)
        #expect(rule?.weight == SpellingCorrectionRules.weightGooseFootConfusion)
        #expect(SpellingCorrectionRules.weightGooseFootConfusion
            < SpellingCorrectionRule.baselineWeight)
    }

    // MARK: - KIT/FLEECE ↔ 𐑾 compound confusions

    @Test func compoundIanConfusionRulesAreSymmetricAnyAtBaseline() {
        // 𐑦 ↔ 𐑾 and 𐑰 ↔ 𐑾: the 𐑾 compound reads as an i-quality vowel, so
        // slips run in both directions anywhere in the word (e.g. 𐑮𐑦𐑤𐑦 or
        // 𐑮𐑰𐑤𐑦 for 𐑮𐑾𐑤𐑦 "really").
        for source in ["𐑦", "𐑰"] {
            let rule = literalRule(source: source, replacement: "𐑾")
            #expect(rule != nil)
            #expect(rule?.position == .any)
            #expect(rule?.symmetric == true)
            #expect(rule?.weight == SpellingCorrectionRule.baselineWeight)
        }
    }

    // MARK: - Directed (pre-expanded) rules

    @Test func symmetricRulesYieldBothDirectionsWhenExpanded() {
        // Forward direction present.
        let forward = SpellingCorrectionRules.directedRules.contains {
            $0.kind == .literal && $0.source == "𐑩𐑮" && $0.replacement == "𐑼"
        }
        // Reverse direction present because the rule is symmetric.
        let reverse = SpellingCorrectionRules.directedRules.contains {
            $0.kind == .literal && $0.source == "𐑼" && $0.replacement == "𐑩𐑮"
        }
        #expect(forward)
        #expect(reverse)
    }

    @Test func asymmetricRulesDoNotYieldReverseDirection() {
        // 𐑰 → 𐑦 is NOT symmetric, so 𐑦 → 𐑰 must not appear from this rule's expansion.
        let reversePresent = SpellingCorrectionRules.directedRules.contains {
            $0.kind == .literal && $0.source == "𐑦" && $0.replacement == "𐑰"
        }
        #expect(!reversePresent)
    }

    @Test func directedRuleCountMatchesExpansion() {
        let symmetricLiteralCount = SpellingCorrectionRules.rules.filter {
            $0.kind == .literal && $0.symmetric
        }.count
        // Each symmetric literal rule adds one extra directed rule; everything
        // else (asymmetric literals + the structural rule) passes through once.
        let expected = SpellingCorrectionRules.rules.count + symmetricLiteralCount
        #expect(SpellingCorrectionRules.directedRules.count == expected)
    }

    @Test func directedRuleCountHasExpectedConcreteTotal() {
        // The same tripwire as `canonicalTableHasExpectedRuleCount`, one step
        // downstream: expansion adds one row per symmetric literal, so this
        // number moving while the canonical count holds means the expansion
        // changed, not the table. Derived rather than tallied by hand — the
        // hand-maintained tally that used to sit here had drifted.
        let symmetricLiterals = SpellingCorrectionRules.rules.filter {
            $0.symmetric && $0.kind == .literal
        }.count
        #expect(SpellingCorrectionRules.directedRules.count
            == SpellingCorrectionRules.rules.count + symmetricLiterals)
        #expect(SpellingCorrectionRules.directedRules.count == 171)
    }

    @Test func newSymmetricRuleYieldsBothDirections() {
        // 𐑑𐑵 → 𐑑𐑿 is a symmetric yod-dropping rule; both directions expand.
        let forward = SpellingCorrectionRules.directedRules.contains {
            $0.kind == .literal && $0.source == "𐑑𐑵" && $0.replacement == "𐑑𐑿"
        }
        let reverse = SpellingCorrectionRules.directedRules.contains {
            $0.kind == .literal && $0.source == "𐑑𐑿" && $0.replacement == "𐑑𐑵"
        }
        #expect(forward)
        #expect(reverse)
    }

    @Test func newAsymmetricRuleDoesNotYieldReverse() {
        // 𐑨𐑮 → 𐑸 is NOT symmetric; the reverse 𐑸 → 𐑨𐑮 must not appear.
        let reversePresent = SpellingCorrectionRules.directedRules.contains {
            $0.kind == .literal && $0.source == "𐑸" && $0.replacement == "𐑨𐑮"
        }
        #expect(!reversePresent)
    }

    /// The directed expansion carries no empty-source rule either. A rule with
    /// no source cannot advance the walk, so the matcher now treats one as a
    /// programming error rather than a case to skip.
    @Test func directedRulesCarryNoEmptySourceRule() {
        #expect(!SpellingCorrectionRules.directedRules.contains { $0.source.isEmpty })
    }
}
