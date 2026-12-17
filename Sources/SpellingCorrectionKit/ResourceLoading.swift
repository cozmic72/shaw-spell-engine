//
//  ResourceLoading.swift
//  Shaw Keys Core
//
//  How the correction engine gets at its data files, without knowing where
//  they live.
//

import Foundation

/// Supplies the engine's data files — tries, dictionaries, bigram tables.
///
/// THE ONE THING THE ENGINE CANNOT WORK OUT FOR ITSELF. Everything else it
/// needs arrives as a parameter: rules, adjacency maps, dialect, weights. Where
/// a file sits is a property of the host, and an engine that reaches for
/// `Bundle.main` has assumed it is inside an app.
///
/// `BundleResourceLoader` is that assumption, made explicit and confined to one
/// type. A host that keeps its data somewhere else — a command-line tool, a
/// test fixture, a server — implements this instead of patching the engine.
public protocol ResourceLoading {
    /// The URL of `name.ext`, or nil when the host does not have it.
    ///
    /// Returning nil rather than throwing keeps the decision with the caller:
    /// the trie treats a missing dictionary as fatal, while an optional sidecar
    /// may not be.
    func url(forResource name: String, withExtension ext: String) -> URL?
}
