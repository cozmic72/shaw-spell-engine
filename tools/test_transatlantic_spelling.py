#!/usr/bin/env python3
"""Regression tests for which British and American spellings pair.

Run: python3 tools/test_transatlantic_spelling.py
"""

import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

from transatlantic_spelling import TransatlanticSpellings

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


SPELLINGS = TransatlanticSpellings([
    "colour", "color", "colours", "colors", "colour-blind", "color-blind",
    "colourful", "colorful", "motor", "for", "four", "prize", "prise",
    "metre", "meter", "practise", "practice", "centre", "center", "centred",
    "centered", "travelling", "traveling", "timbre", "timber", "timbres",
    "timbers", "due", "dues", "analyses", "analyzes", "instalment",
    "installment",
], extra_pairs={("practise", "practice"), ("instalment", "installment")})


def test_an_american_spelling_is_foreign_in_the_british_dictionary():
    check(SPELLINGS.home_spellings("color", "gb") == ["colour"], "color is British colour")
    check(SPELLINGS.home_spellings("colour", "us") == ["color"], "colour is American color")
    check(SPELLINGS.home_spellings("colour", "gb") == [], "colour is at home in GB")
    check(SPELLINGS.counterparts("colour", "gb") == ["color"], "GB colour names color")


def test_compounds_and_derivations_pair_like_their_stems():
    check(SPELLINGS.home_spellings("color-blind", "gb") == ["colour-blind"],
          "color-blind is British colour-blind")
    check(SPELLINGS.home_spellings("colorful", "gb") == ["colourful"],
          "colorful is British colourful")
    check(SPELLINGS.home_spellings("centered", "gb") == ["centred"],
          "centered is British centred")


def test_only_the_fully_american_spelling_pairs():
    spellings = TransatlanticSpellings(
        ["anaesthetise", "anaesthetize", "anesthetise", "anesthetize"], extra_pairs=())
    check(spellings.counterparts("anaesthetise", "gb") == ["anesthetize"],
          "anaesthetise names anesthetize, not the half-way spellings")


def test_words_that_merely_contain_the_letters_do_not_pair():
    for word in ("motor", "for", "four", "prize", "prise", "timber"):
        check(SPELLINGS.home_spellings(word, "gb") == []
              and SPELLINGS.home_spellings(word, "us") == [],
              f"{word} is foreign in neither dictionary")


def test_the_exceptions_list_decides_what_the_rules_cannot():
    check(SPELLINGS.home_spellings("practise", "us") == ["practice"],
          "practise is the British spelling of the American practice")
    check(SPELLINGS.home_spellings("practice", "gb") == [],
          "practice, the noun, stays in the British dictionary")
    check(SPELLINGS.home_spellings("meter", "gb") == [],
          "meter, the instrument, stays in the British dictionary")
    check(SPELLINGS.home_spellings("metre", "us") == ["meter"],
          "metre is still British in the American dictionary")


def test_an_exception_naming_an_absent_word_fails_the_build():
    try:
        TransatlanticSpellings(["practise"], extra_pairs={("practise", "practice")})
    except ValueError as error:
        check("practice" in str(error), "the missing word is named")
    else:
        check(False, "an exception pair readlex cannot spell is refused")


def main():
    tests = [value for name, value in sorted(globals().items())
             if name.startswith("test_") and callable(value)]
    for test in tests:
        print(test.__name__)
        test()
    if FAILURES:
        print(f"\n{len(FAILURES)} failure(s)")
        sys.exit(1)
    print(f"\nAll {len(tests)} tests passed")


if __name__ == "__main__":
    main()
