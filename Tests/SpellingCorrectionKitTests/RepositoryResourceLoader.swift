//
//  RepositoryResourceLoader.swift
//  SpellingCorrectionKitTests
//
//  How the package's tests reach data files without a bundle.
//

import Foundation
@testable import SpellingCorrectionKit

/// Finds data files in the repository by walking up from this source file.
///
/// `BundleResourceLoader` cannot come with the tests: it is the Apple half of
/// the seam (`Bundle(for:)`, `Bundle.main`), and the package exists precisely
/// to build where those do not. `#filePath` needs no bundle, so `swift test`
/// finds the files anywhere the repository is checked out. Same approach as the
/// package's `PortabilityTests` and as shave's daemon tests use for their
/// fixtures.
///
/// Returning nil for a missing file is the protocol's contract, not a fallback:
/// the trie treats a missing dictionary as fatal and says so, which is a better
/// failure than a test that silently asserts nothing.
struct RepositoryResourceLoader: ResourceLoading {

    private static let packageRoot: URL = {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // SpellingCorrectionKitTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // SpellingCorrectionKit
    }()

    /// The full dictionaries and tries, which `make tries` builds from the
    /// pinned `external/shaw-spell-data`.
    static let shippedResources = packageRoot.appendingPathComponent("Resources")

    /// Small dictionaries and affix records, and the tries `make` builds from
    /// them with `tools/build_trie.py --data-dir`.
    static let testFixtures = packageRoot.appendingPathComponent("Tests/Fixtures")

    let directory: URL

    init(directory: URL = Self.shippedResources) {
        self.directory = directory
    }

    func url(forResource name: String, withExtension ext: String) -> URL? {
        let candidate = directory
            .appendingPathComponent(name)
            .appendingPathExtension(ext)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }
}
