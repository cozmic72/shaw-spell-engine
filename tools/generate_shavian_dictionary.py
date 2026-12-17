#!/usr/bin/env python3
"""
Generate Shavian autocomplete dictionaries from word frequencies.
Generates dictionaries for the British and American variants.

The dictionary contains correct words only. Spelling correction is applied
live at query time, so no misspelling->correction entries are pre-baked here.
"""

from pathlib import Path

import pos_column

SCRIPT_DIR = Path(__file__).parent
RESOURCES_DIR = SCRIPT_DIR.parent / "Resources"

# Variants to generate
VARIANTS = ['shavian-gb', 'shavian-us']

def load_words(words_path):
    """Load a TAB-separated `headword<TAB>frequency<TAB>pos` file.

    Split on TAB, not space: a headword may itself contain spaces (readlex
    carries 580 multi-word phrases such as `𐑱 𐑐𐑮𐑦𐑹𐑦`). Splitting on space
    made every one of them parse to 3+ fields, and the old `len(parts) == 2`
    guard then dropped them silently — no multi-word entry had ever reached a
    shipped Shavian dictionary.

    Only the trailing newline is stripped, so a headword keeps any leading or
    trailing space the source defines; `strip()` on the whole line would
    silently alter the key.

    A malformed line raises rather than being skipped: this file is generated
    by generate_dictionary.py, so a line that does not parse means the two
    scripts disagree about the format, and dropping it quietly is what hid this
    defect in the first place.

    Returns: dict mapping each headword to
    (frequency, {pos_column.Reading: frequency})
    """
    words = {}
    with open(words_path, 'r', encoding='utf-8') as f:
        for line_number, line in enumerate(f, start=1):
            line = line.rstrip('\n')
            if not line:
                continue
            fields = line.split('\t')
            if len(fields) != 3:
                raise ValueError(
                    f"{words_path}:{line_number}: expected "
                    f"'word<TAB>frequency<TAB>pos', got {line!r}. "
                    f"Regenerate it with generate_dictionary.py."
                )
            word, frequency, column = fields
            words[word] = (int(frequency), pos_column.parse_readings(
                column, words_path, line_number
            ))
    return words

def write_dictionary(output_path, words):
    """Write `load_words`' entries in TSV format, every correct word its own
    correction, sorted by word: the trie builder relies on sorted order for
    single-pass depth-first insertion."""
    output_path.parent.mkdir(parents=True, exist_ok=True)

    with open(output_path, 'w', encoding='utf-8') as f:
        for word in sorted(words):
            freq, frequency_by_reading = words[word]
            tags = pos_column.format_readings(frequency_by_reading)
            f.write(f"{word}\t{word}\t{freq}\t{tags}\n")

def main():
    # Process each variant
    for variant_id in VARIANTS:
        print(f"{'='*60}")
        print(f"Processing {variant_id}")
        print(f"{'='*60}")

        # Load word frequencies for this variant (already has namer dots for proper nouns)
        words_path = SCRIPT_DIR / f"{variant_id}-word-frequencies.txt"
        print(f"Loading words from: {words_path}")
        words = load_words(words_path)
        print(f"Loaded {len(words)} words")

        # Write dictionary file to Resources/
        output_path = RESOURCES_DIR / f"{variant_id}-dictionary.txt"
        print(f"Writing {len(words)} entries to: {output_path}")
        write_dictionary(output_path, words)

        print(f"\nStatistics for {variant_id}:")
        print(f"  Correct words: {len(words)}")
        print()

    print(f"{'='*60}")
    print("All variant dictionaries generated successfully!")
    print(f"{'='*60}")

if __name__ == '__main__':
    main()
