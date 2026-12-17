//
//  TrieAlphabet.swift
//  SpellingCorrectionKit
//

/// The one-byte code a trie node stores for the Unicode scalar on its
/// arriving edge: ASCII as itself, then Shavian, then the marks and letters
/// the dictionaries spell words with beyond those.
///
/// One code per SCALAR, so a variant letter is two nodes: `𐑻︀` is 𐑻 then
/// U+FE00. A typed Character matches by canonical equivalence, so one with no
/// single-scalar equivalent, such as `𐑻︀`, matches no edge.
///
/// Fixed here rather than carried by each .bin, so a code means the same in
/// every trie and a typed character is encoded once whichever trie it is
/// looked up in. A scalar with no code cannot be held by a trie: the loader
/// refuses a .bin that spells one.
enum TrieAlphabet {

    /// The root's code: the root spells nothing.
    static let noCharacter: UInt8 = 0

    private static let asciiCount = 128

    /// Latin-1 Supplement letters: U+00C0…U+00FF less × and ÷.
    private static let latin1Letters = (0xC0...0xFF).filter { $0 != 0xD7 && $0 != 0xF7 }

    private static let characters: [Character?] = {
        func character(_ value: Int) -> Character {
            Character(Unicode.Scalar(UInt32(value))!)
        }
        let table: [Character?] = [nil]
            + (1..<asciiCount).map(character)
            + ShavianCharacters.letterRange.map { character(Int($0)) }
            + [ShavianCharacters.variationSelector1, ShavianCharacters.namerDot,
               ShavianCharacters.acrophonyDot, ShavianCharacters.wordJoiner].map(Character.init)
            + latin1Letters.map(character)
        precondition(table.count <= Int(UInt8.max) + 1, "the trie alphabet has outgrown one byte")
        return table
    }()

    private static let codes: [Character: UInt8] = Dictionary(
        uniqueKeysWithValues: characters.enumerated().compactMap { code, character in
            character.map { ($0, UInt8(code)) }
        }
    )

    private static let scalarCodes: [Unicode.Scalar: UInt8] = Dictionary(
        uniqueKeysWithValues: characters.enumerated().compactMap { code, character in
            character.map { ($0.unicodeScalars.first!, UInt8(code)) }
        }
    )

    /// The code a typed `character` matches, or nil when it matches no edge.
    /// Matched as Swift compares Characters, by canonical equivalence.
    static func code(of character: Character) -> UInt8? {
        codes[character]
    }

    /// The code an edge spelling exactly `scalar` is stored as, or nil when no
    /// trie can hold it. Exact: U+212B ANGSTROM SIGN is not Å.
    static func code(of scalar: Unicode.Scalar) -> UInt8? {
        scalarCodes[scalar]
    }

    /// Every code is below this.
    static var codeCount: Int { characters.count }

    /// The character `code` stands for; nil for the root's.
    static func character(of code: UInt8) -> Character? {
        characters[Int(code)]
    }

    /// `text` as code points, for a message about a character with no code.
    static func scalarNames(of text: String) -> String {
        text.unicodeScalars.map { "U+" + String($0.value, radix: 16, uppercase: true) }.joined(separator: " ")
    }
}
