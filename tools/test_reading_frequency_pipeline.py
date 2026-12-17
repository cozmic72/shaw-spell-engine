#!/usr/bin/env python3
"""Regression tests for a reading's own frequency surviving generation.

A generated inflection is priced from the stem READING it inflects, not from
the surface, whose count aggregates every reading. So a homograph's readings
must reach the trie builder with readlex's count for each, not the surface's
copied onto all of them. Each test runs the real generator and the real loader
on readlex and compares against readlex's own entries.

Run: python3 tools/test_reading_frequency_pipeline.py
"""

import json
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import build_trie
import generate_dictionary
import generate_latin_dictionary
import generate_shavian_dictionary
import pos_column
from pos_column import Reading

READLEX_PATH = generate_dictionary.READLEX_PATH

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def readlex_frequency(readlex, field, spelling, pos):
    """Readlex's count for the one entry spelling `spelling` under `pos`."""
    [frequency] = {
        entry["freq"]
        for entries in readlex.values() for entry in entries
        if entry.get(field) == spelling and entry["pos"] == pos
    }
    return frequency


def temporary_path():
    handle = tempfile.NamedTemporaryFile(suffix=".txt", delete=False)
    handle.close()
    return Path(handle.name)


def test_latin_homograph_survives_generate_to_load(readlex):
    """`lead` is counted apart as an adjective and as a noun; the surface
    carries the largest of its readings, and each reading keeps its own."""
    noun = readlex_frequency(readlex, "Latn", "lead", "NN1")
    adjective = readlex_frequency(readlex, "Latn", "lead", "AJ0")
    check(noun != adjective,
          f"readlex gives `lead` NN1 ({noun}) and AJ0 ({adjective}) "
          f"different counts, so the test can tell them apart")

    entries, _ = generate_latin_dictionary.load_readlex(READLEX_PATH)
    path = temporary_path()
    generate_latin_dictionary.write_dictionary({"lead": entries["lead"]}, path)
    [(surface, surface_frequency, frequency_by_reading, _)] = (
        build_trie.load_entries(path, "gb")
    )
    path.unlink()

    largest = max(
        entry["freq"] for entries in readlex.values() for entry in entries
        if entry.get("Latn") == "lead"
    )
    check(surface_frequency == largest,
          f"the surface `lead` keeps the maximum of its readings "
          f"({surface_frequency} == {largest})")
    check(frequency_by_reading.get(Reading("NN1")) == noun,
          f"the NN1 reading loads with its own count "
          f"({frequency_by_reading.get(Reading('NN1'))} == {noun})")
    check(frequency_by_reading.get(Reading("AJ0")) == adjective,
          f"the AJ0 reading loads with its own count "
          f"({frequency_by_reading.get(Reading('AJ0'))} == {adjective})")


def test_shavian_homograph_survives_generate_to_load(readlex):
    """`𐑣𐑺` spells `hair` and `hare` (NN1) and `Herr`, whose attested
    `Herren` suppresses its plural. The two NN1 readings differ only in that
    suppression, and must not share a count."""
    hair = readlex_frequency(readlex, "Latn", "hair", "NN1")
    hare = readlex_frequency(readlex, "Latn", "hare", "NN1")
    herr = readlex_frequency(readlex, "Latn", "herr", "NN1")

    word_entries = generate_dictionary.extract_variant_words(readlex, "RRP")
    frequency_path = temporary_path()
    generate_dictionary.write_word_frequencies(
        frequency_path, [("𐑣𐑺", word_entries["𐑣𐑺"])]
    )
    words = generate_shavian_dictionary.load_words(frequency_path)
    frequency_path.unlink()
    dictionary_path = temporary_path()
    generate_shavian_dictionary.write_dictionary(dictionary_path, words)
    [(_, surface_frequency, frequency_by_reading, _)] = (
        build_trie.load_entries(dictionary_path, "gb")
    )
    dictionary_path.unlink()

    plain_noun = frequency_by_reading.get(Reading("NN1"))
    suppressing_noun = frequency_by_reading.get(
        Reading("NN1", frozenset({"NN2"}))
    )
    check(plain_noun == hair + hare,
          f"`hair` and `hare` share the NN1 reading and sum "
          f"({plain_noun} == {hair} + {hare})")
    check(suppressing_noun == herr,
          f"`Herr`'s NN2-suppressing NN1 reading keeps its own count "
          f"({suppressing_noun} == {herr})")
    check(surface_frequency == sum(frequency_by_reading.values()),
          f"the surface `𐑣𐑺` keeps the sum of its readings "
          f"({surface_frequency})")


def resolve_readings(rows_by_dialect):
    """`resolve_dialect_frequencies` over one-row dictionaries, one per dialect,
    each row `{Reading: frequency}` for the surface `w`."""
    directory = Path(tempfile.mkdtemp())
    sources = []
    for dialect, frequency_by_reading in rows_by_dialect.items():
        filename = f"dialect-{dialect}.txt"
        column = pos_column.format_readings(frequency_by_reading)
        surface_frequency = sum(frequency_by_reading.values())
        (directory / filename).write_text(
            f"w\tw\t{surface_frequency}\t{column}\n", encoding="utf-8"
        )
        sources.append((dialect, filename))
    resources = build_trie.RESOURCES_DIR
    build_trie.RESOURCES_DIR = directory
    try:
        _, readings_by_surface = build_trie.resolve_dialect_frequencies(sources)
    finally:
        build_trie.RESOURCES_DIR = resources
    return readings_by_surface["w"]


def test_reading_spelled_in_one_dialect_keeps_that_dialect(_readlex):
    """A reading only one dialect's dictionary carries is that dialect's, not
    universal; a reading every dialect shares at one count collapses."""
    readings = resolve_readings({
        build_trie.DIALECT_GB: {Reading("NN1"): 40, Reading("VVB"): 7},
        build_trie.DIALECT_US: {Reading("NN1"): 40},
    })
    check(readings.get(Reading("VVB")) == {build_trie.DIALECT_GB: 7},
          f"a GB-only reading resolves to GB alone "
          f"(got {readings.get(Reading('VVB'))})")
    check(readings.get(Reading("NN1")) == {build_trie.DIALECT_UNIVERSAL: 40},
          f"a reading shared at one count collapses to universal "
          f"(got {readings.get(Reading('NN1'))})")


def test_reading_counted_differently_per_dialect_keeps_each(_readlex):
    """A reading both dialects carry at different counts keeps both."""
    readings = resolve_readings({
        build_trie.DIALECT_GB: {Reading("NN1"): 40},
        build_trie.DIALECT_US: {Reading("NN1"): 55},
    })
    expected = {build_trie.DIALECT_GB: 40, build_trie.DIALECT_US: 55}
    check(readings.get(Reading("NN1")) == expected,
          f"divergent counts stay per dialect "
          f"(got {readings.get(Reading('NN1'))})")


def test_latin_reading_with_disagreeing_entries_is_refused(_readlex):
    """Two entries of one Latin reading must agree; the first that does not
    stops the build instead of being maxed or summed away."""
    frequency_by_reading = {}
    generate_latin_dictionary.record_reading_frequency(
        frequency_by_reading, "lead", Reading("NN1"), 9729)
    generate_latin_dictionary.record_reading_frequency(
        frequency_by_reading, "lead", Reading("NN1"), 9729)
    check(frequency_by_reading == {Reading("NN1"): 9729},
          "agreeing entries record the reading's count once")
    try:
        generate_latin_dictionary.record_reading_frequency(
            frequency_by_reading, "lead", Reading("NN1"), 4000)
    except ValueError as error:
        check("different counts" in str(error),
              "disagreeing entries raise, naming the different counts")
    else:
        check(False, "disagreeing entries raise — no raise")


def main():
    with open(READLEX_PATH, encoding="utf-8") as handle:
        readlex = json.load(handle)
    for test in (
        test_latin_homograph_survives_generate_to_load,
        test_shavian_homograph_survives_generate_to_load,
        test_reading_spelled_in_one_dialect_keeps_that_dialect,
        test_reading_counted_differently_per_dialect_keeps_each,
        test_latin_reading_with_disagreeing_entries_is_refused,
    ):
        print(f"\n{test.__name__}:")
        test(readlex)

    print()
    if FAILURES:
        print(f"❌ {len(FAILURES)} check(s) failed")
        return 1
    print("✅ all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
