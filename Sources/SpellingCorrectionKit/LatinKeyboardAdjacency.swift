//
//  LatinKeyboardAdjacency.swift
//  SpellingCorrectionKit
//
//  The QWERTY keyboard-adjacency (fat-finger) map for the Latin correction
//  walk — each letter to the letter keys physically adjacent to it, so a slip
//  onto a neighboring key ("gello" for "hello") is correctable as an
//  adjacency substitution (see AutocompleteTrie+SpellingCorrection.swift).
//
//  STATIC, unlike the Shavian map, which derives from the active layer model
//  because the user can switch between several heterogeneous Shavian layouts at
//  runtime. QWERTY is one fixed arrangement, fully known at compile time, which
//  is why this map can afford the full surrounding-key neighbor model where the
//  Shavian derivation is horizontal-only.
//
//  Lowercase-only: the Latin config lowercases the typed word before the
//  correction walk runs (`shouldNormalizeCaseForLookup`).
//

import Foundation

/// The QWERTY letter-adjacency table, exposed in the exact shape the
/// correction walk consumes.
public enum LatinKeyboardAdjacency {
    /// The three QWERTY letter rows with each row's horizontal offset from
    /// the top row's left edge, in key widths — the iOS letter-pad stagger
    /// (home row centered under the top row at +0.5; bottom row centered
    /// under the home row at +1.5).
    private static let stagger: [(letters: String, offset: Double)] = [
        ("qwertyuiop", 0.0),
        ("asdfghjkl", 0.5),
        ("zxcvbnm", 1.5),
    ]

    /// Each letter to its physically adjacent letter keys: the keys directly left and
    /// right in its row, plus every key in an adjacent row whose one-key-wide extent
    /// horizontally overlaps its own. Strict overlap rather than corner-touch, because
    /// adjacency candidates compete with rule corrections in the ranked pool, so
    /// precision beats recall. Generated from the rows above, symmetric by construction.
    ///
    /// Under the iOS stagger this yields the classic surround: interior top/home-row
    /// keys get two diagonal neighbors below (g → t y f h v b), while each home-row key
    /// sits over at most one bottom-row key (s → z, and z reaches only s upward).
    public static let qwertyNeighbors: [Character: Set<Character>] = {
        var neighbors: [Character: Set<Character>] = [:]
        func addPair(_ a: Character, _ b: Character) {
            neighbors[a, default: []].insert(b)
            neighbors[b, default: []].insert(a)
        }

        for (rowIndex, row) in stagger.enumerated() {
            let letters = Array(row.letters)

            for index in letters.indices.dropFirst() {
                addPair(letters[index - 1], letters[index])
            }

            guard rowIndex + 1 < stagger.count else { continue }
            let rowBelow = stagger[rowIndex + 1]
            let lettersBelow = Array(rowBelow.letters)
            let relativeOffset = rowBelow.offset - row.offset
            for index in letters.indices {
                for indexBelow in lettersBelow.indices {
                    // Keys are one unit wide; their extents strictly overlap
                    // exactly when their left edges are less than one unit
                    // apart.
                    let edgeDistance = abs(Double(indexBelow) + relativeOffset - Double(index))
                    if edgeDistance < 1.0 {
                        addPair(letters[index], lettersBelow[indexBelow])
                    }
                }
            }
        }

        return neighbors
    }()
}
