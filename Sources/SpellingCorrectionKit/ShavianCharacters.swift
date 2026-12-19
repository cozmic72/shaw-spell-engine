//
//  ShavianCharacters.swift
//  Shaw Keys Core
//
//  Single source of truth for Shavian characters that are part of a word but are
//  not alphanumeric, so word-boundary logic treats them as word characters.
//

import Foundation

public enum ShavianCharacters {
    /// Namer dot (·) — precedes proper nouns.
    public static let namerDot: UnicodeScalar = "\u{00B7}"

    /// Acrophony dot (⸰) — marks acrophonic letter names.
    public static let acrophonyDot: UnicodeScalar = "\u{2E30}"

    /// Word joiner (U+2060) — the zero-width glue that follows the acrophony dot
    /// in the acrophony marker (`⸰⁠` = U+2E30 RING POINT + U+2060 WORD JOINER),
    /// binding the marker to the letters so the dot is not orphaned across a
    /// line break.
    public static let wordJoiner: UnicodeScalar = "\u{2060}"

    /// Variation selector 1 (U+FE00) — follows a letter to spell its variant:
    /// `𐑻︀` is 𐑻 + U+FE00, one Character of two scalars.
    static let variationSelector1: UnicodeScalar = "\u{FE00}"

    /// Variation selector 15 (U+FE0E) — asks for the text presentation of a
    /// symbol that also has an emoji one (`↔︎`). Unicode classes it a mark, as
    /// it does U+FE00, but it follows symbols, never letters.
    public static let textPresentationSelector: UnicodeScalar = "\u{FE0E}"

    /// Soft hyphen (U+00AD) — a display-only syllable-break marker inside a word.
    /// Never part of an index key, so lookup logic strips it.
    public static let softHyphen: UnicodeScalar = "\u{00AD}"

    /// Apostrophe (U+0027) — word-internal in a contraction or possessive. The
    /// keyboard emits this ASCII form (the curly cousins are long-press alternates)
    /// and the dictionary spells its contractions with it, so this is the scalar that
    /// must reach the trie.
    ///
    /// Deliberately NOT in `wordCharacters`: the same scalar also opens a quotation,
    /// where it genuinely is a boundary. Only position disambiguates the two, which
    /// `isWordCharacter` cannot see — see `wordStartOffset`.
    public static let apostrophe: UnicodeScalar = "\u{0027}"

    /// `apostrophe` and every style a lookup folds to it. A host's smart
    /// punctuation substitutes U+2019 for a typed apostrophe, so the document
    /// can hold `don’t` where the user typed `don't`; U+2019 doubles as a
    /// closing quote, so every style takes `apostrophe`'s positional rule.
    public static let apostrophes: Set<UnicodeScalar> = Set(
        [apostrophe] + AutocompleteTrie.foldedApostrophes.flatMap(\.unicodeScalars)
    )

    public static let hyphen: UnicodeScalar = "\u{002D}"

    /// The marks a dictionary entry spells a word with. A word holding any
    /// other mark is an identifier, a URL or a number, not something to
    /// correct.
    public static let entryPunctuation: Set<UnicodeScalar> = apostrophes.union([hyphen])

    /// Whether the scalar is punctuation that can close a word in running text:
    /// terminal punctuation, a closing bracket or quote, or any quotation mark.
    /// Read from Unicode properties so it holds for every script's punctuation.
    public static func isClosingPunctuation(_ scalar: UnicodeScalar) -> Bool {
        let properties = scalar.properties
        return properties.isTerminalPunctuation
            || properties.isQuotationMark
            || [.closePunctuation, .finalPunctuation].contains(properties.generalCategory)
    }

    /// Whether the scalar is punctuation that can open a word in running text:
    /// an opening bracket or quote, or any quotation mark. The mirror of
    /// `isClosingPunctuation`.
    public static func isOpeningPunctuation(_ scalar: UnicodeScalar) -> Bool {
        let properties = scalar.properties
        return properties.isQuotationMark
            || [.openPunctuation, .initialPunctuation].contains(properties.generalCategory)
    }

    /// Characters that join a word when something word-like precedes them, and
    /// end it when nothing does — the apostrophe's rule, applied to the rest of
    /// the punctuation that appears INSIDE identifiers rather than between words.
    ///
    /// Handing the trie a fragment is what makes a word untypeable: with the
    /// hyphen read as a boundary, `well-know|` asks for completions of `know`,
    /// so the correction fires on half the word and there is no way to type the
    /// whole of it. These characters have the same shape as the apostrophe —
    /// medial in `well-known` and `snake_case`, but a bullet or a separator when
    /// they lead — so they take the same position-dependent treatment rather
    /// than joining `wordCharacters`, which cannot see position.
    ///
    /// `#` and `$` are here for tags and identifiers (`#shavian`, `$total`),
    /// where the sigil leads and so is correctly excluded by the leading rule;
    /// what it buys is that a sigil no longer TRUNCATES the word that follows.
    public static let wordInternalPunctuation: Set<UnicodeScalar> = entryPunctuation.union([
        "\u{005F}",  // low line (underscore)
        "\u{0023}",  // number sign
        "\u{0024}",  // dollar sign
    ])

    /// Non-alphanumeric characters that count as part of a word. The word joiner
    /// is here because it is the second scalar of the acrophony marker `⸰⁠`:
    /// treating it as a boundary would split a typed acronym at its own marker,
    /// so the letters would be looked up with the marker silently discarded.
    public static let wordCharacters: Set<UnicodeScalar> = [namerDot, acrophonyDot, wordJoiner]

    /// The Unicode Shavian block (U+10450…U+1047F) — the core Shavian letters.
    /// The word dots above live outside this block and can co-occur with Latin,
    /// so they are deliberately excluded from letter detection.
    public static let letterRange: ClosedRange<UInt32> = 0x10450...0x1047F

    /// Whether the scalar is a core Shavian letter (in the Shavian Unicode block).
    /// Excludes the word dots, which are not script-discriminating on their own.
    public static func isShavianLetter(_ scalar: UnicodeScalar) -> Bool {
        letterRange.contains(scalar.value)
    }

    /// Whether the scalar is a word character (alphanumeric or a Shavian word dot).
    public static func isWordCharacter(_ scalar: UnicodeScalar) -> Bool {
        isAlphanumeric(scalar) || wordCharacters.contains(scalar)
    }

    /// A letter, digit or the mark of one: `CharacterSet.alphanumerics` less the
    /// text presentation selector.
    public static func isAlphanumeric(_ scalar: UnicodeScalar) -> Bool {
        scalar != textPresentationSelector && CharacterSet.alphanumerics.contains(scalar)
    }

    /// `scalars` less any text presentation selector, which changes how a
    /// symbol is drawn, not what it is.
    public static func ignoringTextPresentation<Scalars: Sequence>(
        _ scalars: Scalars
    ) -> [UnicodeScalar] where Scalars.Element == UnicodeScalar {
        scalars.filter { $0 != textPresentationSelector }
    }

    /// How many trailing scalars of `beforeCaret` form the word-so-far, under
    /// `isWordCharacter` plus the position-dependent apostrophe rule.
    ///
    /// The single backward scan the suggestion provider's span, its URL guard
    /// and its bigram prior share, so the strip cannot disagree with itself
    /// about where the word starts.
    ///
    /// `wordInternalPunctuation` joins the word in every position except leading,
    /// covering the medial contraction ("don't"), the trailing possessive ("dogs'"),
    /// the moment mid-typing when the mark is typed but its final letters are not
    /// ("don'|", "well-|"), and compound or identifier forms ("well-known",
    /// "snake_case", "#shavian").
    ///
    /// LEADING marks are excluded. An apostrophe there is indistinguishable from an
    /// opening single quote — one ASCII scalar serves both roles — and `'twas` is
    /// vanishingly rare beside `'hello`; a leading hyphen is a bullet or a dash, and
    /// a leading `#`/`$` is a sigil. Including them would swallow the opening mark
    /// into every quoted or listed word.
    ///
    /// A CLOSING quote (`hello'|`) is therefore read as word-internal, because the
    /// possessive and the mid-typed contraction are frequent. This is the word a
    /// suggestion COMPLETES; a caller reading the word as finished must tell a
    /// closing quote from a possessive itself, which takes a dictionary.
    public static func wordStartOffset(
        in beforeCaret: String.UnicodeScalarView,
        isWordCharacter: (UnicodeScalar) -> Bool = isWordCharacter
    ) -> Int {
        var offset = 0
        var index = beforeCaret.endIndex

        while index > beforeCaret.startIndex {
            let previous = beforeCaret.index(before: index)
            let scalar = beforeCaret[previous]

            if isWordCharacter(scalar) {
                offset += 1
                index = previous
                continue
            }

            // Non-leading only: these extend the word solely when a word
            // character stands to their left.
            guard wordInternalPunctuation.contains(scalar),
                  previous > beforeCaret.startIndex,
                  isWordCharacter(beforeCaret[beforeCaret.index(before: previous)])
            else { break }

            offset += 1
            index = previous
        }

        return offset
    }

    /// The namer marker as typed and stored: a bare `·`.
    public static let namerMarker = String(namerDot)

    /// The acrophony marker as typed and stored: `⸰` glued by a word joiner.
    public static let acrophonyMarker = String(acrophonyDot) + String(wordJoiner)
}
