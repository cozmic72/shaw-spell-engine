//
//  TrieNode.swift
//  Shaw Keys Extension
//
//  Trie node for efficient prefix-based word completion
//  Uses index-based references instead of pointers for memory efficiency
//

import Foundation

/// A node in the autocomplete Trie.
///
/// Held by the hundred thousand in a keyboard extension's memory, so its
/// fields are declared widest first: Swift lays them out in declaration order.
struct TrieNode {
    /// Index of parent node (0 for root, which points to itself)
    var parent: UInt32 = 0

    /// Frequency of the word this node completes (when `isWord`), consumed at
    /// query time by ranking and spelling-correction scoring.
    ///
    /// Zero is a real frequency, not an absence: wordhood is `isWord`.
    var frequency: UInt32 = 0

    /// Where this node's child indices run in `AutocompleteTrie.childPool`.
    var childStart: UInt32 = 0

    /// Where this node's baked completions run in
    /// `AutocompleteTrie.completionPool`: the node indices of the top words in
    /// its subtree, best first (see the build tool's backpropagation).
    var completionStart: UInt32 = 0

    var childCount: UInt16 = 0

    var completionCount: UInt8 = 0

    /// The character on the edge arriving here, in `TrieAlphabet`.
    var code: UInt8 = TrieAlphabet.noCharacter

    /// Whether some arrival at this node completes a valid word.
    ///
    /// A word is often an INTERIOR node — `hop` is a word and a prefix of
    /// `hoping` — so this is unrelated to whether the node has children.
    ///
    /// Stored on the arriving EDGE in the .bin and resolved onto the node here
    /// at load, once the active dialect is known.
    var isWord: Bool = false

    /// The character on the edge arriving here; nil for the root.
    var char: Character? { TrieAlphabet.character(of: code) }
}
