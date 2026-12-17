#!/usr/bin/env python3
"""Regression tests for the word-frequency file format shared by the two
generation stages.

THE DEFECT THIS PINS. `generate_dictionary.py` wrote `word<SPACE>frequency`
while a headword may itself contain spaces — readlex carries 662 multi-word
Shavian entries (602 distinct forms) such as `𐑩 𐑤𐑪𐑑` (a lot) and
`𐑱 𐑐𐑮𐑲𐑹𐑲` (a priori). `generate_shavian_dictionary.py` then split on that
space and kept only lines yielding exactly two fields, so every multi-word
phrase was discarded in silence. Zero space-bearing entries had ever reached a
shipped Shavian dictionary, against 599 in Latin, whose frequency file has
always been tab-separated.

The fix is the delimiter, not a special case for multi-word lines: a TAB cannot
occur inside a headword, so the format is unambiguous and the parse is total.

Run: python3 tools/test_word_frequency_roundtrip.py
"""

import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

from generate_shavian_dictionary import load_words

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def frequency_of(words, word):
    """The frequency from a `load_words` entry, which pairs it with pos tags."""
    return words[word][0]


def write_frequency_file(lines):
    handle = tempfile.NamedTemporaryFile(
        mode="w", suffix=".txt", delete=False, encoding="utf-8"
    )
    handle.write("".join(lines))
    handle.close()
    return Path(handle.name)


def test_multi_word_headwords_survive():
    """The headline case: a phrase with spaces must parse, in both scripts."""
    path = write_frequency_file([
        "𐑞\t47501567\tAT0:47501567\n",
        "𐑩 𐑤𐑪𐑑\t0\tAV0:0\n",         # a lot
        "𐑱 𐑐𐑮𐑲𐑹𐑲\t0\tAJ0:0\n",       # a priori
        "𐑩 𐑜𐑮𐑱𐑑 𐑛𐑰𐑤\t0\tAV0:0\n",   # a great deal -- THREE words
        "a lot\t0\tAV0:0\n",            # Latin, same shape
        "Ashby de la zouch\t0\tNP0:0\n",  # Latin, four words
    ])
    words = load_words(path)
    path.unlink()

    check(len(words) == 6, f"all 6 lines parsed (got {len(words)})")
    check("𐑩 𐑤𐑪𐑑" in words, "Shavian two-word phrase 𐑩 𐑤𐑪𐑑 survives")
    check("𐑱 𐑐𐑮𐑲𐑹𐑲" in words, "Shavian a priori 𐑱 𐑐𐑮𐑲𐑹𐑲 survives")
    check("𐑩 𐑜𐑮𐑱𐑑 𐑛𐑰𐑤" in words, "Shavian three-word phrase survives")
    check("a lot" in words, "Latin two-word phrase survives")
    check("Ashby de la zouch" in words, "Latin four-word phrase survives")
    check(frequency_of(words, "𐑞") == 47501567,
          "single-word frequency still read correctly")


def test_frequency_values_are_not_corrupted_by_the_split():
    """The frequency is the field AFTER the first tab, whatever precedes it."""
    path = write_frequency_file([
        "𐑩 𐑤𐑪𐑑\t12345\tAV0:12345\n",
        "𐑞\t7\tAT0:7\n",
    ])
    words = load_words(path)
    path.unlink()
    check(frequency_of(words, "𐑩 𐑤𐑪𐑑") == 12345,
          "multi-word headword keeps its own frequency")
    check(frequency_of(words, "𐑞") == 7,
          "single-word headword keeps its own frequency")


def test_space_separated_line_is_rejected_loudly():
    """A space-separated line is the OLD format. It must raise, not be skipped:
    silently dropping unparseable lines is what hid this defect."""
    path = write_frequency_file(["𐑩 𐑤𐑪𐑑 0\n"])
    try:
        load_words(path)
        check(False, "space-separated line raises ValueError")
    except ValueError as error:
        check("expected 'word<TAB>frequency<TAB>pos'" in str(error),
              "space-separated line raises a ValueError naming the format")
    finally:
        path.unlink()


def test_generated_files_are_tab_separated_and_carry_phrases():
    """End-to-end over the real generated artefacts, when present."""
    for variant in ("shavian-gb", "shavian-us"):
        path = SCRIPT_DIR / f"{variant}-word-frequencies.txt"
        if not path.exists():
            print(f"  skip {variant}-word-frequencies.txt not generated")
            continue
        words = load_words(path)
        phrases = [word for word in words if " " in word]
        check(len(phrases) > 0,
              f"{variant} frequency file carries multi-word phrases ({len(phrases)})")

    resources = SCRIPT_DIR.parent / "Resources"
    for variant in ("shavian-gb", "shavian-us"):
        path = resources / f"{variant}-dictionary.txt"
        if not path.exists():
            print(f"  skip {variant}-dictionary.txt not generated")
            continue
        phrases = [
            line.split("\t")[0]
            for line in path.read_text(encoding="utf-8").splitlines()
            if " " in line.split("\t")[0]
        ]
        check(len(phrases) > 0,
              f"{variant} SHIPPED dictionary carries multi-word phrases ({len(phrases)})")


def main():
    for test in (
        test_multi_word_headwords_survive,
        test_frequency_values_are_not_corrupted_by_the_split,
        test_space_separated_line_is_rejected_loudly,
        test_generated_files_are_tab_separated_and_carry_phrases,
    ):
        print(f"\n{test.__name__}:")
        test()

    print()
    if FAILURES:
        print(f"❌ {len(FAILURES)} check(s) failed")
        return 1
    print("✅ all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
