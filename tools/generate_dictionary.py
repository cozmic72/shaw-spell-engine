#!/usr/bin/env python3
"""
Generate word-frequencies.txt from ReadLex dictionary for multiple variants.

Extracts spelling variants from ReadLex and creates word frequency files
for British (RRP) and American (GenAm) spellings.
"""

import json
import sys
from pathlib import Path

import inflection_rules
import pos_column

SCRIPT_DIR = Path(__file__).parent
# The pinned submodule, not a home-directory checkout: readlex is an input this
# repo versions, so the build must not depend on where a particular machine
# happens to have cloned it.
READLEX_PATH = SCRIPT_DIR.parent / "external" / "shaw-spell-data" / "readlex.json"
TOOLS_DIR = SCRIPT_DIR  # tools/ directory

# Variant configurations
VARIANTS = {
    'shavian-gb': {
        'name': 'British (RRP)',
        'accent': 'RRP',
    },
    'shavian-us': {
        'name': 'American (GenAm)',
        'accent': 'GenAm',
    },
}

BASE_ACCENT = 'RRP'
VARIANT_TIEBREAK = 1

NAMER_DOT = '\u00B7'      # Middle dot ·
ACROPHONY_DOT = '\u2E30'  # Acrophony dot ⸰ — already prefixes acronym proper nouns


def shavian_surface_of(entry):
    """The dotted Shavian surface for one readlex entry, or None for an entry
    carrying no Shavian spelling.

    The namer dot marks a proper noun, UNLESS the ReadLex spelling already
    starts with the acrophony dot: those are acronym proper nouns already marked
    with the valid ‘⸰’ prefix, and prepending the namer dot would produce the
    invalid combined ‘·⸰’ prefix.
    """
    shaw = entry.get('Shaw')
    if not shaw:
        return None
    if entry.get('pos', '').startswith('NP') and not shaw.startswith(ACROPHONY_DOT):
        return NAMER_DOT + shaw
    return shaw


def word_of(entry):
    """The word one readlex entry spells: its Latin and its part of speech."""
    return entry['Latn'].lower(), entry['pos']


def entries_spelt_in(accent, entries):
    """One headword's `entries` spelt in `accent`, and the base accent's for
    each word `accent` spells none of.

    readlex files every form of a lemma under one headword, and an accent's
    entries are exceptions to the base: American `was` says nothing of `is`.
    """
    own_words = {
        word_of(entry) for entry in entries
        if inflection_rules.accent(entry) == accent
    }
    return [
        entry for entry in entries
        if inflection_rules.accent(entry) == accent
        or (inflection_rules.accent(entry) == BASE_ACCENT
            and word_of(entry) not in own_words)
    ]


def extract_variant_words(readlex, accent):
    """
    Extract the words spelt in `accent`, falling back, word by word, to the
    base accent where `accent` spells none. A variant spelling (`RRPVar`,
    `GenAmVar`) is spelt in its accent like any other.

    Proper nouns (NP) get namer dots added directly to their spelling.

    Returns: dict mapping each word (with namer dots for proper nouns) to
    (frequency, {pos_column.Reading: frequency})
    """
    count_by_latin_by_reading_by_word = {}
    unflagged_words = set()

    # Derived before the flattening below, which drops the lemma links the
    # suppression signal lives in.
    suppressed_slots = inflection_rules.suppressed_slots_by_lemma(
        readlex, inflection_rules.load_suffix_rules("shavian"),
        shavian_surface_of
    )

    for entries in readlex.values():
        for entry in entries_spelt_in(accent, entries):
            shaw = shavian_surface_of(entry)
            if shaw is None:
                continue
            if not inflection_rules.is_variant(entry):
                unflagged_words.add(shaw)

            # A Shavian spelling gathers distinct Latin words (`hair`, `hare`),
            # each counted once even under one reading; readlex repeats a
            # variant record under its canonical's key and under its own. The
            # spelling licenses the grafts of every reading.
            reading = inflection_rules.reading_for(entry, suppressed_slots)
            count_by_latin = count_by_latin_by_reading_by_word.setdefault(
                shaw, {}
            ).setdefault(reading, {})
            latin = word_of(entry)
            count_by_latin[latin] = max(
                count_by_latin.get(latin, 0), entry.get('freq', 0)
            )

    words = {}
    for shaw, count_by_latin_by_reading in (
        count_by_latin_by_reading_by_word.items()
    ):
        frequency_by_reading = {
            reading: sum(count_by_latin.values())
            for reading, count_by_latin in count_by_latin_by_reading.items()
        }
        words[shaw] = (
            word_frequency(frequency_by_reading, shaw in unflagged_words),
            frequency_by_reading,
        )
    return words


def word_frequency(frequency_by_reading, is_unflagged):
    """A variant record carries its canonical's count, so a word spelt only by
    variants ranks one below it: the unflagged spelling wins the tie."""
    frequency = sum(frequency_by_reading.values())
    if is_unflagged:
        return frequency
    return max(0, frequency - VARIANT_TIEBREAK)

def write_word_frequencies(output_path, sorted_words):
    """Write `(word, (frequency, {Reading: frequency}))` pairs in order.

    TAB-separated, not space: a headword may itself contain spaces (readlex
    carries 580 multi-word phrases such as `𐑱 𐑐𐑮𐑦𐑹𐑦`), so a space separator
    is ambiguous with the field's own content and cannot be parsed back. This
    matches generate_latin_dictionary.py, whose frequency file has always been
    tab-separated and whose multi-word entries survive for exactly that reason.
    """
    with open(output_path, 'w', encoding='utf-8') as f:
        for word, (freq, frequency_by_reading) in sorted_words:
            f.write(
                f"{word}\t{freq}\t"
                f"{pos_column.format_readings(frequency_by_reading)}\n"
            )

def main():
    if not READLEX_PATH.exists():
        print(f"❌ Error: {READLEX_PATH} not found")
        print("   The shaw-spell-data submodule is not initialised. Run, from")
        print("   the repository root:")
        print("   git submodule update --init external/shaw-spell-data")
        sys.exit(1)

    # Load ReadLex dictionary
    print(f"Loading ReadLex from: {READLEX_PATH}")
    with open(READLEX_PATH, 'r', encoding='utf-8') as f:
        readlex = json.load(f)

    # Generate word frequencies for each variant
    for variant_id, variant_info in VARIANTS.items():
        print(f"\n{'='*60}")
        print(f"Generating {variant_info['name']} dictionary ({variant_id})")
        print(f"{'='*60}")

        word_entries = extract_variant_words(readlex, variant_info['accent'])

        # Sort by frequency (descending), then alphabetically
        sorted_words = sorted(
            word_entries.items(),
            key=lambda x: (-x[1][0], x[0])
        )

        # Write word-frequencies file to tools/ directory
        freq_output = TOOLS_DIR / f"{variant_id}-word-frequencies.txt"
        print(f"Writing {len(sorted_words)} words to: {freq_output}")
        freq_output.parent.mkdir(parents=True, exist_ok=True)
        write_word_frequencies(freq_output, sorted_words)

        # Print statistics
        print(f"\nStatistics for {variant_id}:")
        print(f"  Total unique words: {len(sorted_words)}")
        if sorted_words:
            print(f"  Highest frequency: {sorted_words[0][1][0]} ({sorted_words[0][0]})")
            print(f"  Words with freq > 0: {sum(1 for _, (f, _) in sorted_words if f > 0)}")
            print(f"  Words with freq = 0: {sum(1 for _, (f, _) in sorted_words if f == 0)}")

            # Show top 10 most frequent words
            print(f"\nTop 10 most frequent words:")
            for i, (word, (freq, _)) in enumerate(sorted_words[:10], 1):
                print(f"  {i:2d}. {word:15s} {freq:8d}")

    print(f"\n{'='*60}")
    print("All variants generated successfully!")
    print(f"{'='*60}")

if __name__ == '__main__':
    main()
