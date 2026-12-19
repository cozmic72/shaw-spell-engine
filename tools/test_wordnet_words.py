#!/usr/bin/env python3
"""Tests for the words the Latin dictionaries take from WordNet: which are
taken, in which forms, and for which dialect.

The cases are real: entries as Open English WordNet gives them, counts from
FrequencyWords, and the whole of readlex.

Run: python3 tools/test_wordnet_words.py
"""

import json
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import build_trie
import inflection_rules
from derive_wordnet_words import (
    WordNetEntry, derive, derive_names, words_in_use)
from generate_latin_dictionary import (
    READLEX_PATH, WORDNET_WORDS_PATH, load_wordnet_words, words_to_add)

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def entry(pos, synset, forms=()):
    return WordNetEntry({pos: list(forms)}, {synset})


WORDNET = {
    "anesthesiologist": entry("n", "09812936-n"),
    "archaeopteryx": entry("n", "01518853-n"),
    "archeopteryx": entry("n", "01518853-n"),
    "axon": entry("n", "05476501-n"),
    "bbl": entry("n", "13641201-n"),
    "bootie": entry("n", "02876975-n"),
    "clostridium": entry("n", "01359797-n", forms=["clostridia"]),
    "colorectal": entry("a", "02711170-a"),
    "dolorous": entry("a", "01368155-s"),
    "dolourous": entry("a", "01368155-s"),
    "edema": entry("n", "14340141-n", forms=["edemata", "oedemata"]),
    "edematous": entry("a", "01180088-s"),
    "enology": entry("n", "05644016-n"),
    "enophile": entry("n", "10078875-n"),
    "factorisation": entry("n", "05791038-n"),
    "factorization": entry("n", "05791038-n"),
    "galax": entry("n", "12271795-n"),
    "glamourous": entry("a", "00925292-s"),
    "handwrite": entry("v", "01007254-v"),
    "hyperkalemia": entry("n", "14293058-n"),
    "licorice": entry("n", "07622970-n"),
    "liquorice": entry("n", "07622970-n"),
    "magnetometer": entry("n", "03714382-n"),
    "mislabeled": entry("a", "01407199-s"),
    "molded": entry("a", "02157202-s"),
    "moocher": entry("n", "10349902-n"),
    "newsman": entry("n", "82640040-n"),
    "ocher": entry("n", "00379560-s"),
    "ochre": entry("n", "00379560-s"),
    "oedema": entry("n", "14340141-n", forms=["oedemata"]),
    "oenology": entry("n", "05644016-n"),
    "oenophile": entry("n", "10078875-n"),
    "overthink": entry("v", "90002041-v"),
    "pajama": entry("n", "03883150-n"),
    "papilledema": entry("n", "14339591-n"),
    "phenomenology": entry("n", "06176822-n"),
    "pyjama": entry("n", "03883150-n"),
    "plower": entry("n", "10462389-n"),
    "rigorousness": entry("n", "04647089-n"),
    "rigourousness": entry("n", "04647089-n"),
    "societal": entry("a", "02809193-a"),
    "softball": entry("n", "00476798-n"),
    "spectrometer": entry("n", "03732007-n"),
    "storekeeper": entry("n", "10611560-n"),
    "tea": entry("n", "07591075-n"),
    "teatime": entry("n", "07591075-n"),
    "tetrachlorethylene": entry("n", "04423473-n"),
    "tetrachloroethylene": entry("n", "04423473-n"),
    "toea": entry("n", "13702817-n"),
    "uraemia": entry("n", "14234453-n"),
    "uremia": entry("n", "14234453-n"),
    "xxxviii": entry("a", "02197719-s"),
}
COUNTS = """
plower 9|er 46383
anesthesiologist 319|archaeopteryx 73|archeopteryx 2|ax 2457|axe 4669|axon 38
axons 37|bbl 6|bootie 182|booties 404|clostridia 11|clostridium 28|colorectal 29
dolorous 9|edema 530|edematous 18|enology 1|factorisation 1|factorization 18
galax 87|glamorous 2302|glamourous 54|handwrite 17|handwrites 2|handwrote 9
hyperkalemia 17|licorice 773|liquorice 217|london 42880|magnetometer 54
magnetometers 12|meters 8928|metres 5002|mislabeled 66|molded 497|moocher 83
newsman 315|ocher 46|ochre 135|oedema 70|oenophile 14|overthink 318
overthinking 311|overthinks 15|pajama 541|papilledema 15|phenomenology 21
pyjama 170|rigorousness 5|societal 242|softball 1316|softballs 42
spectrometer 222|spectrometers 20|storekeeper 160|story 164040|tea 59277
teatime 263|tetrachloroethylene 7|uraemia 5|uremia 27
""".strip().replace("\n", "|").split("|")

with open(READLEX_PATH, encoding="utf-8") as _handle:
    READLEX = json.load(_handle)
RULES = inflection_rules.load_suffix_rules("latin")
DERIVED = derive(WORDNET, READLEX, words_in_use(COUNTS), RULES)


def endings(word):
    """What the trie builder would spell from `word`."""
    readings = {reading: {} for reading in DERIVED[word][0]}
    return {word[:kept] + ending for rule in RULES
            for kept, ending in build_trie.grafts_by_reading(word, rule, readings)}


def test_only_ordinary_words_in_use_are_taken():
    for word in ("bbl", "xxxviii", "enology", "tea"):
        check(word not in DERIVED, f"{word} is left out")
    check({"softball", "societal"} <= DERIVED.keys(), "softball and societal are taken")


def test_inflected_forms_are_taken_only_where_in_use():
    for form in ("softballs", "clostridia", "overthinks", "overthinking"):
        check(form in DERIVED, f"{form} is taken")
    for form in ("newsmans", "clostridias", "overthinked", "handwrited", "handwrites"):
        check(form not in DERIVED, f"{form} is left out")


def test_the_suffix_rules_add_only_the_possessive_and_like():
    check(endings("newsman") == {"newsman's", "newsman-like"}, "newsman takes no plural")
    check(endings("softballs") == {"softballs'"}, "softballs takes its possessive")
    for word in ("overthink", "societal"):
        check(not endings(word), f"{word} takes no ending")


def test_a_form_readlex_already_spells_is_left_to_it():
    check("bootie" in DERIVED and "booties" not in DERIVED,
          "booties stays the plural of readlex's booty")


def test_each_dialect_takes_only_its_own_spellings():
    for word, expected in {
            "anesthesiologist": {"us"}, "edema": {"us"}, "edematous": {"us"},
            "factorization": {"us"}, "hyperkalemia": {"us"},
            "licorice": {"us"}, "mislabeled": {"us"},
            "molded": {"us"}, "pajama": {"us"},
            "glamourous": {"gb"}, "oedema": {"gb"}, "uraemia": {"gb"},
            "archaeopteryx": {"gb", "us"}, "colorectal": {"gb", "us"},
            "dolorous": {"gb", "us"}, "oenophile": {"gb", "us"},
            "phenomenology": {"gb", "us"}, "rigorousness": {"gb", "us"},
            "axon": {"gb", "us"}, "axons": {"gb", "us"}, "galax": {"gb", "us"},
            "magnetometers": {"gb", "us"}, "moocher": {"gb", "us"},
            "papilledema": {"us"}, "plower": {"us"}, "spectrometers": {"gb", "us"},
            "storekeeper": {"gb", "us"},
            "teatime": {"gb", "us"}, "tetrachloroethylene": {"gb", "us"}}.items():
        homes = DERIVED[word][1] if word in DERIVED else None
        check(homes == expected, f"{word} is spelled so in {sorted(expected)} (got {homes})")


NAMES = derive_names({
    "Americanise": entry("v", "00410568-v"),
    "Americanize": entry("v", "00410568-v"),
    "Ag": entry("n", "14679133-n"),
    "Labor": entry("n", "08154495-n"),
    "London": entry("n", "08893849-n"),
    "NASA": entry("n", "08143272-n"),
    "Polynesian": entry("n", "06950545-n"),
    "Raja": entry("n", "01504091-n"),
    "Simonise": entry("v", "01248054-v"),
    "Simonize": entry("v", "01248054-v"),
    "Socrates": entry("n", "11327417-n"),
    "Stephen": entry("n", "11336562-n"),
    "Tabora": entry("n", "09058327-n"),
    "Weismann": entry("n", "11400154-n"),
    "Weizmann": entry("n", "11400424-n"),
}, DERIVED | {"raja": (set(), {"gb", "us"})}, READLEX, RULES)


def test_names_are_taken_capitalised_whatever_their_count():
    check({"Socrates", "Polynesian", "Tabora"} <= NAMES.keys(), "names are taken")


def test_abbreviations_are_not_names():
    check(NAMES.keys().isdisjoint({"Ag", "NASA"}), "Ag and NASA are left out")


def test_a_name_spelled_in_lower_case_is_not_taken():
    for name, speller in {"London": "readlex", "Labor": "readlex",
                          "Raja": "the ordinary words"}.items():
        check(name not in NAMES, f"{name} is left to {speller}")


def test_names_take_the_possessive_and_the_regular_plural():
    readings = {reading: {} for reading in NAMES["Polynesian"][0]}
    built = {"Polynesian"[:kept] + ending for rule in RULES
             for kept, ending in build_trie.grafts_by_reading("Polynesian", rule, readings)}
    check({"Polynesian's", "Polynesians"} <= built, "Polynesian takes both")
    check("Stephens" in NAMES and "Stephen" not in NAMES,
          "Stephens is listed, as readlex's Stephen takes no plural")


def test_only_ize_names_belong_to_one_dialect():
    for name, expected in {"Simonise": {"gb"}, "Simonize": {"us"},
                           "Tabora": {"gb", "us"}, "Weismann": {"gb", "us"},
                           "Weizmann": {"gb", "us"}}.items():
        check(NAMES[name][1] == expected, f"{name} is spelled so in {sorted(expected)}")


def test_a_word_readlex_spells_is_not_added():
    added = words_to_add({"softball": (0, {}), "london": (0, {})}, ["London"])
    check(set(added) == {"softball"}, "london gives way to readlex's London")


def test_the_shipped_list_fills_the_gap_uncounted():
    for dialect, words in load_wordnet_words(WORDNET_WORDS_PATH).items():
        print(f"  {dialect}: {len(words)} words")
        for word in ("softball", "softballs", "sunscreen", "preschool", "biomass",
                     "societal", "methanol", "teatime", "dolorous"):
            check(word in words, f"{word} is listed for {dialect}")
        check({frequency for frequency, _ in words.values()} == {0},
              f"every {dialect} word is uncounted")


def test_the_shipped_dictionaries_take_the_list():
    for dialect, home, foreign in (("gb", "caramelise", "caramelize"),
                                   ("us", "caramelize", "caramelise")):
        path = build_trie.RESOURCES_DIR / f"latin-{dialect}-dictionary.txt"
        if not path.exists():
            print(f"  skip {path.name} is not built")
            continue
        words = {word: frequency for word, frequency, _, _
                 in build_trie.load_entries(path, dialect)}
        check(words.get("softball") == 0, f"{dialect} has softball, at frequency 0")
        check(home in words and foreign not in words, f"{dialect} has {home}, not {foreign}")
        for name in ("Socrates", "Chernobyl", "Princeton", "Templar", "Vegas"):
            check(name in words and name.lower() not in words,
                  f"{dialect} has {name}, capitalised only")
        check(("Center" in words, "Harbor" in words) == (False, False),
              f"{dialect} has no Center or Harbor as names")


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
