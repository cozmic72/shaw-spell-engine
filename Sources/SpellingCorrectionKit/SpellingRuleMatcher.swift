//
//  SpellingRuleMatcher.swift
//  Shaw Keys Core
//
//  Keyword-trie (Aho-Corasick-style) matcher over the SOURCE strings of
//  literal spelling-correction rules.
//
//  The correction walk needs, at every (typed position, trie node) state, the
//  set of literal rules whose source matches the typed text at that position.
//  Scanning every rule with `starts(with:)` costs O(#rules × source length)
//  per state, which scales with the rule set. This matcher instead overlays
//  all rule sources into one keyword trie: walking the typed text down that
//  trie from the query position visits, in order of increasing length, every
//  source that is a prefix of the remaining text — so one descent of cost
//  O(longest matching source) yields exactly the matching rules, independent
//  of how many rules exist.
//
//  Multiple rules may share a source (e.g. 𐑯𐑜 → 𐑙 and 𐑯𐑜 → 𐑙𐑜, or the two
//  𐑧𐑮 rules), so each terminal node carries the LIST of all rules with that
//  exact source. The trie is keyed by Character (grapheme cluster), matching
//  how the walk indexes `typedChars` — Shavian letters and variation-selector
//  characters each stay a single Character, consistent with the rest of the
//  correction code.
//
//  Every rule with a non-empty source enters the trie. An empty source cannot
//  advance the walk, so such a rule is skipped rather than allowed to match
//  everywhere: a zero-length match would return the rule at every position.
//

import Foundation

/// Matches literal spelling-correction rules against typed text by walking a
/// prebuilt keyword trie over all rule sources.
public struct SpellingRuleMatcher {

    /// One keyword-trie node: outgoing Character edges plus every literal rule
    /// whose full source ends exactly at this node.
    private struct Node {
        var children: [Character: Int] = [:]
        var rules: [SpellingCorrectionRule] = []
    }

    /// Flat node storage; the root is index 0 (the empty prefix).
    private var nodes: [Node] = [Node()]

    /// Build the keyword trie from `rules`. A rule with an empty source cannot
    /// advance the walk, so it is skipped: admitting one would make it match at
    /// every position on a zero-length descent.
    public init(rules: [SpellingCorrectionRule]) {
        for rule in rules {
            let source = Array(rule.source)
            guard !source.isEmpty else { continue }
            var current = 0
            for char in source {
                if let next = nodes[current].children[char] {
                    current = next
                } else {
                    nodes.append(Node())
                    let next = nodes.count - 1
                    nodes[current].children[char] = next
                    current = next
                }
            }
            nodes[current].rules.append(rule)
        }
    }

    /// Every literal rule whose source matches `typedChars` starting at
    /// `position`, each paired with its source length in Characters (how far
    /// the typed position advances when the rule is applied). One trie
    /// descent: cost is bounded by the longest source that matches, not by
    /// the number of rules.
    public func matches(
        in typedChars: [Character],
        at position: Int
    ) -> [(rule: SpellingCorrectionRule, sourceLength: Int)] {
        var matched: [(rule: SpellingCorrectionRule, sourceLength: Int)] = []
        var current = 0
        var index = position
        while index < typedChars.count, let next = nodes[current].children[typedChars[index]] {
            current = next
            index += 1
            for rule in nodes[current].rules {
                matched.append((rule: rule, sourceLength: index - position))
            }
        }
        return matched
    }
}
