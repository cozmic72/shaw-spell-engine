#!/usr/bin/env python3
"""Tests that a dialect's word list accepts the variant spellings of its accent.

A readlex var ending in `Var` (`RRPVar`, `GenAmVar`) is a variation of its
accent, such as the trap-bath 𐑚𐑨𐑔 beside RRP's 𐑚𐑭𐑔. Each dialect accepts
every spelling in its accent, variant or not, under the same base-accent
fallback, and an unflagged spelling outranks an equally counted variant.

Run: python3 tools/test_dialect_variants.py
"""

import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import generate_dictionary

FAILURES = []

BATH, TRAP_BATH = "𐑚𐑭𐑔", "𐑚𐑨𐑔"
DOG, COT_CAUGHT = "𐑛𐑪𐑜", "𐑛𐑷𐑜"
TOMATO_GB, TOMATO_US, TOMATO_US_VARIANT = "𐑑𐑩𐑥𐑭𐑑𐑴", "𐑑𐑩𐑥𐑱𐑑𐑴", "𐑑𐑩𐑥𐑨𐑑𐑴"
PATH, PATH_US_VARIANT = "𐑐𐑭𐑔", "𐑐𐑨𐑔"
RATHER, RATHER_VARIANT = "𐑮𐑭𐑞𐑼", "𐑮𐑨𐑞𐑼"
BE, IS, AM = "𐑚𐑰", "𐑦𐑟", "𐑨𐑥"
WAS_GB, WAS_US = "𐑢𐑪𐑟", "𐑢𐑳𐑟"
COUNT = 100


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def record(latin, shaw, var, lemma_shaw, mergers=()):
    entry = {"Latn": latin, "Shaw": shaw, "pos": "NN1", "freq": COUNT,
             "var": var, "lemma": {"Latn": latin, "pos": "NN1",
                                   "Shaw": lemma_shaw}}
    if mergers:
        entry["mergers"] = list(mergers)
    return entry


def form_of_be(latin, shaw, pos, var):
    return {"Latn": latin, "Shaw": shaw, "pos": pos, "freq": COUNT, "var": var,
            "lemma": {"Latn": "be", "pos": "VBI", "Shaw": BE}}


READLEX = {
    f"bath_NN1_{BATH}": [
        record("bath", BATH, "RRP", BATH),
        record("bath", TRAP_BATH, "RRPVar", BATH, ["trap-bath"]),
    ],
    f"bath_NN1_{TRAP_BATH}": [
        record("bath", TRAP_BATH, "RRPVar", BATH, ["trap-bath"]),
    ],
    f"dog_NN1_{DOG}": [record("dog", DOG, "RRP", DOG)],
    f"dog_NN1_{COT_CAUGHT}": [
        record("dog", COT_CAUGHT, "GenAmVar", COT_CAUGHT, ["cot-caught"]),
    ],
    f"tomato_NN1_{TOMATO_GB}": [
        record("tomato", TOMATO_GB, "RRP", TOMATO_GB),
        record("tomato", TOMATO_US, "GenAm", TOMATO_GB),
        record("tomato", TOMATO_US_VARIANT, "GenAmVar", TOMATO_GB,
               ["trap-bath"]),
    ],
    f"path_NN1_{PATH}": [
        record("path", PATH, "RRP", PATH),
        record("path", PATH_US_VARIANT, "GenAmVar", PATH, ["trap-bath"]),
    ],
    f"rather_NN1_{RATHER}": [
        record("rather", RATHER, "RRP", RATHER),
        record("rather", RATHER_VARIANT, "RRPVar", RATHER, ["trap-bath"]),
    ],
    f"rather_NN1_{RATHER_VARIANT}": [
        record("rather", RATHER_VARIANT, "GenAmVar", RATHER, ["trap-bath"]),
    ],
    f"be_VBI_{BE}": [
        form_of_be("be", BE, "VBI", "RRP"),
        form_of_be("am", AM, "VBB", "RRP"),
        form_of_be("is", IS, "VBZ", "RRP"),
        form_of_be("was", WAS_GB, "VBD", "RRP"),
        form_of_be("was", WAS_US, "VBD", "GenAm"),
    ],
}


def words_for(accent):
    return generate_dictionary.extract_variant_words(READLEX, accent)


def test_gb_accepts_its_accents_variants():
    gb = words_for("RRP")
    check(TRAP_BATH in gb, "gb accepts the trap-bath RRPVar 𐑚𐑨𐑔")
    check(BATH in gb, "gb keeps the canonical 𐑚𐑭𐑔")
    check(COT_CAUGHT not in gb, "gb rejects the American GenAmVar 𐑛𐑷𐑜")
    check(TOMATO_US_VARIANT not in gb, "gb rejects a GenAmVar of a GenAm word")


def test_us_accepts_its_accents_variants():
    us = words_for("GenAm")
    check(COT_CAUGHT in us, "us accepts the cot-caught GenAmVar 𐑛𐑷𐑜")
    check(DOG in us, "us keeps the canonical 𐑛𐑪𐑜")
    check(TOMATO_US_VARIANT in us, "us accepts a GenAmVar beside its GenAm")
    check(TOMATO_US in us, "us keeps the GenAm 𐑑𐑩𐑥𐑱𐑑𐑴")
    check(TOMATO_GB not in us, "us still prefers GenAm over RRP 𐑑𐑩𐑥𐑭𐑑𐑴")
    check(PATH_US_VARIANT in us, "us accepts a GenAmVar with no GenAm beside it")
    check(PATH not in us,
          "a GenAmVar is GenAm, so us prefers it over RRP 𐑐𐑭𐑔")


def test_us_falls_back_to_base_accent_variants():
    us = words_for("GenAm")
    check(TRAP_BATH in us,
          "us accepts the RRPVar 𐑚𐑨𐑔 where GenAm spells no bath")
    check(BATH in us, "us keeps the base 𐑚𐑭𐑔 where GenAm spells no bath")


def test_an_american_form_leaves_its_siblings_alone():
    us = words_for("GenAm")
    check(WAS_US in us, "us spells was 𐑢𐑳𐑟")
    check(WAS_GB not in us, "us does not also gain the British 𐑢𐑪𐑟")
    for latin, shaw in (("be", BE), ("am", AM), ("is", IS)):
        check(shaw in us, f"us keeps the base {shaw} for {latin}")
    gb = words_for("RRP")
    check(WAS_GB in gb and WAS_US not in gb, "gb spells was 𐑢𐑪𐑟 only")


def test_unflagged_spelling_wins_the_tie():
    gb = words_for("RRP")
    canonical, _ = gb[BATH]
    variant, readings = gb[TRAP_BATH]
    check(canonical == COUNT, f"the canonical keeps its count ({canonical})")
    check(variant < canonical,
          f"the variant ranks below the canonical ({variant} < {canonical})")
    check(sum(readings.values()) == COUNT,
          "the variant's reading keeps readlex's count")


def test_a_word_counts_once_however_often_readlex_repeats_it():
    gb = words_for("RRP")
    canonical, _ = gb[BATH]
    variant, _ = gb[TRAP_BATH]
    check(variant < canonical,
          f"bath's variant, filed under two keys, still ranks below its "
          f"canonical ({variant} < {canonical})")
    us = words_for("GenAm")
    canonical, _ = us[RATHER]
    variant, _ = us[RATHER_VARIANT]
    check(variant < canonical,
          f"rather's variant, both RRPVar and GenAmVar, still ranks below its "
          f"canonical in us ({variant} < {canonical})")


def main():
    for test in (
        test_gb_accepts_its_accents_variants,
        test_us_accepts_its_accents_variants,
        test_us_falls_back_to_base_accent_variants,
        test_an_american_form_leaves_its_siblings_alone,
        test_unflagged_spelling_wins_the_tie,
        test_a_word_counts_once_however_often_readlex_repeats_it,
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
