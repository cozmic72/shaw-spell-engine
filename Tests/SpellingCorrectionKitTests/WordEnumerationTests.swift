//
//  WordEnumerationTests.swift
//  SpellingCorrectionKitTests
//
//  `forEachWord` lists what the trie can spell, at the frequency the walk
//  ranks each word by.
//

import Foundation
import Testing
@testable import SpellingCorrectionKit

struct WordEnumerationTests {

    private struct NoResources: ResourceLoading {
        func url(forResource name: String, withExtension ext: String) -> URL? { nil }
    }

    private static func loadedTrie(_ resourceName: String) -> AutocompleteTrie {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        let selection = try! TrieSelection(resourceName: resourceName)
        try! trie.build(from: selection.script, dialect: selection.dialect)
        return trie
    }

    private static let latinTrie = loadedTrie("latin-gb")
    private static let shavianBritishTrie = loadedTrie("shavian-gb")

    private static func enumerated(_ trie: AutocompleteTrie) -> [String: [Double]] {
        var words: [String: [Double]] = [:]
        trie.forEachWord { words[$0, default: []].append($1) }
        return words
    }

    private static let latinWords = enumerated(latinTrie)

    private func node(spelling word: String, in trie: AutocompleteTrie) throws -> UInt32 {
        var index = trie.rootIndex
        for character in word {
            index = try #require(trie.childIndex(of: index, matching: character))
        }
        return index
    }

    @Test func aBuiltVocabularyIsListedExactlyAtItsFlooredLogFrequencies() {
        let trie = AutocompleteTrie(resources: NoResources())
        trie.build(fromEntries: [("the", 1000), ("then", 50), ("uncounted", 0)])

        let words = Self.enumerated(trie)

        #expect(words == [
            "the": [log(1000)],
            "then": [log(50)],
            "uncounted": [log(Double(AutocompleteTrie.unknownFrequencyFloor))],
        ])
    }

    /// An empty entry marks the root as a word; it spells nothing to list.
    @Test func anEmptyEntryIsNotListed() {
        let words = Self.enumerated(TestTrie.synthetic(["": 5, "a": 3]))

        #expect(words == ["a": [log(3)]])
    }

    @Test func aStoredWordIsListedAtItsOwnFrequency() throws {
        let theNode = try node(spelling: "the", in: Self.latinTrie)
        #expect(Self.latinWords["the"] == [Self.latinTrie.logFrequency(ofStoredWordAt: theNode)])
    }

    /// `acidities` is no stored entry: it composes `acidit` with a mounted
    /// ending, and is listed at that mount's price.
    @Test func aComposedSurfaceIsListedAtItsMountsPrice() throws {
        let trie = Self.latinTrie
        let stem = try node(spelling: "acidit", in: trie)
        let graftRoot = try #require(trie.children(of: stem).first {
            trie.graftRootIndices.contains($0) && trie.nodes[Int($0)].char == "i"
        })
        let price = try #require(trie.logPrice(of: .init(stem: stem, graftRoot: graftRoot)))

        #expect(Self.latinWords["acidities"] == [price])
    }

    /// A mount edge the loaded dialect does not price is another dialect's word
    /// formation, and spells nothing here.
    @Test func anUnpricedMountSpellsNothing() throws {
        let trie = Self.shavianBritishTrie
        var unpricedSurfaces: [String] = []
        trie.forEachLexicalEdge { stem, child, spelledStem in
            guard trie.graftRootIndices.contains(child),
                  trie.logPrice(of: .init(stem: stem, graftRoot: child)) == nil,
                  trie.nodes[Int(child)].isWord,
                  let char = trie.nodes[Int(child)].char,
                  trie.wordNodeIndex(for: spelledStem + String(char)) == nil
            else { return }
            unpricedSurfaces.append(spelledStem + String(char))
        }
        try #require(!unpricedSurfaces.isEmpty, "The British trie must carry a mount it does not price")

        let words = Self.enumerated(trie)
        let leaked = unpricedSurfaces.filter { words[$0] != nil }
        #expect(leaked.isEmpty, "Listed through an unpriced mount: \(leaked.prefix(5))")
    }
}

private extension AutocompleteTrie {
    /// Every edge out of a lexical node, with the surface the stem spells.
    func forEachLexicalEdge(_ body: (_ stem: UInt32, _ child: UInt32, _ spelledStem: String) -> Void) {
        var stack: [(UInt32, String)] = [(rootIndex, "")]
        while let (nodeIndex, spelled) = stack.popLast() {
            for child in children(of: nodeIndex) {
                body(nodeIndex, child, spelled)
                guard !graftRootIndices.contains(child), let char = nodes[Int(child)].char else { continue }
                stack.append((child, spelled + String(char)))
            }
        }
    }
}
