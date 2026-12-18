//
//  TrieAlphabetTests.swift
//  SpellingCorrectionKitTests
//
//  A node holds one byte for its edge, so a .bin spelling an edge the byte
//  cannot name must refuse to load rather than load as something else.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct TrieAlphabetTests {

    @Test func aTrieWhoseEdgesAllHaveCodesLoads() throws {
        let trie = try load(rootWithOneChildSpelling: "a")
        #expect(trie.nodes.count == 2)
        #expect(trie.nodes[1].char == "a")
    }

    @Test(arguments: [
        "\u{E000}",     // private use: in no dictionary's alphabet
        "e\u{0301}",    // two code points, canonically é: one edge is one code point
        "\u{212B}",     // ANGSTROM SIGN, canonically Å, which has a code
        "",             // nothing: only the root spells nothing
    ])
    func anEdgeWithNoCodeRefusesToLoad(spelling: String) {
        #expect(throws: AutocompleteError.self) {
            try load(rootWithOneChildSpelling: spelling)
        }
    }

    /// The library does not print, so the error is the only place the
    /// reason can reach whoever has to regenerate the file, and hosts log
    /// `localizedDescription`.
    @Test func theRefusalNamesTheCharacterWithNoCode() {
        #expect {
            try load(rootWithOneChildSpelling: "\u{E000}")
        } throws: { error in
            guard case AutocompleteError.malformedTrie = error else { return false }
            return error.localizedDescription.contains("U+E000")
        }
    }

    /// A two-node .bin in the layout `tools/build_trie.py` writes: no roots
    /// in the root table, the root with one arrival that completes no word,
    /// and no baked completions.
    private func load(rootWithOneChildSpelling spelling: String) throws -> AutocompleteTrie {
        var bytes = Data()
        func append<Value: FixedWidthInteger>(_ value: Value) {
            withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
        }
        func appendNode(spelling: String, childCount: UInt32) {
            let utf8 = Array(spelling.utf8)
            append(UInt8(utf8.count))
            bytes.append(contentsOf: utf8)
            bytes.append(contentsOf: [UInt8](repeating: 0, count: (4 - (1 + utf8.count) % 4) % 4))
            append(UInt32(0))       // parent
            append(childCount)
        }
        append(AutocompleteTrie.trieFormatMagic)
        append(UInt32(2))           // nodes
        append(UInt32(0))           // root table entries
        appendNode(spelling: "", childCount: 1)
        append(UInt32(1))           // arrival: child
        append(UInt8(0))            // completes a word in no dialect
        append(UInt8(0))            // entries
        append(UInt16(0))           // padding
        append(UInt32(0))           // baked completions
        appendNode(spelling: spelling, childCount: 0)
        append(UInt32(0))           // baked completions

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TrieAlphabetTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try bytes.write(to: directory.appendingPathComponent("probe-trie.bin"))

        let trie = AutocompleteTrie(resources: RepositoryResourceLoader(directory: directory))
        try trie.build(from: "probe", dialect: .universal)
        return trie
    }
}
