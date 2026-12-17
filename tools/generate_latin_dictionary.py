#!/usr/bin/env python3
"""
Generate the Latin autocomplete dictionary from readlex data.

The dictionary contains correct words only. Spelling correction is applied
live at query time (LatinSpellingCorrectionRules + the correction walk), so
no misspelling->correction entries are pre-baked here — mirroring the
Shavian pipeline (generate_shavian_dictionary.py).

Creates three files:
1. tools/latin-word-frequencies.txt - word<TAB>frequency, both dialects (reference)
2. Resources/latin-{gb,us}-dictionary.txt - word<TAB>word<TAB>frequency<TAB>pos

A dialect's dictionary leaves out the other dialect's spellings (`color` in
GB, `colour` in US), as transatlantic_spelling decides them.
"""

import json
import sys
from pathlib import Path

import inflection_rules
import pos_column
from transatlantic_spelling import DIALECTS, readlex_spellings

def latin_surface_of(entry) -> str:
    """The canonically cased Latin surface for one readlex entry, or None for an
    entry this dictionary does not spell.

    ReadLex stores every Latn field in lowercase, so casing is reconstructed
    here: proper nouns (NP) are capitalized, and the single always-capitalized
    non-proper-noun — the pronoun "I" (POS PNP) — is special-cased. Single
    letter-as-symbol entries (ZZ0: "b", "x", ...) are dropped — they are not
    words, and the lowercase ZZ0 "i" would otherwise sit on the same trie key
    as the pronoun's canonical capital. That leaves exactly two one-letter
    words: the article "a" (AT0) and the pronoun "I".
    """
    raw_latin = entry.get("Latn", "").strip()
    latin = raw_latin.lower()
    pos = entry.get("pos", "")

    if not latin or latin.startswith("'"):
        return None

    # Take the casing from the SOURCE rather than inferring it from the part of
    # speech. Promoting only PNP looked right — the pronoun is the word one
    # means — but readlex spells "I" capitalised across ITJ, NN1, UNC and CRD
    # too, and those all carry the higher frequency (27,086,011 against PNP's
    # 26,723,299). Lowercasing them first produced a lowercase "i" entry that
    # OUTRANKED the promoted "I", so typing "i" resolved to itself and was never
    # capitalised. The source already knows the canonical casing; asking it is
    # both simpler and right.
    if len(latin) == 1:
        if pos == "ZZ0":
            return None
        if raw_latin.isupper():
            return raw_latin

    if pos.startswith('NP'):
        return latin.capitalize()
    return latin


def record_reading_frequency(frequency_by_reading, latin, reading, freq):
    """Record `reading`'s count, refusing a second entry that disagrees.

    Entries sharing a Latin spelling and reading are its pronunciations
    (`lead` /led/, /liːd/), and readlex gives each the spelling's whole count
    rather than a share of it, so they must agree. Once readlex splits such
    counts, neither a max nor a sum is right without a decision, so the build
    stops rather than silently under- or over-count the reading.
    """
    recorded = frequency_by_reading.setdefault(reading, freq)
    if recorded != freq:
        raise ValueError(
            f"Latin {latin!r} {reading}: readlex entries carry different "
            f"counts ({recorded} and {freq}) — decide how a reading's "
            f"pronunciations combine before regenerating"
        )


def latin_words(data: dict, suppressed_slots: dict, is_spelled) -> dict:
    """The Latin words of readlex that `is_spelled(latin)` admits.

    Returns: dict mapping each canonically cased word to
    (frequency, {pos_column.Reading: frequency})
    """
    frequency_by_reading_by_word = {}

    for entries in data.values():
        for entry in entries:
            latin = latin_surface_of(entry)
            if latin is None or not is_spelled(latin):
                continue
            freq = entry.get("freq", 0)

            reading = inflection_rules.reading_for(entry, suppressed_slots)
            record_reading_frequency(
                frequency_by_reading_by_word.setdefault(latin, {}),
                latin, reading, freq,
            )

    return {
        word: (max(frequency_by_reading.values()), frequency_by_reading)
        for word, frequency_by_reading in frequency_by_reading_by_word.items()
    }

def readings_by_surface(data: dict) -> dict:
    """Each Latin surface's readings, as (part of speech, lemma) pairs."""
    readings = {}
    for entries in data.values():
        for entry in entries:
            latin = latin_surface_of(entry)
            if latin is not None:
                readings.setdefault(latin, []).append(
                    (entry.get("pos", ""), entry["lemma"]["Latn"]))
    return readings


def spelled_in(dialect: str, spellings, readings: dict):
    """Whether a surface is spelled in `dialect`: a name always is, and any
    other word unless it is the other dialect's spelling of a word."""
    def is_spelled(latin):
        return (any(pos_column.is_proper_noun(pos) for pos, _ in readings[latin])
                or not spellings.is_foreign_surface(
                    latin, [lemma for _, lemma in readings[latin]], dialect))
    return is_spelled


def load_readlex(readlex_path: Path) -> tuple:
    """Every Latin word of readlex, and each dialect's words, as `latin_words`
    maps them."""
    print(f"Loading {readlex_path}...")
    with open(readlex_path) as f:
        data = json.load(f)
    # Derived before the flattening in latin_words, which drops the lemma
    # links the suppression signal lives in.
    suppressed_slots = inflection_rules.suppressed_slots_by_lemma(
        data, inflection_rules.load_suffix_rules("latin"), latin_surface_of
    )
    print(f"   {len(suppressed_slots)} readings carry an attested irregular "
          f"inflection")
    spellings = readlex_spellings(data)
    readings = readings_by_surface(data)
    every_word = latin_words(data, suppressed_slots, lambda latin: True)
    words_by_dialect = {
        dialect: latin_words(data, suppressed_slots,
                             spelled_in(dialect, spellings, readings))
        for dialect in DIALECTS
    }
    return every_word, words_by_dialect


def write_word_frequencies(entries: dict, output_path: Path):
    """Write word-frequencies.txt file.

    Reference output only — nothing generates from it, so it carries no parts
    of speech; the Latin dictionary is built from readlex directly.
    """
    print(f"Writing {output_path}...")

    # Sort by frequency descending
    sorted_words = sorted(entries.items(), key=lambda x: x[1][0], reverse=True)

    with open(output_path, 'w', encoding='utf-8') as f:
        for word, (freq, _) in sorted_words:
            f.write(f"{word}\t{freq}\n")

    print(f"✅ Wrote {len(sorted_words)} word frequencies")

def write_dictionary(entries: dict, output_path: Path):
    """Write the dictionary file in TSV format (word == correction)."""
    print(f"Writing {output_path}...")

    # Every correct word is its own correction; sort alphabetically by word for
    # efficient Trie insertion (the builder uses sorted order for single-pass
    # depth-first traversal).
    rows = sorted(
        (word, word, freq, pos_column.format_readings(frequency_by_reading))
        for word, (freq, frequency_by_reading) in entries.items()
    )

    with open(output_path, 'w', encoding='utf-8') as f:
        for word, correct, freq, tags in rows:
            f.write(f"{word}\t{correct}\t{freq}\t{tags}\n")

    print(f"✅ Wrote {len(rows)} correct word entries")

def main():
    # Paths
    script_dir = Path(__file__).parent
    # The pinned submodule, not a home-directory checkout: readlex is an input
    # this repo versions, so the build must not depend on where a particular
    # machine happens to have cloned it.
    readlex_path = (
        script_dir.parent / "external" / "shaw-spell-data" / "readlex.json"
    )
    output_dir = script_dir.parent / "Resources"

    if not readlex_path.exists():
        print(f"❌ Error: {readlex_path} not found")
        print("   The shaw-spell-data submodule is not initialised. Run, from")
        print("   the repository root:")
        print("   git submodule update --init external/shaw-spell-data")
        sys.exit(1)

    output_dir.mkdir(parents=True, exist_ok=True)

    every_word, words_by_dialect = load_readlex(readlex_path)
    write_word_frequencies(every_word, script_dir / "latin-word-frequencies.txt")
    for dialect, words in words_by_dialect.items():
        print(f"   {dialect}: {len(every_word) - len(words)} of "
              f"{len(every_word)} words are the other dialect's spelling")
        write_dictionary(words, output_dir / f"latin-{dialect}-dictionary.txt")

    print("\n✅ Latin dictionary generation complete!")

if __name__ == "__main__":
    main()
