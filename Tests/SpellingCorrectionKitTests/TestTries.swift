//
//  TestTries.swift
//  SpellingCorrectionKitTests
//
//  The three kinds of trie the package's tests run on.
//

import Foundation
@testable import SpellingCorrectionKit

/// Engine tests state the competition they need, so a change to the shipped
/// data cannot break them. A test on the shipped tries is checking the data,
/// or what the build tool made of it.
enum TestTrie {

    /// `totalWordFrequency` of the shipped tries. A compound is scored as a
    /// joint probability normalised by the whole dictionary's mass, so a
    /// vocabulary pitting compounds against words must carry that mass.
    static let shippedLatinCorpusTotal = 649_131_684
    static let shippedShavianGBCorpusTotal = 729_730_852

    /// Spells the word that carries the rest of `corpusTotal`: a control
    /// character no keyboard types and no rule produces, so no walk reaches it.
    private static let restOfDictionary = "\u{1}"

    /// A trie holding exactly `entries`, with no suffix mounts:
    /// `build(fromEntries:)` cannot make one. With `corpusTotal`, one
    /// unreachable word makes up the difference, so compounds are scored as
    /// they are against the full dictionary.
    static func synthetic(
        _ entries: KeyValuePairs<String, Int>,
        corpusTotal: Int? = nil
    ) -> AutocompleteTrie {
        var words = entries.map { (word: $0.key, frequency: $0.value) }
        precondition(Set(words.map(\.word)).count == words.count,
                     "a vocabulary names a word twice; the later frequency would silently win")
        if let corpusTotal {
            let remainder = corpusTotal - words.reduce(0) {
                $0 + max($1.frequency, AutocompleteTrie.unknownFrequencyFloor)
            }
            precondition(remainder > 0, "the vocabulary outweighs the corpus total it is padded to")
            words.append((word: restOfDictionary, frequency: remainder))
        }
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader())
        trie.build(fromEntries: words)
        return trie
    }

    /// The fixture trie for `resourceName` (`latin-gb`, `latin-us`, `shavian-gb`,
    /// `shavian-us`): a handful of words with the plural, possessive and
    /// `--like` records mounted, built by `make` from `Tests/Fixtures`.
    static func fixture(_ resourceName: String) throws -> AutocompleteTrie {
        try load(resourceName, from: RepositoryResourceLoader.testFixtures)
    }

    static func shipped(_ resourceName: String) throws -> AutocompleteTrie {
        try load(resourceName, from: RepositoryResourceLoader.shippedResources)
    }

    private static func load(_ resourceName: String, from directory: URL) throws -> AutocompleteTrie {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader(directory: directory))
        let selection = try TrieSelection(resourceName: resourceName)
        try trie.build(from: selection.script, dialect: selection.dialect)
        return trie
    }
}
