//
//  LatinKeyboardAdjacencyTests.swift
//  Shaw Keys CoreTests
//
//  Tests that the static QWERTY adjacency table has the expected shape —
//  every letter present, letters only, symmetric, with the neighbor sets the
//  iOS letter-pad stagger implies. Shape tests only — fat-finger correction
//  behaviour over the real dictionary lives in LatinSpellingCorrectionTests.
//

import Testing
@testable import SpellingCorrectionKit

struct LatinKeyboardAdjacencyTests {

    private let neighbors = LatinKeyboardAdjacency.qwertyNeighbors

    @Test func coversExactlyTheLowercaseLetters() {
        let letters = Set("qwertyuiopasdfghjklzxcvbnm")
        #expect(Set(neighbors.keys) == letters)
        for (letter, neighborSet) in neighbors {
            #expect(neighborSet.isSubset(of: letters),
                    "\(letter) has non-letter neighbors: \(neighborSet)")
            #expect(!neighborSet.contains(letter), "\(letter) neighbors itself")
        }
    }

    @Test func mapIsSymmetric() {
        for (letter, neighborSet) in neighbors {
            for neighbor in neighborSet {
                #expect(neighbors[neighbor]?.contains(letter) == true,
                        "\(letter) → \(neighbor) has no reverse entry")
            }
        }
    }

    // MARK: - Spot checks of the stagger geometry

    @Test func interiorKeyGetsFullSurround() {
        // g: f/h beside it, t/y overlapping above, v below (b only corner-
        // touches, and corner-touch is excluded).
        #expect(neighbors["g"] == Set("fhtyv"))
    }

    @Test func cornerKeyGetsMinimalSurround() {
        #expect(neighbors["q"] == Set("wa"))
        #expect(neighbors["p"] == Set("ol"))
    }

    @Test func bottomRowKeySitsExactlyUnderOneHomeRowKey() {
        // The bottom row is offset a full key from the home row (LatinKeyboardAdjacency's
        // stagger: home +0.5, bottom +1.5), so z lies directly under s — x/d beside and
        // above, no diagonal reach to a.
        //
        // That stagger models the iOS letter pad, NOT Shaw Keys' own qwerty-geometry.json,
        // whose mobile row offsets are 0.5 and 1.25. Measuring against that file puts z
        // nearest a and makes this look wrong; it is not.
        #expect(neighbors["z"] == Set("sx"))
    }
}
