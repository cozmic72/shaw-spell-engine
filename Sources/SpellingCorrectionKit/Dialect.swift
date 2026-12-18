//
//  Dialect.swift
//  Shaw Keys Core
//
//  The optional-dialect hierarchy the merged trie is tagged and pruned by.
//

import Foundation

/// A dialect tag on a merged-trie arrival (or baked completion), matching the
/// build tool's tags byte-for-byte.
///
/// The trie is a HIERARCHY, mirroring ReadLex: a `universal` base (RRP, which serves
/// every dialect) plus sparse per-dialect exceptions. `universal` is its OWN explicit
/// tag, never an implicit "GB is the default", so adding a dialect is a case here plus
/// its data upstream — the prune predicate (`serves(_:)`, keep iff `universal` or the
/// active dialect) needs no new branch.
///
/// ⚠️ Raw values MUST match `DIALECT_*` in tools/build_trie.py.
public enum Dialect: UInt8 {
    /// Serves every dialect (the RRP base). Its own explicit tag.
    case universal = 0
    case gb = 1
    case us = 2
}

/// Which merged trie a dictionary name loads, and the dialect it prunes to.
///
/// The name is `{script}-{dialect}` ("shavian-gb", "latin-us"): the identity that
/// keys reload across the providers and names the bigram table. Fail-fast: an
/// unrecognised name is a wiring bug, not a fallback.
public enum TrieSelection: Equatable {
    case shavian(Dialect)
    case latin(Dialect)

    /// The merged trie resource basename to load (`{script}-trie.bin`).
    public var script: String {
        switch self {
        case .shavian: return "shavian"
        case .latin: return "latin"
        }
    }

    public var dialect: Dialect {
        switch self {
        case .shavian(let dialect), .latin(let dialect): return dialect
        }
    }

    public init(resourceName: String) throws {
        switch resourceName {
        case "shavian-gb": self = .shavian(.gb)
        case "shavian-us": self = .shavian(.us)
        case "latin-gb": self = .latin(.gb)
        case "latin-us": self = .latin(.us)
        default: throw AutocompleteError.dictionaryNotFound(name: resourceName)
        }
    }
}
