//
//  TestLigatures.swift
//  SpellingCorrectionKitTests
//
//  A shipped layout's half-ligature closure, for the queries that need one.
//

enum TestLigatures {

    /// The shipping IGC layout's ligature closure, derived from its `ligatures`
    /// block exactly as `LigatureFormation` derives it at load: first component
    /// to every ligature it can ultimately become, chains flattened.
    ///
    /// Stated rather than loaded because the package has no layout files — the
    /// walk needs the map, not the machinery that produces it. Kept COMPLETE
    /// rather than trimmed to the cases a test exercises: a subset silently
    /// changes which candidates compete, and a partial copy did exactly that.
    static let igc: [Character: Set<Character>] = [
        "𐑘": ["𐑿"],
        "𐑦": ["𐑽", "𐑾"],
        "𐑩": ["𐑼"],
        "𐑭": ["𐑸"],
        "𐑷": ["𐑹"],
        "𐑾": ["𐑽"],
        Character("\u{1047A}\u{FE00}"): ["𐑺"],
        Character("\u{1047B}\u{FE00}"): ["𐑻"],
    ]
}
