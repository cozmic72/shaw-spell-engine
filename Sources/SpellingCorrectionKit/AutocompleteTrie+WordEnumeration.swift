//
//  AutocompleteTrie+WordEnumeration.swift
//  SpellingCorrectionKit
//
//  Every word the loaded dialect can spell, with the log frequency the
//  correction walk would score it at.
//

import Foundation

extension AutocompleteTrie {

    /// Visits every word of the loaded dialect once per surface: the stored
    /// entries, and every composed surface a priced mount licenses.
    ///
    /// The log frequency is the one the correction walk ranks the word by, so a
    /// consumer ranking these words agrees with the walk about how common each
    /// one is. Order is unspecified.
    public func forEachWord(_ body: (_ word: String, _ logFrequency: Double) -> Void) {
        precondition(isBuilt, "Words were listed from a trie that has not finished building")
        var spelled: [Character] = []
        visitLexicalWords(below: rootIndex, spelled: &spelled, body)
    }

    private func visitLexicalWords(
        below nodeIndex: UInt32,
        spelled: inout [Character],
        _ body: (String, Double) -> Void
    ) {
        if nodeIndex != rootIndex, nodes[Int(nodeIndex)].isWord {
            body(String(spelled), logFrequency(ofStoredWordAt: nodeIndex))
        }
        for child in children(of: nodeIndex) {
            guard let char = nodes[Int(child)].char else { continue }
            spelled.append(char)
            if graftRootIndices.contains(child) {
                if let mountPrice = logPrice(of: Mount(stem: nodeIndex, graftRoot: child)) {
                    visitComposedWords(below: child, spelled: &spelled, pricedAt: mountPrice, body)
                }
            } else {
                visitLexicalWords(below: child, spelled: &spelled, body)
            }
            spelled.removeLast()
        }
    }

    /// Inside a mounted subtrie every word takes the mount's price: its nodes
    /// are shared by every stem and carry no frequency of their own.
    private func visitComposedWords(
        below nodeIndex: UInt32,
        spelled: inout [Character],
        pricedAt mountPrice: Double,
        _ body: (String, Double) -> Void
    ) {
        if nodes[Int(nodeIndex)].isWord {
            body(String(spelled), mountPrice)
        }
        for child in children(of: nodeIndex) {
            guard let char = nodes[Int(child)].char else { continue }
            spelled.append(char)
            visitComposedWords(below: child, spelled: &spelled, pricedAt: mountPrice, body)
            spelled.removeLast()
        }
    }
}
