//
//  AutocompleteTrie.swift
//  Shaw Keys Extension
//
//  Trie-based autocomplete engine with frequency-based backpropagation
//

import Foundation

/// Autocomplete engine using a Trie data structure
public final class AutocompleteTrie {
    /// Where the trie's data files come from. Injected, with NO default: the
    /// engine has no way to guess, and a default would have to name `Bundle` —
    /// the one API that does not travel off Apple platforms.
    private let resources: ResourceLoading

    public init(resources: ResourceLoading) {
        self.resources = resources
    }

    // MARK: - Constants

    /// `"SHWT"` little-endian. Must match `tools/build_trie.py`.
    static let trieFormatMagic: UInt32 = 0x54574853

    /// One root-table entry: node index (UInt32) plus a kind byte padded to
    /// alignment. Must match `ROOT_TABLE_ENTRY_BYTES` in `tools/build_trie.py`.
    static let rootTableEntryBytes = 8

    /// What a root in the header's root table is: the script's one address
    /// terminator, or a mount point for a shared suffix subtrie. Raw values
    /// MUST match `ROOT_KIND_*` in `tools/build_trie.py`.
    enum RootKind: UInt8 {
        case valid = 0
        case graft = 1
    }

    /// Maximum number of completions to return for a non-empty prefix. The
    /// suggestion bar's first slot is the user's own typed word, so only 2 slots
    /// are filled from baked completions. MUST match MAX_SUGGESTIONS in
    /// tools/build_trie.py (the baked per-node cap).
    private static let maxSuggestions = 2

    /// Maximum completions for the ROOT node (empty prefix). The empty-prefix
    /// case has no typed word occupying slot 1, so all 3 slots are fillable —
    /// the root stays 3 while per-word nodes drop to 2. MUST match
    /// MAX_ROOT_SUGGESTIONS in tools/build_trie.py.
    private static let maxRootSuggestions = 3

    /// Length penalty decay factor (0.9 = 10% penalty per character)
    /// This makes shorter words rank higher than longer words with same frequency
    /// Example: "the" (freq 1000) scores better than "therapeutic" (freq 1000)
    private static let lengthPenaltyFactor: Double = 0.9

    /// Field separator in dictionary file
    private static let fieldSeparator = "\t"

    /// Expected number of fields per line in dictionary file
    private static let expectedFieldCount = 3


    // MARK: - Properties

    /// Flat array storing all Trie nodes (index-based graph)
    /// Readable module-wide so the spelling-correction walk extension can traverse it.
    private(set) var nodes: [TrieNode] = []

    /// Every node's child indices, each node's run contiguous: one buffer
    /// rather than a small heap array per node.
    private(set) var childPool: [UInt32] = []

    /// Every node's baked completions, each node's run contiguous.
    private(set) var completionPool: [UInt32] = []

    /// The indices of `nodeIndex`'s children.
    func children(of nodeIndex: UInt32) -> ArraySlice<UInt32> {
        let node = nodes[Int(nodeIndex)]
        let start = Int(node.childStart)
        return childPool[start..<(start + Int(node.childCount))]
    }

    /// The node indices of the top words in `nodeIndex`'s subtree, best first.
    func bakedCompletions(of nodeIndex: UInt32) -> ArraySlice<UInt32> {
        let node = nodes[Int(nodeIndex)]
        let start = Int(node.completionStart)
        return completionPool[start..<(start + Int(node.completionCount))]
    }

    /// Root node is always at index 0
    let rootIndex: UInt32 = 0

    /// Where the shared suffix subtries are mounted, from the .bin's root
    /// table. Empty for a trie built from entries, which mounts nothing.
    ///
    /// A graft root is where the single-parent chain stops being an identity:
    /// many stems mount the same subtrie, so a node at or below one spells its
    /// ending and nothing more, and what it spells IN A GIVEN WORD is known
    /// only to the descent that arrived.
    private(set) var graftRootIndices: Set<UInt32> = []

    /// Every node a mounted suffix subtrie owns — the graft roots and what
    /// hangs below them.
    ///
    /// These are the nodes shared by many stems, so nothing stem-specific may
    /// be read off one: an arrival here completes a COMPOSED surface, whose
    /// frequency belongs to the mount it was reached through.
    private(set) var mountedSuffixNodes: Set<UInt32> = []

    /// One edge from a lexical node into a graft root.
    struct Mount: Hashable {
        let stem: UInt32
        let graftRoot: UInt32

        fileprivate var key: UInt64 { UInt64(stem) << 32 | UInt64(graftRoot) }
    }

    /// Mount prices as sorted parallel arrays, searched by bisection: 12 bytes
    /// a mount against a hash table's ~20 at its load factor, for some 60,000
    /// mounts in a keyboard extension's memory.
    struct MountLogPrices {
        private let keys: [UInt64]
        private let logPrices: [Int32]

        init(_ priced: [(mount: Mount, logPrice: Int32)] = []) {
            let sorted = priced.sorted { $0.mount.key < $1.mount.key }
            keys = sorted.map { $0.mount.key }
            logPrices = sorted.map { $0.logPrice }
        }

        var count: Int { keys.count }

        subscript(mount: Mount) -> Int32? {
            let key = mount.key
            var low = 0
            var high = keys.count
            while low < high {
                let middle = (low + high) / 2
                if keys[middle] < key { low = middle + 1 } else { high = middle }
            }
            return low < keys.count && keys[low] == key ? logPrices[low] : nil
        }
    }

    /// The price of each mount the active dialect may take: the log of the
    /// estimated frequency of the surface it composes, in units of
    /// `mountLogPriceScale` — computed by the build from the licensing readings
    /// and the affix weights (`mount_price_by_dialect` in tools/build_trie.py).
    /// A mount absent here does not exist for this dialect.
    ///
    /// Keyed by the mount rather than read off the node it leaves from: that
    /// node need not be the stem (`acidities` mounts off `acidit`), and need
    /// not even be a word.
    private(set) var mountLogPrices = MountLogPrices()

    /// A mount's stored log price is in thousandths of a nat. MUST match
    /// `MOUNT_LOG_PRICE_SCALE` in tools/build_trie.py.
    static let mountLogPriceScale: Double = 1000

    /// The price in nats of a mount this dialect may take, or nil for one it
    /// may not.
    func logPrice(of mount: Mount) -> Double? {
        mountLogPrices[mount].map { Double($0) / Self.mountLogPriceScale }
    }

    /// The log frequency a stored (not composed) word is ranked by.
    func logFrequency(ofStoredWordAt nodeIndex: UInt32) -> Double {
        Self.logFrequency(Int(nodes[Int(nodeIndex)].frequency))
    }

    private(set) var isBuilt = false

    /// Corpus total behind `totalWordFrequency` (the normalizer for compound
    /// scores), computed by `finishBuilding()` so that `lookUp(_:)` stays
    /// a pure read of an immutable trie. nil until the build completes.
    private(set) var cachedTotalWordFrequency: Int?

    /// Marks the trie built and derives whatever must be computed once over the
    /// finished node array. Every build path ends here, so a new one cannot
    /// forget to populate the derived state.
    func finishBuilding() {
        var total = 0
        for node in nodes where node.isWord {
            total += max(Int(node.frequency), Self.unknownFrequencyFloor)
        }
        cachedTotalWordFrequency = total
        isBuilt = true
    }

    // MARK: - Helper Methods

    /// Create a new node and return its index
    private func createNode(code: UInt8 = TrieAlphabet.noCharacter, parent: UInt32 = 0) -> UInt32 {
        let index = UInt32(nodes.count)
        var node = TrieNode()
        node.code = code
        node.parent = parent
        nodes.append(node)
        return index
    }

    // MARK: - Building

    /// Build a trie from a vocabulary the caller supplies, without any files.
    ///
    /// The entry point for a host that holds its own word list. `build(from:
    /// dialect:)` reads a pre-built `.bin` that this package deliberately does
    /// not ship — the data lives with shaw-spell — so a caller with a
    /// vocabulary in hand, from its own corpus, a database, or a fixture, needs
    /// a way in that does not go through a file at all. This is that way.
    ///
    /// Frequencies are the ranking currency and mean whatever the caller's
    /// corpus counts: only their ORDER matters, so raw counts, smoothed counts
    /// or per-million rates all work as long as one scale is used throughout.
    ///
    /// Replaces any vocabulary already built into this trie's nodes; it does not
    /// merge. Duplicate words in `entries` keep the LAST frequency given, which
    /// makes a caller's own overrides win without needing to deduplicate first.
    ///
    /// One node per Unicode scalar, as in the .bin. Traps on a scalar
    /// `TrieAlphabet` has no code for, or a frequency outside `UInt32`.
    ///
    /// - Parameter entries: word and its frequency. Order is irrelevant.
    public func build(fromEntries entries: [(word: String, frequency: Int)]) {
        nodes.removeAll(keepingCapacity: true)
        graftRootIndices.removeAll()
        mountedSuffixNodes.removeAll()
        mountLogPrices = MountLogPrices()
        _ = createNode()
        add(entries)
        finishBuilding()
    }

    /// Insert `entries` into the node graph, then bake every node's
    /// completions afresh.
    ///
    /// A node gains children as words arrive, so while inserting each node
    /// keeps its own list, packed into `childPool` once the batch is in.
    private func add(_ entries: [(word: String, frequency: Int)]) {
        var childLists = nodes.indices.map { Array(children(of: UInt32($0))) }
        for entry in entries {
            insert(word: entry.word, frequency: entry.frequency, into: &childLists)
        }
        childPool.removeAll(keepingCapacity: true)
        for (index, list) in childLists.enumerated() {
            nodes[index].childStart = UInt32(childPool.count)
            nodes[index].childCount = UInt16(list.count)
            childPool.append(contentsOf: list)
        }

        // Once, after the whole vocabulary is in. Backpropagation walks the
        // entire tree, so doing it per word would make building a list of n
        // words cost n full walks for one correct answer.
        completionPool.removeAll(keepingCapacity: true)
        backpropagate(nodeIndex: rootIndex)
    }

    /// Add one word to the node graph, creating the path it needs.
    ///
    /// Every non-root node has one arrival, so the word datum the .bin keeps on
    /// that edge resolves onto the destination node here, as `build(from:dialect:)`
    /// resolves it during a load.
    private func insert(word: String, frequency: Int, into childLists: inout [[UInt32]]) {
        var currentIndex = rootIndex
        for scalar in word.unicodeScalars {
            guard let code = TrieAlphabet.code(of: scalar) else {
                preconditionFailure("\(word) spells \(TrieAlphabet.scalarNames(of: String(scalar))), which no trie can hold")
            }
            if let existingChild = childLists[Int(currentIndex)].first(where: { nodes[Int($0)].code == code }) {
                currentIndex = existingChild
            } else {
                let newChildIndex = createNode(code: code, parent: currentIndex)
                childLists.append([])
                childLists[Int(currentIndex)].append(newChildIndex)
                currentIndex = newChildIndex
            }
        }
        nodes[Int(currentIndex)].isWord = true
        nodes[Int(currentIndex)].frequency = UInt32(frequency)
    }

    /// Mirror of the build tool's backpropagation: store each node's top
    /// suggestions (the NODE indices words are completed at in its subtree,
    /// itself included), scored by frequency × lengthPenaltyFactor^depth so
    /// shorter words rank higher at equal frequency.
    ///
    /// Walks the whole subtree, so callers building a vocabulary run it ONCE
    /// after the last word rather than per insert.
    @discardableResult
    private func backpropagate(nodeIndex: UInt32, depth: Int = 0) -> [(wordIndex: UInt32, score: Double)] {
        let node = nodes[Int(nodeIndex)]

        // Deduplicate, keeping the highest score per word node.
        var wordScores: [UInt32: Double] = [:]

        if node.isWord {
            wordScores[nodeIndex] = Double(node.frequency) * pow(Self.lengthPenaltyFactor, Double(depth))
        }

        for childIndex in children(of: nodeIndex) {
            for (wordIndex, score) in backpropagate(nodeIndex: childIndex, depth: depth + 1) {
                wordScores[wordIndex] = max(wordScores[wordIndex] ?? 0, score)
            }
        }

        let allWords = wordScores.map { (wordIndex: $0.key, score: $0.value) }
            .sorted { $0.score > $1.score }

        let limit = nodeIndex == rootIndex ? Self.maxRootSuggestions : Self.maxSuggestions
        nodes[Int(nodeIndex)].completionStart = UInt32(completionPool.count)
        nodes[Int(nodeIndex)].completionCount = UInt8(min(limit, allWords.count))
        completionPool.append(contentsOf: allWords.prefix(limit).map { $0.wordIndex })

        return allWords
    }

    /// Load a pre-built, dialect-tagged Trie from its serialized binary and
    /// PRUNE it to the selected dialect. File: {script}-trie.bin (built by
    /// tools/build_trie.py) — one merged trie per script ("shavian" or "latin").
    ///
    /// The on-disk trie is a hierarchy: a universal base plus sparse per-dialect
    /// spelling and frequency overrides tagged on arriving edges and baked
    /// completions. Pruning resolves each arrival to the active dialect's
    /// frequency (its dialect-specific override if present, else the universal
    /// base — the RRP-covers-all rule) or drops it, and keeps each baked
    /// completion iff it served the active dialect's top-K. After this the
    /// resident trie is a NORMAL single-dialect trie — `isWord`, `frequency`,
    /// and `suggestions` carry exactly the selected dialect's data — so every
    /// query and correction runs with no per-node dialect check on the hot path.
    ///
    /// A GB↔US switch reloads through this method with the other dialect (the
    /// no-reload bit-flip switch is a later seam); since the prune happens once
    /// at load, a switch is a reload-with-a-different-prune.
    ///
    /// - Parameters:
    ///   - script: Script resource identifier — "shavian" or "latin".
    ///   - dialect: The dialect to prune to.
    public func build(from script: String, dialect: Dialect) throws {
        let startTime = Date()

        print("⏱️ Loading pre-built Trie for \(script) (dialect \(dialect))... [Trie instance: \(Unmanaged.passUnretained(self).toOpaque())]")

        // Mapped, the file's pages stay clean, so they are not counted against
        // the extension's memory limit the way a heap copy would be.
        let trieURL = try findResource(name: "\(script)-trie", extension: "bin")
        let trieData = try Data(contentsOf: trieURL, options: .mappedIfSafe)
        try trieData.withUnsafeBytes { bytes in
            var reader = TrieFileReader(bytes: bytes)
            try read(&reader, prunedTo: dialect, script: script)
        }

        finishBuilding()

        let totalTime = Date().timeIntervalSince(startTime)
        print("✅ Loaded \(nodes.count) nodes in \(String(format: "%.2f", totalTime))s")
        print("✅ Pre-built Trie ready! (pruned to \(dialect), words reconstructed lazily from paths)")
    }

    /// Parse the .bin, collapsing each node's dialect-tagged data onto its
    /// plain `isWord` / `frequency` / `suggestions` as it is read, keeping only
    /// what `dialect` sees.
    ///
    /// The format is versionless, so the exact-consumption guard at the end is
    /// what catches a layout drift; keep every field accounted for, skipped
    /// ones included.
    ///
    /// Each arrival that `dialect` calls a word marks its destination node,
    /// carrying that arrival's resident frequency. The root has no arrival,
    /// which is why it can never be a word.
    ///
    /// A node inside a mounted suffix subtrie is reached through many stems,
    /// so its arrival says only "an ending terminated here", true of every stem
    /// that mounts it and specific to none. What the composed surface scores by
    /// is the MOUNT's price, kept in `mountLogPrices` and carried by the walk
    /// that crossed it — see `Landing.graftLogFrequency`. Which nodes those are
    /// is known only once every node's children are, so their frequencies are
    /// settled after the read.
    private func read(_ reader: inout TrieFileReader, prunedTo dialect: Dialect, script: String) throws {
        guard try reader.read(UInt32.self) == Self.trieFormatMagic else {
            print("❌ \(script)-trie.bin is not a trie file — regenerate with `make tries`")
            throw AutocompleteError.dictionaryNotFound
        }
        let nodeCount = try reader.read(UInt32.self)
        graftRootIndices = try Self.readGraftRoots(&reader, script: script)

        // Allocated up front: an arrival may mark a node read later.
        nodes = Array(repeating: TrieNode(), count: Int(nodeCount))
        childPool = []
        completionPool = []
        var pricedMounts: [(mount: Mount, logPrice: Int32)] = []
        var wordsWithoutResidentFrequency: [UInt32] = []
        for nodeIndex in 0..<nodeCount {
            let code = try reader.readCharacterCode()
            guard (code == TrieAlphabet.noCharacter) == (nodeIndex == rootIndex) else {
                print("❌ Trie .bin node \(nodeIndex) spells \(code == TrieAlphabet.noCharacter ? "nothing" : "an edge"), but only the root spells nothing")
                throw AutocompleteError.dictionaryNotFound
            }
            nodes[Int(nodeIndex)].code = code
            nodes[Int(nodeIndex)].parent = try reader.read(UInt32.self)

            let childCount = try reader.read(UInt32.self)
            guard let storedChildCount = UInt16(exactly: childCount) else {
                print("❌ Trie .bin node \(nodeIndex) has \(childCount) children, more than a node can hold")
                throw AutocompleteError.dictionaryNotFound
            }
            nodes[Int(nodeIndex)].childStart = UInt32(childPool.count)
            nodes[Int(nodeIndex)].childCount = storedChildCount
            for _ in 0..<childCount {
                let arrival = try Self.readArrival(&reader, prunedTo: dialect)
                guard arrival.child < nodeCount else {
                    print("❌ Trie .bin node \(nodeIndex) has a child \(arrival.child) beyond its \(nodeCount) nodes")
                    throw AutocompleteError.dictionaryNotFound
                }
                childPool.append(arrival.child)

                if graftRootIndices.contains(arrival.child) {
                    // The producer prices every mount in some dialect, so one with no
                    // entry at all was written by a builder that predates mount prices.
                    guard arrival.hasEntries else {
                        print("❌ Trie .bin mounts node \(arrival.child) from \(nodeIndex) with no price — regenerate with `make tries`")
                        throw AutocompleteError.dictionaryNotFound
                    }
                    // A mount's entries hold a signed log price in the frequency slot.
                    if let stored = arrival.residentEntry {
                        pricedMounts.append((Mount(stem: nodeIndex, graftRoot: arrival.child),
                                             Int32(bitPattern: stored)))
                    }
                }

                if arrival.completesWord {
                    nodes[Int(arrival.child)].isWord = true
                    if let stored = arrival.residentEntry {
                        nodes[Int(arrival.child)].frequency = stored
                    } else {
                        wordsWithoutResidentFrequency.append(arrival.child)
                    }
                }
            }

            nodes[Int(nodeIndex)].completionStart = UInt32(completionPool.count)
            nodes[Int(nodeIndex)].completionCount = try Self.readSuggestions(&reader, prunedTo: dialect,
                                                                             into: &completionPool)
        }

        guard reader.isAtEnd else {
            print("❌ Trie .bin format mismatch: consumed \(reader.offset) of \(reader.bytes.count) bytes after \(nodeCount) nodes")
            throw AutocompleteError.dictionaryNotFound
        }
        // Grown by doubling as they were read, the pools can hold nearly their
        // own size again in spare capacity; a copy holds only what was read.
        childPool = Self.copiedToSize(childPool)
        completionPool = Self.copiedToSize(completionPool)

        mountedSuffixNodes = nodesReachable(from: graftRootIndices)
        mountLogPrices = MountLogPrices(pricedMounts)
        // Undo what their arrivals wrote: a composed surface scores by its mount.
        for index in mountedSuffixNodes {
            nodes[Int(index)].frequency = 0
        }
        // Everywhere but a composed surface the producer writes a frequency for
        // every dialect it calls a word, so a missing one is a corrupt artifact
        // rather than a case to skip past.
        if let unpriced = wordsWithoutResidentFrequency.first(where: { !mountedSuffixNodes.contains($0) }) {
            print("❌ Trie .bin marks a \(dialect) word with no \(dialect) frequency at node \(unpriced)")
            throw AutocompleteError.dictionaryNotFound
        }
    }

    private static func copiedToSize(_ pool: [UInt32]) -> [UInt32] {
        var copy: [UInt32] = []
        copy.reserveCapacity(pool.count)
        copy.append(contentsOf: pool)
        return copy
    }

    private static func readGraftRoots(_ reader: inout TrieFileReader, script: String) throws -> Set<UInt32> {
        var graftRoots: Set<UInt32> = []
        for _ in 0..<(try reader.read(UInt32.self)) {
            let entry = try reader.take(Self.rootTableEntryBytes)
            let nodeIndex = entry.loadUnaligned(as: UInt32.self)
            let kind = entry[MemoryLayout<UInt32>.size]
            guard let rootKind = RootKind(rawValue: kind) else {
                print("❌ \(script)-trie.bin root \(nodeIndex) has unknown kind \(kind) — regenerate with `make tries`")
                throw AutocompleteError.dictionaryNotFound
            }
            if rootKind == .graft { graftRoots.insert(nodeIndex) }
        }
        return graftRoots
    }

    /// One parent→child arrival, resolved to the dialect being loaded.
    ///
    /// Why the word datum rides the edge rather than the node is stated once,
    /// with the format, in tools/build_trie.py — "Where the word datum lives".
    private struct Arrival {
        let child: UInt32
        /// Read from the stored mask, never inferred from having a frequency:
        /// a word may have frequency zero.
        let completesWord: Bool
        /// The dialect's own entry if stored, else the universal base (RRP
        /// covers all); nil when neither is.
        let residentEntry: UInt32?
        let hasEntries: Bool
    }

    private static func readArrival(_ reader: inout TrieFileReader, prunedTo dialect: Dialect) throws -> Arrival {
        let child = try reader.read(UInt32.self)
        let isWordMask = try reader.read(UInt8.self)
        let entryCount = try reader.read(UInt8.self)
        try reader.skip(2)
        var dialectEntry: UInt32?
        var universalEntry: UInt32?
        for _ in 0..<entryCount {
            let tagByte = try reader.read(UInt8.self)
            try reader.skip(3)
            let entry = try reader.read(UInt32.self)
            guard let tag = Dialect(rawValue: tagByte) else {
                print("❌ Trie .bin references unknown dialect tag \(tagByte)")
                throw AutocompleteError.dictionaryNotFound
            }
            if tag == dialect { dialectEntry = dialectEntry ?? entry }
            if tag == .universal { universalEntry = universalEntry ?? entry }
        }
        return Arrival(child: child,
                       completesWord: mask(isWordMask, serves: dialect),
                       residentEntry: dialectEntry ?? universalEntry,
                       hasEntries: entryCount > 0)
    }

    /// Append to `pool` a node's baked completions that served `dialect`'s
    /// top-K, so a completion whose word belongs only to another dialect never
    /// surfaces, and return how many. Stored as count, count × UInt32 node
    /// indices, then count × UInt8 dialect masks padded to 4 bytes.
    private static func readSuggestions(_ reader: inout TrieFileReader, prunedTo dialect: Dialect,
                                        into pool: inout [UInt32]) throws -> UInt8 {
        let count = Int(try reader.read(UInt32.self))
        let indices = try reader.take(MemoryLayout<UInt32>.size * count)
        let masks = try reader.take(count)
        try reader.skipPadding(after: count)
        let poolCount = pool.count
        for position in 0..<count where mask(masks[position], serves: dialect) {
            pool.append(indices.loadUnaligned(fromByteOffset: MemoryLayout<UInt32>.size * position, as: UInt32.self))
        }
        guard let kept = UInt8(exactly: pool.count - poolCount) else {
            print("❌ Trie .bin bakes \(pool.count - poolCount) completions on one node, more than a node can hold")
            throw AutocompleteError.dictionaryNotFound
        }
        return kept
    }

    /// Whether a stored dialect bitmask (bit N ⇔ dialect tag N) includes
    /// `dialect`. A universal bit serves every dialect.
    private static func mask(_ mask: UInt8, serves dialect: Dialect) -> Bool {
        mask & (1 << Dialect.universal.rawValue | 1 << dialect.rawValue) != 0
    }

    /// Every node reachable by descending from `roots`, the roots included.
    /// Without `crossingMounts` the descent stays lexical: it stops at every
    /// graft root, below which a node belongs to every stem mounting it.
    func nodesReachable(from roots: Set<UInt32>, crossingMounts: Bool = true) -> Set<UInt32> {
        var reached: Set<UInt32> = []
        var frontier = Array(roots)
        while let index = frontier.popLast() {
            guard reached.insert(index).inserted else { continue }
            frontier.append(contentsOf: children(of: index).filter {
                crossingMounts || !graftRootIndices.contains($0)
            })
        }
        return reached
    }

    /// Find the child of a node whose character matches exactly, if any.
    func childIndex(of nodeIndex: UInt32, matching char: Character) -> UInt32? {
        guard let code = TrieAlphabet.code(of: char) else { return nil }
        return children(of: nodeIndex).first { nodes[Int($0)].code == code }
    }

    /// Find every child of a node whose character matches `char` case-
    /// INSENSITIVELY, with the EXACT-CASE match(es) ordered before the
    /// opposite-case one(s). The trie stores canonical casing (e.g. the pronoun
    /// "I"), but the user may type either case; matching both lets a typed "i"
    /// reach the canonical "I" and vice versa. A prefix can legitimately branch
    /// into BOTH an exact-case and an opposite-case subtree (e.g. both "I" and
    /// "i", or "tha" and the proper-noun "Tha"), so this returns ALL matches,
    /// not the first.
    ///
    /// Exact-case-first ordering matters downstream: `suggestions(for:)` unions
    /// completions in reached-node order and caps the result, so the user's
    /// typed case must win. Without it, a proper-noun subtree ("Tha" →
    /// Thames/Thailand) could crowd out the lowercase word's completions ("tha"
    /// → the/that/than) purely by child-storage order.
    ///
    /// The opposite case is only considered when it actually DIFFERS from the
    /// typed character. Shavian scalars are caseless — `lowercased()`/
    /// `uppercased()` return the same character — so the swap equals the
    /// original and no extra branch is taken: Shavian lookups are byte-for-byte
    /// unchanged, and the case branch is inherently Latin-only.
    func childIndices(of nodeIndex: UInt32, matchingCaseInsensitive char: Character) -> [UInt32] {
        let swapped = caseSwapped(char)
        return childIndices(of: nodeIndex,
                            matchingCode: TrieAlphabet.code(of: char),
                            orItsCaseSwap: swapped == char ? nil : TrieAlphabet.code(of: swapped))
    }

    /// `childIndices(of:matchingCaseInsensitive:)` on a character and its case
    /// swap already encoded; nil matches nothing.
    func childIndices(of nodeIndex: UInt32, matchingCode code: UInt8?, orItsCaseSwap swappedCode: UInt8?) -> [UInt32] {
        guard code != nil || swappedCode != nil else { return [] }
        var exactMatches: [UInt32] = []
        var oppositeMatches: [UInt32] = []
        for childIdx in children(of: nodeIndex) {
            let childCode = nodes[Int(childIdx)].code
            if childCode == code {
                exactMatches.append(childIdx)
            } else if childCode == swappedCode {
                oppositeMatches.append(childIdx)
            }
        }
        return exactMatches + oppositeMatches
    }

    /// The opposite-case form of `char`, or `char` itself when it has none
    /// (caseless scripts such as Shavian, digits, punctuation). Used to make
    /// trie descent case-insensitive without introducing a Latin-only special
    /// case in the walk.
    ///
    /// Case mapping that does not stay a single Character (e.g. "ß" → "SS")
    /// yields no swap: a multi-character fold cannot correspond to one trie
    /// edge, so there is nothing to branch to. A trie edge is one Unicode
    /// scalar, so single-Character folds cover every real edge.
    func caseSwapped(_ char: Character) -> Character {
        let lowered = char.lowercased()
        if lowered.count == 1, let lower = lowered.first, lower != char {
            return lower
        }
        let uppered = char.uppercased()
        if uppered.count == 1, let upper = uppered.first {
            return upper
        }
        return char
    }

    /// Extra start nodes that let a DOTLESS query reach an entry stored behind a
    /// leading word-marker dot. Shavian marks two kinds of entry with a leading
    /// prefix the user does not type: proper nouns with the namer dot `·`
    /// (U+00B7), and acronyms/letter-names with the acrophony marker `⸰⁠`
    /// (U+2E30 acrophony dot + U+2060 word joiner). These prefixes are mutually
    /// exclusive — the generator never combines them into `·⸰` — so a query typed
    /// WITHOUT the marker starts at the root, whose Shavian-letter child on that
    /// path sits one (namer) or two (acrophony) edges deeper than the marker.
    ///
    /// This returns the node(s) reached by descending EACH leading marker from
    /// the root: the `·` child, and the `⸰⁠` descendant, whichever the trie has.
    /// Seeding a lookup's reached set with these AS WELL AS the root makes the
    /// walk behave "as if the marker had been typed": the query then also matches
    /// the marked entry, and because reconstructWord walks node chars up to the
    /// root, the returned suggestion carries the canonical `·` (or `⸰⁠`) marker —
    /// the correct decorated Shavian to insert.
    ///
    /// The skip is FREE and start-only: it only augments the position-0 seed, so
    /// a marker mid-word is never skippable, a query that already includes the
    /// marker still works via the root path, and a plain unmarked lookup is
    /// unaffected (the seed adds marked-entry reachability, it never replaces the
    /// root). On the Latin trie the root has neither a `·` nor a `⸰` child, so
    /// this yields no seeds and is a harmless no-op.
    func dotPrefixSkipSeeds() -> [Reached] {
        var seeds: [Reached] = []
        // Namer dot `·` — proper nouns.
        let namerDot = Character(ShavianCharacters.namerDot)
        if let dotIndex = childIndex(of: rootIndex, matching: namerDot) {
            seeds.append(Reached(index: dotIndex, spelled: String(namerDot)))
        }
        // Acrophony marker `⸰⁠` (acrophony dot + word joiner) — acronyms/letter
        // names. A distinct, mutually-exclusive prefix from the namer dot.
        let acrophonyDot = Character(ShavianCharacters.acrophonyDot)
        let wordJoiner = Character(ShavianCharacters.wordJoiner)
        if let acrophonyIndex = childIndex(of: rootIndex, matching: acrophonyDot),
           let joinerIndex = childIndex(of: acrophonyIndex, matching: wordJoiner) {
            seeds.append(Reached(index: joinerIndex,
                                 spelled: String(acrophonyDot) + String(wordJoiner)))
        }
        return seeds
    }

    /// Where every descent from the start of a word begins: the root, and past
    /// each leading marker for free.
    func descentStarts() -> [Reached] {
        [Reached(index: rootIndex, spelled: "")] + dotPrefixSkipSeeds()
    }

    /// The surface of `nodeIndex` taken from the root.
    ///
    /// ⚠ This asks a NODE what it spells, which only has an answer while every
    /// node has one arrival. Anything holding a descent should carry its own
    /// accumulated prefix instead — that is what the correction walk's
    /// `Landing.spelledWord` does, and what a mounted suffix trie will require.
    /// This remains for the callers that arrive by a stored index and have no
    /// descent to carry: `BigramTable`, whose successors come from a packed
    /// table.
    public func reconstructWord(from nodeIndex: UInt32) -> String {
        surface(of: nodeIndex, below: rootIndex, spelling: "")
    }

    /// `prefix` — the surface a descent spelled to reach `ancestor` — extended
    /// by the edges from `ancestor` down to `target`.
    ///
    /// The caller supplies the identity (`prefix`) and this only completes the
    /// short hop to a known descendant, which is why the single-parent chain is
    /// sound here: it is read as "the edges between these two nodes", not as
    /// "what does this node spell". A baked completion sits a mean 1.9 edges
    /// below the node storing it, so the hop is short and bounded by depth.
    ///
    /// ⚠ Traps when `target` is not below `ancestor`, rather than reporting it,
    /// because no caller can act on that answer: it means the two nodes came
    /// from unrelated descents. Mounting a shared suffix trie is what will
    /// first reach it — a mount's nodes are not reachable via `parent` from the
    /// mount point — and it must say so rather than lose the candidate.
    func surface(of target: UInt32, below ancestor: UInt32, spelling prefix: String) -> String {
        var edges: [Character] = []
        var current = target
        while current != ancestor {
            precondition(current != rootIndex,
                         "node \(target) is not below \(ancestor): the walk left the subtree")
            if let char = nodes[Int(current)].char { edges.append(char) }
            current = nodes[Int(current)].parent
        }
        return prefix + String(edges.reversed())
    }

    /// Find a resource file in the bundle
    private func findResource(name: String, extension ext: String) throws -> URL {
        guard let url = resources.url(forResource: name, withExtension: ext) else {
            print("❌ Could not find \(name).\(ext) via \(type(of: resources))")
            throw AutocompleteError.dictionaryNotFound
        }
        return url
    }

    /// Get autocomplete suggestions for the given prefix
    /// - Parameter prefix: The text to find completions for
    /// - Returns: Tuple containing:
    ///            - suggestions: Array of up to `maxSuggestions` words, sorted by score
    ///            - isValidWord: Whether the prefix itself is a valid word in the dictionary
    ///            If prefix is empty, returns the most common words from root node
    public func suggestions(for prefix: String) -> (suggestions: [String], isValidWord: Bool) {
        // Fold apostrophe variants for MATCHING — see `foldedApostrophes`.
        // Without this `don’t` (U+2019, what Apple's keyboard and Word emit)
        // reports isValidWord == false while `don't` (U+0027, what the
        // dictionaries store) reports true, and the validity gate then
        // auto-corrects a correctly-spelled word.
        //
        // Suggestions are rendered back into the style the user typed before
        // returning: fold to FIND, restore to ANSWER.
        let typedApostropheStyle = Self.apostropheStyle(of: prefix)
        let prefix = Self.foldingApostrophes(prefix)

        // For empty prefix, return most common words (root node suggestions)
        // Empty prefix is not a valid word
        if prefix.isEmpty {
            guard isBuilt else {
                print("⚠️ Trie not built yet")
                return (suggestions: [], isValidWord: false)
            }
            let rootSuggestions = bakedCompletions(of: rootIndex).map { reconstructWord(from: $0) }
            return (suggestions: rootSuggestions, isValidWord: false)
        }

        // Collect the full ranked candidate pool once, then apply the public cap.
        // The pre-truncation pool is the shared representation that the debug
        // extraction hook taps (see `preTruncationSuggestions(for:)`), so the
        // tiering/ranking logic lives in exactly one place.
        let pool = collectSuggestionCandidates(for: prefix)
        var result = Array(pool.candidates.prefix(Self.maxSuggestions).map(\.word))
        if let style = typedApostropheStyle {
            result = result.map { Self.renderingApostrophes(of: $0, as: style) }
        }
        return (suggestions: result, isValidWord: pool.isValidWord)
    }

    /// A ranked Latin candidate before the public `maxSuggestions` truncation.
    /// `tier` is 1 for an exact word match, 2 for a precomputed completion —
    /// the priority order the merge preserves.
    struct SuggestionCandidate {
        let index: UInt32
        let tier: Int
        /// Spelled by the descent that found this candidate, so reading it back
        /// costs nothing and cannot disagree with the path taken.
        let word: String
    }

    /// Shared collector behind `suggestions(for:)` and the debug pre-truncation
    /// hook: performs the case-multi-path traversal and two-tier ranking, and
    /// returns the ORDERED candidate pool (tier-then-frequency, de-duplicated)
    /// BEFORE any `maxSuggestions` cap, plus the prefix's own validity. Empty
    /// prefix is handled by the caller (root branch) and is not a valid input
    /// here.
    private func collectSuggestionCandidates(for prefix: String) -> (candidates: [SuggestionCandidate], isValidWord: Bool) {
        guard isBuilt else {
            print("⚠️ Trie not built yet")
            return (candidates: [], isValidWord: false)
        }

        let reached = nodesReached(byDescending: prefix)
        guard !reached.isEmpty else {
            return (candidates: [], isValidWord: false)  // Prefix not found in Trie
        }

        // A prefix is a valid word if any reached node is itself a word.
        let isValidWord = reached.contains { nodes[Int($0.index)].isWord }

        // The candidates are gathered in two priority TIERS so a longer, more
        // frequent completion can never crowd an EXACT match out of the cap:
        //
        //   Tier 1 — every reached WORD node: the exact entry the user's
        //     letters spell, with or without a marker they omitted. (The
        //     dictionary contains correct words only, so every one of them
        //     is a real word.) When a word exists BOTH dotless and dotted (the 𐑥𐑱
        //     "may" / ·𐑥𐑱 "May" homograph), the root path and the dot-skip
        //     seed each reach one, so BOTH are exact matches and BOTH must
        //     surface — this tier guarantees it. Ranked by frequency among
        //     themselves, so the commoner form leads (𐑥𐑱 113255 before
        //     ·𐑥𐑱 15242).
        //
        //   Tier 2 — the precomputed completions (longer words) of every reached
        //     node, frequency-ranked. These fill the remaining slots below the
        //     exact matches.
        //
        // De-duplicated across both tiers (a completion equal to an exact match
        // is dropped) while preserving the tier-then-frequency order.
        // Each candidate keeps the spelling of the descent that found it. A
        // node's baked suggestions are always words in its own subtree, so the
        // descent that reached the node also spells its completions.
        var wordSpelling: [UInt32: String] = [:]
        for step in reached where nodes[Int(step.index)].isWord {
            wordSpelling[step.index] = step.spelled
        }
        var completionIndices: [UInt32] = []
        for step in reached {
            for completion in bakedCompletions(of: step.index) {
                completionIndices.append(completion)
                if wordSpelling[completion] == nil {
                    wordSpelling[completion] = surface(of: completion,
                                                       below: step.index,
                                                       spelling: step.spelled)
                }
            }
        }

        var finalSuggestions: [SuggestionCandidate] = []
        var seenIndices: Set<UInt32> = []
        func appendUnique(_ index: UInt32, tier: Int) {
            guard let word = wordSpelling[index] else {
                preconditionFailure("no spelling recorded for candidate node \(index)")
            }
            if seenIndices.insert(index).inserted {
                finalSuggestions.append(
                    SuggestionCandidate(index: index, tier: tier, word: word))
            }
        }
        let exactWordIndices = rankByFrequency(
            reached.filter { nodes[Int($0.index)].isWord }.map(\.index)
        )
        for index in exactWordIndices { appendUnique(index, tier: 1) }
        for index in rankByFrequency(completionIndices) { appendUnique(index, tier: 2) }

        return (candidates: finalSuggestions, isValidWord: isValidWord)
    }

    /// The canonical dictionary words whose letters exactly match `prefix`,
    /// frequency-ranked: the reconstructed word of every word node the
    /// case-insensitive walk reaches by consuming the whole prefix. This
    /// surfaces the STORED form of a typed word — typed "i" yields the pronoun
    /// "I", a dotless Shavian proper noun yields its `·`-marked entry — so the
    /// provider can resolve which form a commit should preserve. Empty when
    /// the prefix spells no dictionary word.
    ///
    /// Reaches callers as `LookupResult.exactMatches` rather than on its own:
    /// asking this separately is asking a second question down a path that
    /// cannot see what the walk can spell.
    func exactMatchEntries(for prefix: String) -> [StoredWord] {
        guard isBuilt, !prefix.isEmpty else { return [] }
        let reachedWords = nodesReached(byDescending: prefix)
            .filter { nodes[Int($0.index)].isWord }
        let spelling = Dictionary(reachedWords.map { ($0.index, $0.spelled) },
                                  uniquingKeysWith: { first, _ in first })
        return rankByFrequency(reachedWords.map(\.index)).compactMap { index in
            spelling[index].map { StoredWord(word: $0, frequency: Int(nodes[Int(index)].frequency)) }
        }
    }

    /// Every surface `prefix` spells by crossing a mount rather than as a
    /// stored entry, with the length of the ending mounted onto a stored word
    /// — "Peter's" is "Peter" + 2. A mount leaving a node that is not a word
    /// (`acidities` off `acidit`) has no stem to name, so its surface is not
    /// listed.
    func composedEntries(for prefix: String) -> [(surface: String, endingLength: Int)] {
        guard isBuilt, !prefix.isEmpty else { return [] }
        return nodesReached(byDescending: prefix, crossingMounts: true).compactMap { reached in
            guard let stem = reached.stem,
                  nodes[Int(reached.index)].isWord,
                  nodes[Int(stem.index)].isWord
            else { return nil }
            return (reached.spelled, reached.spelled.count - stem.spelled.count)
        }
    }

    /// A dictionary word and its frequency.
    struct StoredWord {
        let word: String
        let frequency: Int
    }

    /// The node index a full `word` descends to from the root by EXACT
    /// character match, or nil when it spells no resident word of the loaded
    /// dialect. This is the runtime resolution of a bigram PRIOR string to its
    /// trie node index: it mirrors the packer's plain root-descent
    /// (shaw-imperial's tools/pack_bigram_bin.py resolves each word by exact chars from root, no
    /// dot-prefix skip and no case folding), so a prior resolves to exactly the
    /// node index the packer stamped into the .bin. Descending the PRUNED trie
    /// makes it dialect-correct: a word not resident in the active dialect
    /// yields nil.
    public func wordNodeIndex(for word: String) -> UInt32? {
        guard isBuilt, !word.isEmpty else { return nil }
        var currentIndex = rootIndex
        for char in word {
            guard let childIndex = childIndex(of: currentIndex, matching: char) else { return nil }
            currentIndex = childIndex
        }
        return nodes[Int(currentIndex)].isWord ? currentIndex : nil
    }

    /// Whether `nodeIndex` is a resident word of the loaded dialect. Used by the
    /// bigram table to drop a stored successor index that was pruned off for
    /// this dialect (another dialect's spelling). Bounds-checked: an index past
    /// the resident node count is a packer/loader mismatch, reported as
    /// non-resident rather than an out-of-range crash.
    public func isResidentWord(_ nodeIndex: UInt32) -> Bool {
        guard nodeIndex < nodes.count else { return false }
        return nodes[Int(nodeIndex)].isWord
    }

    /// Every node reached by consuming `prefix` from the root, or empty when
    /// the prefix is not in the trie.
    ///
    /// The traversal is case-insensitive. A single path does not suffice:
    /// because both an exact-case and an opposite-case child can exist for the
    /// same prefix character (e.g. "I" and "i"), the prefix can be reached
    /// along MULTIPLE paths, so the SET of nodes reachable after matching each
    /// character is tracked. For caseless Shavian the swap equals the
    /// character, so exactly one node is ever reached — identical to a
    /// single-path walk.
    ///
    /// The seed also includes the dot-prefix-skip nodes, so a DOTLESS query
    /// reaches an entry stored with its leading marker (`·` for a proper
    /// noun, `⸰⁠` for an acronym) for free — additive to the root, so marked
    /// queries and plain words are unaffected. No-op on the Latin trie
    /// (no marker child at root). For a common+proper HOMOGRAPH (e.g. dotless
    /// 𐑥𐑱 "may" AND dotted ·𐑥𐑱 "May"), the root path reaches the common
    /// entry and the dot-skip seed reaches the proper one, so BOTH are
    /// returned and both surface, frequency-ranked by the callers.
    ///
    /// By default this is the LEXICAL descent — what the dictionary stores —
    /// and STOPS AT EVERY MOUNT: the composed surfaces are formed by rule, so
    /// following a mount would report an inflection as a stored entry.
    /// `crossingMounts` follows the mounts this dialect prices instead, and
    /// each node reached past one remembers the stem it was mounted off.
    private func nodesReached(byDescending prefix: String, crossingMounts: Bool = false) -> [Reached] {
        var reached = descentStarts()
        for char in prefix {
            var next: [Reached] = []
            for step in reached {
                for childIndex in childIndices(of: step.index, matchingCaseInsensitive: char) {
                    var stem = step.stem
                    if graftRootIndices.contains(childIndex) {
                        guard crossingMounts,
                              mountLogPrices[Mount(stem: step.index, graftRoot: childIndex)] != nil
                        else { continue }
                        stem = Reached.Stem(index: step.index, spelled: step.spelled)
                    }
                    let childChar = nodes[Int(childIndex)].char
                    next.append(Reached(
                        index: childIndex,
                        spelled: childChar.map { step.spelled + String($0) } ?? step.spelled,
                        stem: stem
                    ))
                }
            }
            if next.isEmpty { return [] }
            reached = next
        }
        return reached
    }

    /// A node a descent reached, with the surface that descent spelled to get
    /// there. The spelling is carried rather than recovered: the walk is
    /// case-insensitive and may skip a leading marker, so a reached node's
    /// surface is not simply the typed prefix.
    struct Reached {
        let index: UInt32
        let spelled: String
        var stem: Stem? = nil

        /// The node a mount was crossed from, and what was spelled to reach it.
        struct Stem {
            let index: UInt32
            let spelled: String
        }
    }

    /// Rank nodes by frequency (descending). Ties keep input order (stable)
    /// so an equal-frequency pair is deterministic.
    private func rankByFrequency(_ indices: [UInt32]) -> [UInt32] {
        indices.enumerated()
            .sorted { lhs, rhs in
                let lhsFreq = nodes[Int(lhs.element)].frequency
                let rhsFreq = nodes[Int(rhs.element)].frequency
                if lhsFreq != rhsFreq { return lhsFreq > rhsFreq }
                return lhs.offset < rhs.offset
            }
            .map { $0.element }
    }
}

public enum AutocompleteError: Error {
    case dictionaryNotFound
}

// MARK: - Test Support

#if DEBUG
extension AutocompleteTrie {
    /// Test-only convenience that loads the bundled merged trie by a legacy
    /// resource name, resolving it through `TrieSelection` exactly as the two
    /// production sites do — so tests exercise the real load + dialect prune
    /// with one resolution path rather than duplicating it at every call.
    ///
    /// Internal: it was public only so the app's test target could reach it
    /// across the module boundary, and the tests that needed that now live in
    /// this package. Outside callers use `TrieSelection` + `build(from:dialect:)`
    /// directly, which is what this wraps.
    func build(fromResourceName resourceName: String) throws {
        let selection = try TrieSelection(resourceName: resourceName)
        try build(from: selection.script, dialect: selection.dialect)
    }

    /// NOT SUPPORTED API — A TEST HOOK, like `preTruncationCorrections`.
    /// Public only so the host app's test target can reach it across the module
    /// boundary; nothing outside a test should call it, and it may change or
    /// vanish without notice.
    ///
    /// Inserts a correct word directly without file loading, mirroring the
    /// production build tool: the word becomes a word node carrying its
    /// frequency, and backpropagation refreshes every node's precomputed top
    /// completion list.
    func testInsert(word: String, frequency: Int) {
        // Create root if needed
        if nodes.isEmpty {
            _ = createNode()
        }

        add([(word: word, frequency: frequency)])
        finishBuilding()  // Mark as built so suggestions() works
    }


    /// Test-only helper to get just the suggestions array (for compatibility)
    func testSuggestions(for prefix: String) -> [String] {
        return suggestions(for: prefix).suggestions
    }

    /// A single pre-truncation Latin suggestion candidate as exposed to the
    /// Phase-0 cache extractor: the reconstructed word, its base score
    /// (`node.frequency`, the value the display re-rank uses) and its tier
    /// (1 = exact word match, 2 = precomputed completion).
    struct PreTruncationSuggestion: Equatable {
        let word: String
        let frequency: Int
        let tier: Int
    }

    /// Test-only pre-truncation view of `suggestions(for:)` — the FULL ordered
    /// two-tier candidate pool BEFORE the `maxSuggestions` cap at the public
    /// method's return. Shares one collector with the public method (no
    /// re-implemented tiering), so a context lift replayed over this pool sees
    /// exactly the candidates the shipped engine could surface, including those
    /// the public cap hides. Empty prefix uses the root branch (not this pool);
    /// call `preTruncationRootSuggestions()` for k=0.
    func preTruncationSuggestions(for prefix: String) -> (candidates: [PreTruncationSuggestion], isValidWord: Bool) {
        let pool = collectSuggestionCandidates(for: prefix)
        let candidates = pool.candidates.map { candidate in
            PreTruncationSuggestion(
                word: candidate.word,
                frequency: Int(nodes[Int(candidate.index)].frequency),
                tier: candidate.tier
            )
        }
        return (candidates: candidates, isValidWord: pool.isValidWord)
    }

    /// Test-only view of the k=0 root branch: the root node's stored top-3 in
    /// STORED order (penalized-selection order, not raw-frequency-sorted), each
    /// with its base score (`node.frequency`). This is the fixed pool the k=0
    /// integration point (`UnifiedAutocompleteProvider` empty-word branch) reads;
    /// it is not truncated further by the trie, but is exposed here as the
    /// cache's k=0 record so the replay can merge context injections against it.
    func preTruncationRootSuggestions() -> [PreTruncationSuggestion] {
        guard isBuilt else {
            print("⚠️ Trie not built yet")
            return []
        }
        return bakedCompletions(of: rootIndex).map { index in
            PreTruncationSuggestion(
                word: reconstructWord(from: index),
                frequency: Int(nodes[Int(index)].frequency),
                tier: 0  // root stored list — no exact/completion tier distinction
            )
        }
    }
}
#endif

/// A cursor over a trie .bin that refuses to read past its end.
private struct TrieFileReader {
    let bytes: UnsafeRawBufferPointer
    private(set) var offset = 0

    var isAtEnd: Bool { offset == bytes.count }

    mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count <= bytes.count - offset else {
            print("❌ Trie .bin truncated/format mismatch: need \(count) bytes at offset \(offset), have \(bytes.count)")
            throw AutocompleteError.dictionaryNotFound
        }
        defer { offset += count }
        return UnsafeRawBufferPointer(rebasing: bytes[offset..<(offset + count)])
    }

    mutating func read<Value: FixedWidthInteger>(_: Value.Type) throws -> Value {
        try take(MemoryLayout<Value>.size).loadUnaligned(as: Value.self)
    }

    mutating func skip(_ count: Int) throws {
        _ = try take(count)
    }

    /// Skip what pads a field of `byteCount` bytes to 4-byte alignment.
    mutating func skipPadding(after byteCount: Int) throws {
        try skip((4 - byteCount % 4) % 4)
    }

    /// A node's character, stored as a length byte and its UTF-8 padded to
    /// 4 bytes, as its `TrieAlphabet` code.
    mutating func readCharacterCode() throws -> UInt8 {
        let length = Int(try read(UInt8.self))
        let utf8 = try take(length)
        try skipPadding(after: 1 + length)
        guard length > 0 else { return TrieAlphabet.noCharacter }
        guard let decoded = String(bytes: utf8, encoding: .utf8), let scalar = decoded.unicodeScalars.first,
              decoded.unicodeScalars.count == 1 else {
            print("❌ Trie .bin holds a node spelling other than one UTF-8 code point before offset \(offset)")
            throw AutocompleteError.dictionaryNotFound
        }
        guard let code = TrieAlphabet.code(of: scalar) else {
            print("❌ Trie .bin spells \(TrieAlphabet.scalarNames(of: decoded)) before offset \(offset), which TrieAlphabet has no code for")
            throw AutocompleteError.dictionaryNotFound
        }
        return code
    }
}
