//
//  TriePruneEquivalenceTests.swift
//  SpellingCorrectionKitTests
//
//  The loader prunes the dialect-tagged .bin to one dialect as it reads it.
//  These hold it to the result of the plain two-pass algorithm — read every
//  tagged datum, then collapse — kept here as the oracle.
//

import Testing
import Foundation
@testable import SpellingCorrectionKit

struct TriePruneEquivalenceTests {

    struct Source: CustomTestStringConvertible {
        let script: String
        let directory: URL
        let dialect: Dialect

        var testDescription: String { "\(directory.lastPathComponent)/\(script)-trie.bin → \(dialect)" }
    }

    static let sources: [Source] = [
        RepositoryResourceLoader.shippedResources,
        RepositoryResourceLoader.testFixtures,
    ].flatMap { directory in
        ["shavian", "latin"].flatMap { script in
            [Dialect.universal, .gb, .us].map { Source(script: script, directory: directory, dialect: $0) }
        }
    }

    @Test(arguments: sources)
    func theLoadedTrieIsTheTwoPassPrune(of source: Source) throws {
        let trie = AutocompleteTrie(resources: RepositoryResourceLoader(directory: source.directory))
        try trie.build(from: source.script, dialect: source.dialect)
        let url = source.directory.appendingPathComponent("\(source.script)-trie.bin")
        let oracle = try TwoPassPrune(contentsOf: url, dialect: source.dialect)

        #expect(trie.graftRootIndices == oracle.graftRoots)
        #expect(trie.mountedSuffixNodes == oracle.mountedSuffixNodes)
        try #require(trie.nodes.count == oracle.nodes.count)
        let firstMismatch = trie.nodes.indices.first { index in
            NodeSnapshot(UInt32(index), of: trie) != oracle.nodes[index]
        }
        #expect(firstMismatch == nil, "node \(firstMismatch ?? 0) differs")
        #expect(trie.mountLogPrices.count == oracle.mountLogPrices.count)
        let mispriced = oracle.mountLogPrices.first { trie.mountLogPrices[$0.mount] != $0.logPrice }
        #expect(mispriced == nil, "mount \(String(describing: mispriced?.mount)) is priced differently")
    }

    struct NodeSnapshot: Equatable {
        var char: Character?
        var parent: UInt32 = 0
        var children: [UInt32] = []
        var suggestions: [UInt32] = []
        var isWord = false
        var frequency = 0

        init() {}

        init(_ index: UInt32, of trie: AutocompleteTrie) {
            let node = trie.nodes[Int(index)]
            char = node.char
            parent = node.parent
            children = Array(trie.children(of: index))
            suggestions = Array(trie.bakedCompletions(of: index))
            isWord = node.isWord
            frequency = Int(node.frequency)
        }
    }

    /// Reads every node with its dialect-tagged suggestions and arrivals
    /// first, then collapses them onto `dialect`.
    struct TwoPassPrune {
        private(set) var nodes: [NodeSnapshot] = []
        private(set) var graftRoots: Set<UInt32> = []
        private(set) var mountedSuffixNodes: Set<UInt32> = []
        private(set) var mountLogPrices: [(mount: AutocompleteTrie.Mount, logPrice: Int32)] = []

        private struct Arrival {
            let parent: UInt32
            let child: UInt32
            let isWordMask: UInt8
            let frequencies: [(dialect: Dialect, frequency: Int)]
        }

        struct Malformed: Error {}

        init(contentsOf url: URL, dialect: Dialect) throws {
            let data = try Data(contentsOf: url)
            var offset = 0
            func read<Value>(_: Value.Type) throws -> Value {
                guard offset + MemoryLayout<Value>.size <= data.count else { throw Malformed() }
                defer { offset += MemoryLayout<Value>.size }
                return data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: Value.self) }
            }

            guard try read(UInt32.self) == AutocompleteTrie.trieFormatMagic else { throw Malformed() }
            let nodeCount = try read(UInt32.self)
            let rootCount = try read(UInt32.self)
            for _ in 0..<rootCount {
                let nodeIndex = try read(UInt32.self)
                let kind = try read(UInt8.self)
                offset += AutocompleteTrie.rootTableEntryBytes - 5
                if kind == AutocompleteTrie.RootKind.graft.rawValue { graftRoots.insert(nodeIndex) }
            }

            var taggedSuggestions: [[(nodeIndex: UInt32, mask: UInt8)]] = []
            var arrivals: [Arrival] = []
            for nodeIndex in 0..<nodeCount {
                var node = NodeSnapshot()
                let charLength = Int(try read(UInt8.self))
                if charLength > 0 {
                    node.char = String(data: data.subdata(in: offset..<(offset + charLength)), encoding: .utf8)?.first
                    offset += charLength
                }
                offset += (4 - ((1 + charLength) % 4)) % 4
                node.parent = try read(UInt32.self)
                for _ in 0..<(try read(UInt32.self)) {
                    let child = try read(UInt32.self)
                    let isWordMask = try read(UInt8.self)
                    let entryCount = Int(try read(UInt8.self))
                    offset += 2
                    var frequencies: [(dialect: Dialect, frequency: Int)] = []
                    for _ in 0..<entryCount {
                        let tag = try read(UInt8.self)
                        offset += 3
                        let frequency = try read(UInt32.self)
                        guard let tagged = Dialect(rawValue: tag) else { throw Malformed() }
                        frequencies.append((tagged, Int(frequency)))
                    }
                    node.children.append(child)
                    arrivals.append(Arrival(parent: nodeIndex, child: child,
                                            isWordMask: isWordMask, frequencies: frequencies))
                }
                let suggestionCount = Int(try read(UInt32.self))
                var indices: [UInt32] = []
                for _ in 0..<suggestionCount { indices.append(try read(UInt32.self)) }
                var suggestions: [(nodeIndex: UInt32, mask: UInt8)] = []
                for index in indices { suggestions.append((index, try read(UInt8.self))) }
                offset += (4 - (suggestionCount % 4)) % 4
                taggedSuggestions.append(suggestions)
                nodes.append(node)
            }
            guard offset == data.count else { throw Malformed() }

            var frontier = Array(graftRoots)
            while let index = frontier.popLast() {
                guard mountedSuffixNodes.insert(index).inserted else { continue }
                frontier.append(contentsOf: nodes[Int(index)].children)
            }

            func serves(_ mask: UInt8) -> Bool {
                mask & (1 << Dialect.universal.rawValue) != 0 || mask & (1 << dialect.rawValue) != 0
            }
            func resident(_ frequencies: [(dialect: Dialect, frequency: Int)]) -> Int? {
                (frequencies.first { $0.dialect == dialect } ?? frequencies.first { $0.dialect == .universal })?.frequency
            }
            for arrival in arrivals where graftRoots.contains(arrival.child) {
                guard !arrival.frequencies.isEmpty else { throw Malformed() }
                if let stored = resident(arrival.frequencies) {
                    mountLogPrices.append((AutocompleteTrie.Mount(stem: arrival.parent, graftRoot: arrival.child),
                                           Int32(bitPattern: UInt32(stored))))
                }
            }
            for arrival in arrivals where serves(arrival.isWordMask) {
                nodes[Int(arrival.child)].isWord = true
                guard !mountedSuffixNodes.contains(arrival.child) else { continue }
                guard let frequency = resident(arrival.frequencies) else { throw Malformed() }
                nodes[Int(arrival.child)].frequency = frequency
            }
            for index in nodes.indices {
                nodes[index].suggestions = taggedSuggestions[index].filter { serves($0.mask) }.map(\.nodeIndex)
            }
        }
    }
}
