#!/usr/bin/env python3
"""Derive wordnet-words.txt, the ordinary English words and the names
readlex lacks, from Open English WordNet.

A stopgap until `readlex-supplemental.json` is published. To retire it, delete
this file, wordnet-words.txt, test_wordnet_words.py and the submodule
external/english-wordnet; `load_wordnet_words`,
`words_to_add` and their use in generate_latin_dictionary.py; and the mentions
in Makefile and README.md. Until it supplies names too, only the ordinary words
can go.

Run by hand when the list should change; the build reads only the list. Needs
PyYAML, the submodule external/english-wordnet, and a checkout of
https://github.com/hermitdave/FrequencyWords:

    git submodule update --init external/english-wordnet
    python3 tools/derive_wordnet_words.py ~/FrequencyWords
"""

import json
import re
import subprocess
import sys
from collections import defaultdict
from pathlib import Path
from typing import NamedTuple

import inflection_rules
import pos_column
from generate_latin_dictionary import (
    READLEX_PATH, SCRIPT_DIR, WORDNET_WORDS_PATH, latin_surface_of)
from transatlantic_spelling import (
    DIALECTS, STANDARD_IN_BOTH, TransatlanticSpellings)

WORDNET_PATH = SCRIPT_DIR.parent / "external" / "english-wordnet"
SUBTITLE_COUNTS = Path("content/2018/en/en_full.txt")
# Rarer words are mostly obscure, and displace completions of common ones.
MINIMUM_SUBTITLE_COUNT = 5

# WordNet capitalises names, so lower case leaves them out. The shortest
# entries are mostly abbreviations and symbols (`bbl`, `dkg`).
_ORDINARY_WORD = re.compile(r"[a-z]{4,}")
# Abbreviations and chemical symbols, which have no two lower-case letters
# together, would fill the completions of `ac` and `ca`.
_NAME = re.compile(r"(?=.*[A-Z])(?=.*[a-z]{2})[A-Za-z'-]+")
_ROMAN_NUMERAL = re.compile(r"[ivxlcdm]+")

_STEM_TAG = {"n": "NN1", "v": "VVI"}
_FORM_TAGS = {"n": {"NN2"}, "v": {"VVZ", "VVD", "VVG"}}
# The possessive attaches to these; the plural is listed where it is in use.
_READING_OF_NOUN = pos_column.Reading("NN1", frozenset({"NN2"}))
_READING_OF_PLURAL = pos_column.Reading("NN2")
# NP0 would take the possessive but not the plural (`Polynesians`).
_READING_OF_NAME = pos_column.Reading("NN1")

# Combining forms that British spells with `ae` or `oe`.
_AMERICAN_MEDICAL = re.compile(r"^(?:hemat|hemo|gynec)|(?<!a)emia$|rrhea$")
# American spellings that no rule finds and readlex lacks a British form of.
_AMERICAN_ONLY = frozenset({
    "anesthesiologist", "anesthesiology", "bacteremic", "carburetor", "distill",
    "edematous", "estrogenic", "furor", "glycerin", "hauler", "licorice",
    "mislabeled", "moldable", "molded", "molder", "molt", "papilledema",
    "septicemic", "unskillful", "vise",
})
# Shorter parts turn up in words by chance (`axon`, `galax`, `moocher`), except
# as a suffix (`plower`).
_SHORTEST_COMPOUND_PART = 3


class WordNetEntry(NamedTuple):
    forms_by_pos: dict  # {part of speech: the irregular forms it lists}
    synsets: set


def _is_ordinary(word):
    return bool(_ORDINARY_WORD.fullmatch(word)) and not _ROMAN_NUMERAL.fullmatch(word)


def words_in_use(count_lines):
    """The words of `word count` lines that occur often enough to keep."""
    counts = (line.split() for line in count_lines)
    return {word for word, count in counts if int(count) >= MINIMUM_SUBTITLE_COUNT}


def spelled_by_readlex(readlex, rules):
    """The words readlex lists, and those the suffix rules build from them."""
    listed, built = set(), set()
    for records in readlex.values():
        for record in records:
            listed.add(record["Latn"].strip().lower())
            surface = latin_surface_of(record)
            if surface is not None:
                built |= {rule.rewrite(surface, record["pos"]) for rule in rules
                          if rule.admits(record["pos"])}
    return listed, built


def forms_of(word, wordnet_pos, listed_forms, rules):
    """The irregular forms WordNet lists for `word`, and its regular ones. Many
    of the regular are no word (`newsmans`): the caller keeps those in use."""
    stem_tag = _STEM_TAG.get(wordnet_pos)
    regular = {rule.rewrite(word, stem_tag) for rule in rules
               if rule.produces in _FORM_TAGS.get(wordnet_pos, ())
               and rule.admits(stem_tag)}
    return set(listed_forms) | regular


class Dialects:
    """Which dialects spell a word so, judged by the British/American pairs
    among readlex's and WordNet's words."""

    def __init__(self, wordnet, readlex_common_words, in_use):
        self._known_words = readlex_common_words | set(filter(_is_ordinary, wordnet))
        self._in_use = in_use
        self._homes = {dialect: defaultdict(set) for dialect in DIALECTS}
        spellings = TransatlanticSpellings(self._known_words)
        for british in self._known_words:
            for american in spellings.counterparts(british, "gb"):
                if self._are_one_word(british, american, wordnet):
                    self._pair(british, american)

    @staticmethod
    def _are_one_word(british, american, wordnet):
        """Synonyms, where WordNet has both: `toea` is no `tea`."""
        if british in wordnet and american in wordnet:
            return bool(wordnet[british].synsets & wordnet[american].synsets)
        return True

    def _pair(self, british, american):
        # British too drops the `u` before `-ous` (`dolorous`).
        is_standard = not {american, american.removesuffix("s")}.isdisjoint(STANDARD_IN_BOTH)
        if not is_standard and "ourous" not in british:
            self._homes["gb"][american].add(british)
        # The counts are mostly American, so a British spelling whose American
        # one is out of use serves both (`archaeopteryx`). `-ise` never does.
        if british not in STANDARD_IN_BOTH and (
                american in self._in_use or american.replace("z", "s") == british):
            self._homes["us"][british].add(american)

    def of(self, word):
        return [dialect for dialect in DIALECTS if not self._is_foreign(word, dialect)]

    def _is_foreign(self, word, dialect):
        homes = self._homes[dialect]
        if word in homes or word + "s" in homes:
            return True
        if dialect == "gb" and (word in _AMERICAN_ONLY
                                or _AMERICAN_MEDICAL.search(word)):
            return True
        for start in range(len(word)):
            for end in range(start + 1, len(word) + 1):
                before, part, after = word[:start], word[start:end], word[end:]
                for home in homes.get(part, ()):
                    respelled = before + home + after
                    if home in word or "ourous" in respelled:
                        continue
                    if (self._is_compound(part, before, after)
                            or respelled in self._known_words):
                        return True
        return False

    def _is_compound(self, part, before, after):
        if before and after or len(part) < _SHORTEST_COMPOUND_PART:
            return False
        if before and len(before) < _SHORTEST_COMPOUND_PART:
            return False
        return before + after in self._known_words


def derive(wordnet, readlex, in_use, rules):
    """{word: (its readings, its dialects)} for the WordNet words in use that
    readlex lacks, and their forms in use, each in its lemma's dialects."""
    readlex_words, readlex_forms = spelled_by_readlex(readlex, rules)
    common_words = {record["Latn"].strip().lower()
                    for records in readlex.values() for record in records
                    if not pos_column.is_proper_noun(record["pos"])}
    dialects = Dialects(wordnet, common_words, in_use)
    readings_by_word = defaultdict(set)
    dialects_by_word = defaultdict(set)

    def add(word, readings, homes):
        # A suffix on a readlex word already spells these, and ranks them by
        # that word's count.
        if word in readlex_forms and _READING_OF_NOUN not in readings:
            return
        if _is_ordinary(word) and word in in_use and word not in readlex_words:
            readings_by_word[word] |= readings
            dialects_by_word[word] |= homes & set(dialects.of(word))

    for word, entry in wordnet.items():
        if not _is_ordinary(word) or word in readlex_words:
            continue
        homes = set(dialects.of(word))
        add(word, {_READING_OF_NOUN} if "n" in entry.forms_by_pos else set(), homes)
        for pos, listed_forms in entry.forms_by_pos.items():
            for form in forms_of(word, pos, listed_forms, rules):
                add(form, {_READING_OF_PLURAL} if pos == "n" else set(), homes)
    return {word: (readings_by_word[word], homes)
            for word, homes in dialects_by_word.items() if homes}


def homes_of_name(name, names):
    """`Americanize` is American and `Americanise` British; other names are both."""
    other_names = names - {name}
    if re.sub(r"iz(e|ation)$", r"is\1", name) in other_names:
        return {"us"}
    if re.sub(r"is(e|ation)$", r"iz\1", name) in other_names:
        return {"gb"}
    return set(DIALECTS)


def derive_names(wordnet, ordinary_words, readlex, rules):
    """{name: (its readings, its dialects)} for the capitalised WordNet entries
    that neither readlex nor `ordinary_words` spells in any casing or dialect,
    so that `Labor` stays foreign to British; and the plurals of those readlex
    has, which as names it does not inflect."""
    readlex_words, readlex_forms = spelled_by_readlex(readlex, rules)
    known = (readlex_words | {form.lower() for form in readlex_forms if form}
             | ordinary_words.keys())
    names = {name for name in wordnet if _NAME.fullmatch(name)}
    derived = {}
    for name in names:
        is_noun = "n" in wordnet[name].forms_by_pos
        homes = homes_of_name(name, names)
        if name.lower() not in known:
            derived[name] = ({_READING_OF_NAME} if is_noun else set(), homes)
        elif is_noun:
            for plural in forms_of(name, "n", (), rules):
                if plural.lower() not in known:
                    derived[plural] = ({_READING_OF_PLURAL}, homes)
    return derived


def load_wordnet(checkout):
    import yaml  # Only this hand-run step needs it.
    wordnet = {}
    paths = sorted((checkout / "src" / "yaml").glob("entries-*.yaml"))
    if not paths:
        raise FileNotFoundError(f"no src/yaml/entries-*.yaml in {checkout}. Run: "
                                "git submodule update --init external/english-wordnet")
    for path in paths:
        with open(path, encoding="utf-8") as handle:
            for lemma, details_by_pos in yaml.load(handle, Loader=yaml.CSafeLoader).items():
                entry = wordnet.setdefault(lemma, WordNetEntry({}, set()))
                for pos, details in details_by_pos.items():
                    # Homographs are numbered: `n-1`, `n-2`.
                    entry.forms_by_pos.setdefault(pos.partition("-")[0], []).extend(
                        details.get("form", []))
                    for sense in details["sense"]:
                        entry.synsets.add(sense["synset"])
    return wordnet


def commit_of(checkout):
    return subprocess.run(
        ["git", "-C", str(checkout), "rev-parse", "HEAD"],
        check=True, capture_output=True, text=True).stdout.strip()


def header(frequency_checkout):
    numbered_licence = (WORDNET_PATH / "WNDB_License.txt").read_text(encoding="utf-8")
    princeton = re.sub(r"^ *\d+ ", "", numbered_licence, flags=re.MULTILINE)
    lines = [
        "Written by derive_wordnet_words.py. Do not edit.",
        "",
        "Words and parts of speech from Open English WordNet, commit",
        f"{commit_of(WORDNET_PATH)}, selected and reformatted.",
        "https://github.com/globalwordnet/english-wordnet",
        "Copyright (c) 2019-present, The Open English WordNet Team. Licensed under",
        "Creative Commons Attribution 4.0: https://creativecommons.org/licenses/by/4.0/",
        "",
        f"Of ordinary words, only those counted {MINIMUM_SUBTITLE_COUNT} times or more are kept, by",
        f"{SUBTITLE_COUNTS} of FrequencyWords, commit",
        f"{commit_of(frequency_checkout)}. No counts are copied.",
        "https://github.com/hermitdave/FrequencyWords (content CC BY-SA 4.0)",
        "",
        "Words and forms spelled by shaw-spell-data, commit",
        f"{commit_of(READLEX_PATH.resolve().parent)}, are left out.",
        "",
        "Open English WordNet is derived from Princeton WordNet, whose licence follows.",
        "",
        *princeton.strip().splitlines(),
    ]
    return "".join(f"# {line}".rstrip() + "\n" for line in lines)


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: derive_wordnet_words.py <FrequencyWords checkout>")
    frequency_checkout = Path(sys.argv[1])
    wordnet = load_wordnet(WORDNET_PATH)
    with open(frequency_checkout / SUBTITLE_COUNTS, encoding="utf-8") as handle:
        in_use = words_in_use(handle)
    with open(READLEX_PATH, encoding="utf-8") as handle:
        readlex = json.load(handle)
    rules = inflection_rules.load_suffix_rules("latin")
    words = derive(wordnet, readlex, in_use, rules)
    words |= derive_names(wordnet, words, readlex, rules)
    with open(WORDNET_WORDS_PATH, "w", encoding="utf-8") as handle:
        handle.write(header(frequency_checkout))
        for word, (readings, homes) in sorted(words.items()):
            column = pos_column.format_readings(dict.fromkeys(readings, 0))
            handle.write(f"{word}\t{column}\t{','.join(sorted(homes))}\n")
    for dialect in DIALECTS:
        count = sum(dialect in homes for _, homes in words.values())
        print(f"{dialect}: {count} of {len(words)} words")


if __name__ == "__main__":
    main()
