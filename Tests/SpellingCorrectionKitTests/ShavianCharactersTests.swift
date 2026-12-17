//
//  ShavianCharactersTests.swift
//  SpellingCorrectionKitTests
//
//  The script facts the correction walk reasons with.
//

import XCTest
@testable import SpellingCorrectionKit

final class ShavianCharactersTests: XCTestCase {

    /// The acrophony marker is TWO scalars (⸰ then a word joiner), so a word
    /// scan that stopped at the joiner would split an acronym in half. Pins the
    /// predicate that keeps it whole.
    func testWordJoinerCountsAsAWordCharacter() {
        XCTAssertTrue(ShavianCharacters.isWordCharacter(ShavianCharacters.wordJoiner),
                      "The word joiner is the second scalar of the acrophony marker")
    }
}
