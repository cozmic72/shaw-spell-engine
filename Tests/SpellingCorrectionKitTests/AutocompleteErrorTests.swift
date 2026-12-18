//
//  AutocompleteErrorTests.swift
//  SpellingCorrectionKitTests
//
//  The library prints nothing, so a failed load says what went wrong only
//  through the error, and hosts log its `localizedDescription`.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct AutocompleteErrorTests {

    @Test func aMissingTrieFileIsNamed() {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutocompleteErrorTests-\(UUID().uuidString)")
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader(directory: directory))
        #expect {
            try trie.build(from: "latin", dialect: .gb)
        } throws: { error in
            error.localizedDescription.contains("latin-trie.bin")
        }
    }

    @Test func aResourceNameThatNamesNoTrieIsNamed() {
        #expect {
            try TrieSelection(resourceName: "klingon-gb")
        } throws: { error in
            error.localizedDescription.contains("klingon-gb")
        }
    }
}
