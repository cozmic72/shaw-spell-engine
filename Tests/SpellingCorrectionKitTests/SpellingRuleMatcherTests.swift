//
//  SpellingRuleMatcherTests.swift
//  Shaw Keys CoreTests
//
//  Tests for the keyword-trie matcher over literal rule sources: querying at
//  a position must return exactly the rules whose source matches the typed
//  text there — including ALL rules sharing a source — and nothing else.
//  Position constraints (.initial/.final) are deliberately NOT the matcher's
//  job; the walk checks them, so the matcher returns constrained rules at any
//  position their source matches textually.
//

import Testing
@testable import SpellingCorrectionKit

struct SpellingRuleMatcherTests {

    // Small rule set covering the interesting shapes: a single-Character
    // source that is a PREFIX of a multi-Character source, TWO rules sharing
    // that multi-Character source, and two unrelated sources that must never
    // be returned for the queried text.
    private let shortRule = SpellingCorrectionRule(
        source: "𐑯", replacement: "𐑙", position: .final, symmetric: false)
    private let sharedRuleA = SpellingCorrectionRule(
        source: "𐑯𐑜", replacement: "𐑙", position: .any, symmetric: false)
    private let sharedRuleB = SpellingCorrectionRule(
        source: "𐑯𐑜", replacement: "𐑙𐑜", position: .any, symmetric: false)
    private let otherRule = SpellingCorrectionRule(
        source: "𐑕", replacement: "𐑟", position: .any, symmetric: false)
    private let unmatchedRule = SpellingCorrectionRule(
        source: "𐑞", replacement: "𐑛", position: .any, symmetric: false)

    private var matcher: SpellingRuleMatcher {
        SpellingRuleMatcher(rules: [shortRule, sharedRuleA, sharedRuleB, otherRule, unmatchedRule])
    }

    @Test func returnsEveryRuleAlongTheMatchingPathIncludingBothSharedSourceRules() {
        // "𐑯𐑜𐑒" at position 0: 𐑯 matches (length 1) and BOTH 𐑯𐑜 rules match
        // (length 2). 𐑕 and 𐑞 do not match. shortRule is position-constrained
        // (.final) yet still returned — constraint checking belongs to the
        // walk, not the matcher.
        let matches = matcher.matches(in: Array("𐑯𐑜𐑒"), at: 0)

        #expect(matches.count == 3)
        #expect(matches.contains { $0.rule == shortRule && $0.sourceLength == 1 })
        #expect(matches.contains { $0.rule == sharedRuleA && $0.sourceLength == 2 })
        #expect(matches.contains { $0.rule == sharedRuleB && $0.sourceLength == 2 })
    }

    @Test func matchesAreAnchoredAtTheQueriedPosition() {
        let typed = Array("𐑑𐑯𐑜")

        // At position 0 (𐑑) nothing matches; at position 1 the full 𐑯/𐑯𐑜
        // family matches, proving the descent starts at the queried offset.
        #expect(matcher.matches(in: typed, at: 0).isEmpty)

        let atOne = matcher.matches(in: typed, at: 1)
        #expect(atOne.count == 3)
        #expect(atOne.contains { $0.rule == shortRule && $0.sourceLength == 1 })
        #expect(atOne.contains { $0.rule == sharedRuleA && $0.sourceLength == 2 })
        #expect(atOne.contains { $0.rule == sharedRuleB && $0.sourceLength == 2 })
    }

    @Test func divergingTextStopsBeforeLongerSources() {
        // "𐑯𐑒": the descent takes the 𐑯 edge (emitting shortRule) but 𐑒
        // diverges from 𐑜, so neither shared-source rule is returned.
        let matches = matcher.matches(in: Array("𐑯𐑒"), at: 0)

        #expect(matches.count == 1)
        #expect(matches.first?.rule == shortRule)
        #expect(matches.first?.sourceLength == 1)
    }

    @Test func unrelatedSourceMatchesExactlyOnce() {
        let matches = matcher.matches(in: Array("𐑕𐑕"), at: 0)

        #expect(matches.count == 1)
        #expect(matches.first?.rule == otherRule)
    }

    @Test func queryAtEndOfInputReturnsNothing() {
        let typed = Array("𐑯𐑜")
        #expect(matcher.matches(in: typed, at: typed.count).isEmpty)
    }

    @Test func emptySourceRuleAloneYieldsAnEmptyMatcher() {
        // An empty source cannot advance the walk, so such a rule must not
        // enter the keyword trie: a matcher built from it alone matches
        // nothing anywhere, rather than matching everywhere.
        //
        // Previously this fixture was the structural doubleLetterCollapse
        // rule, which was the only empty-source rule the tables carried. That
        // mechanism is gone, but the matcher's guard against a sourceless rule
        // is still worth pinning.
        let emptySourceRule = SpellingCorrectionRule(
            source: "", replacement: "", position: .any, symmetric: false)
        let emptyOnly = SpellingRuleMatcher(rules: [emptySourceRule])
        #expect(emptyOnly.matches(in: Array("𐑯𐑯"), at: 0).isEmpty)
    }
}
