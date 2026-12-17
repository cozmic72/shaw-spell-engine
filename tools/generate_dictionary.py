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
        'var': 'RRP',
    },
    'shavian-us': {
        'name': 'American (GenAm)',
        'var': 'GenAm',
    },
}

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


def extract_variant_words(readlex, variant_code):
    """
    Extract words for a specific variant.
    Falls back to RRP if the variant doesn't exist for a word.

    Proper nouns (NP) get namer dots added directly to their spelling.

    Returns: dict mapping each word (with namer dots for proper nouns) to
    (frequency, {pos_column.Reading: frequency})
    """
    frequency_by_reading_by_word = {}

    # Derived before the flattening below, which drops the lemma links the
    # suppression signal lives in.
    suppressed_slots = inflection_rules.suppressed_slots_by_lemma(
        readlex, inflection_rules.load_suffix_rules("shavian"),
        shavian_surface_of
    )

    for entries in readlex.values():
        # Process ALL entries for this key, not just one
        # This ensures we include all word forms (test, tests, tested, etc.)
        for entry in entries:
            var = entry.get('var', '')

            # Skip if not the variant we want and not RRP fallback
            if var != variant_code and var != 'RRP':
                continue

            # For non-RRP variants, skip RRP entries (we want the specific variant)
            if variant_code != 'RRP' and var == 'RRP':
                # Only use RRP as fallback if no variant_code entries exist
                has_variant = any(e.get('var') == variant_code for e in entries)
                if has_variant:
                    continue

            shaw = shavian_surface_of(entry)
            if shaw is None:
                continue
            freq = entry.get('freq', 0)

            # Summed, not maxed: a Shavian spelling gathers distinct Latin
            # words (`hair`, `hare`), each counted separately, even under one
            # reading. The spelling licenses the grafts of every reading.
            reading = inflection_rules.reading_for(entry, suppressed_slots)
            frequency_by_reading = frequency_by_reading_by_word.setdefault(
                shaw, {}
            )
            frequency_by_reading[reading] = (
                frequency_by_reading.get(reading, 0) + freq
            )

    return {
        shaw: (sum(frequency_by_reading.values()), frequency_by_reading)
        for shaw, frequency_by_reading in frequency_by_reading_by_word.items()
    }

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

        word_entries = extract_variant_words(readlex, variant_info['var'])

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
