import Testing
import Foundation
@testable import SpellingCorrectionKit

/// The surface a descent spells must be the path it took.
///
/// The other suites exercise only the words they look up, so this sweeps
/// every node — including the interior ones a lookup merely passes through,
/// where a wrong surface would show up later as a wrong bigram key rather than
/// as a failing completion. It checks what the build tool wrote as much as
/// how the engine reads it, so it sweeps the shipped tries as well as the
/// fixtures.
struct SurfaceAccumulationTests {

    enum Built: String, CaseIterable {
        case fixture, shipped

        func trie(_ resourceName: String) throws -> AutocompleteTrie {
            switch self {
            case .fixture: try TestTrie.fixture(resourceName)
            case .shipped: try TestTrie.shipped(resourceName)
            }
        }
    }

    /// The mounted suffix subtries, whole: a graft root and everything under
    /// it. Reached by descent rather than by index range, so it stays right
    /// however the build tool lays the subtries out.
    private static func nodesAtOrBelowGraftRoots(of trie: AutocompleteTrie) -> Set<UInt32> {
        var found: Set<UInt32> = []
        var pending = Array(trie.graftRootIndices)
        while let index = pending.popLast() {
            guard found.insert(index).inserted else { continue }
            pending.append(contentsOf: trie.children(of: index))
        }
        return found
    }

    /// Derived from the edges alone, with no reference to the root table, so
    /// requiring this to equal the graft roots pins the exemption to the trie's
    /// actual shape. Without it, a too-wide exemption passes: the checked-node
    /// count subtracts whatever is exempted, so it balances either way.
    private static func multiArrivalNodes(of trie: AutocompleteTrie) -> Set<UInt32> {
        var arrivals: [UInt32: Int] = [:]
        for index in trie.nodes.indices {
            for child in trie.children(of: UInt32(index)) { arrivals[child, default: 0] += 1 }
        }
        return Set(arrivals.filter { $0.value > 1 }.keys)
    }

    /// Descend from the root spelling as we go, and require every node whose
    /// spelling is its own to agree. The expectation is built from the edges
    /// alone, so it shares no code with what it checks.
    ///
    /// A node at or below a graft root is EXEMPT, by design rather than as a
    /// tolerance: many stems mount the same shared suffix subtrie, so such a
    /// node spells an ending and nothing more — only the descent that arrived
    /// knows which word it spells. The descent still walks in, so their edges
    /// are checked as edges; what it cannot ask is what they spell alone.
    @Test(arguments: Built.allCases, ["latin-gb", "shavian-gb", "shavian-us"])
    func everyNodeSpellsThePathThatReachesIt(built: Built, resourceName: String) throws {
        let trie = try built.trie(resourceName)
        #expect(!trie.graftRootIndices.isEmpty,
                "\(resourceName) mounted no suffix subtries, so this exempts nothing")
        // A subtrie mounted by ONE stem breaks this on a fixture without being
        // a defect. The Shavian fixtures carry 𐑚𐑧𐑛 for that reason alone: it
        // is the second stem on the plain-𐑟 plural beside 𐑐𐑰𐑑𐑼.
        #expect(Self.multiArrivalNodes(of: trie) == trie.graftRootIndices,
                "\(resourceName): the nodes many edges arrive at are not the graft roots")

        let exempt = Self.nodesAtOrBelowGraftRoots(of: trie)
        var pending: [(index: UInt32, spelled: String)] = [(trie.rootIndex, "")]
        var reached: Set<UInt32> = []
        var checked = 0
        while let (index, spelled) = pending.popLast() {
            reached.insert(index)
            if !exempt.contains(index) {
                let stored = trie.reconstructWord(from: index)
                #expect(stored == spelled,
                        "node \(index) of \(resourceName) spells \(stored), reached as \(spelled)")
                checked += 1
            }
            for child in trie.children(of: index) {
                let char = trie.nodes[Int(child)].char
                pending.append((child, char.map { spelled + String($0) } ?? spelled))
            }
        }

        #expect(reached.count == trie.nodes.count,
                "\(resourceName): the root reaches \(reached.count) of \(trie.nodes.count) nodes")
        #expect(checked == trie.nodes.count - exempt.count,
                "\(resourceName): checked \(checked) nodes, exempting \(exempt.count)")
    }

    /// A completion is spelled by extending the prefix that reached the node
    /// storing it — the hop the suggestion expansion relies on.
    @Test(arguments: Built.allCases, ["latin-gb", "shavian-gb"])
    func aBakedCompletionExtendsThePrefixOfTheNodeStoringIt(built: Built, resourceName: String) throws {
        let trie = try built.trie(resourceName)

        var checked = 0
        for index in 0..<trie.nodes.count {
            let prefix = trie.reconstructWord(from: UInt32(index))
            for completion in trie.bakedCompletions(of: UInt32(index)) {
                let spelled = trie.surface(of: completion,
                                           below: UInt32(index),
                                           spelling: prefix)
                #expect(spelled == trie.reconstructWord(from: completion),
                        "completion \(completion) of node \(index) in \(resourceName)")
                checked += 1
            }
        }
        #expect(checked > 0, "\(resourceName) baked no completions to check")
    }
}
