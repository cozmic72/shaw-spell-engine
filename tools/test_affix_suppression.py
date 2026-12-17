#!/usr/bin/env python3
"""Tests for suppression keyed by lemma reading and affix record.

An attested form suppresses the slot its part of speech names, for the lemma
its link names, for whichever productive record produces that part of speech.
No slot is named in the code, so these run against fixture records producing
several slots: a loader that special-cased the plural could not pass by
coincidence.

Run: python3 tools/test_affix_suppression.py
"""

import json
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import inflection_rules
import readlex_lemma
from pos_column import Reading

FAILURES = []

def allomorph(latin, shavian, produces, latin_rules, shavian_rules):
    """A productive suffix record whose family is (`-s` or `-ed`, `produces`)."""
    family = "-ed" if produces in ("VVD", "VVN") else "-s"
    return {"Latn": latin, "Shaw": shavian, "pos": produces, "freq": 1000,
            "var": "RRP",
            "lemma": {"Latn": family, "pos": produces, "Shaw": "-Z"},
            "attaches_to": ["VVI"] if produces != "NN2" else ["NN1"],
            "productive": True,
            "rules": {"Latn": latin_rules, "Shaw": shavian_rules}}


ELSEWHERE = [{"condition": ""}]

AFFIXES = [
    allomorph(latin, shavian, produces, latin_rules, shavian_rules)
    for produces in ("NN2", "VVZ")
    for latin, shavian, latin_rules, shavian_rules in (
        ("-s", "-Z", ELSEWHERE, ELSEWHERE),
        ("-es", "-Z", [{"condition": "s"}], []),
        ("-ies", "-Z", [{"condition": "y", "strip": "y"}], []),
    )
] + [
    {"Latn": "--like", "Shaw": "--LAIK", "pos": "AJ0", "freq": 1000,
     "var": "RRP",
     "lemma": {"Latn": "--like", "pos": "AJ0", "Shaw": "--LAIK"},
     "attaches_to": ["AJ0"], "productive": True,
     "rules": {"Latn": ELSEWHERE, "Shaw": ELSEWHERE}},
] + [
    allomorph(latin, shavian, produces, latin_rules, shavian_rules)
    for produces in ("VVD", "VVN")
    for latin, shavian, latin_rules, shavian_rules in (
        ("-ed", "-D", ELSEWHERE, ELSEWHERE),
        ("-ied", "-D", [{"condition": "y", "strip": "y"}], []),
    )
]


def record(latin, part_of_speech, shavian, lemma=None, var="RRP"):
    return {"Latn": latin, "pos": part_of_speech, "Shaw": shavian,
            "lemma": lemma, "var": var}


def linked_to_keys(readlex):
    """`readlex` with every record not linked otherwise linked to the lemma
    its key names, as the published records are."""
    for key, records in readlex.items():
        for entry in records:
            if entry["lemma"] is None:
                entry["lemma"] = readlex_lemma.lemma_link(key, records)
    return readlex


GIVE = {"Latn": "give", "pos": "VVI", "Shaw": "GIV"}

READLEX = linked_to_keys({
    "give_VVI_GIV": [record("give", "VVI", "GIV"), record("given", "VVN", "GIVN")],
    "gave_VVD_GEIV": [record("gave", "VVD", "GEIV", lemma=GIVE)],
    "stop_VVI_STOP": [record("stop", "VVI", "STOP"),
                      record("stopped", "VVD", "STOPT"),
                      record("stopped", "VVN", "STOPT")],
    "stop_VVI_STAWP": [record("stop", "VVI", "STAWP", var="RRPVar")],
    "stop_VVI_STAHP": [record("stop", "VVI", "STAHP")],
    "red_AJ0_RED": [record("red", "AJ0", "RED")],
    "fly_VVI_FLAI": [
        record("fly", "VVI", "FLAI"), record("fly", "VVB", "FLAI"),
        record("flies", "VVZ", "FLAIZ"), record("flying", "VVG", "FLAIING"),
        record("flew", "VVD", "FLOO"), record("flown", "VVN", "FLOHN"),
    ],
    "fly_NN1_FLAI": [record("fly", "NN1", "FLAI"), record("flies", "NN2", "FLAIZ")],
    "sheep_NN0_SHEEP": [record("sheep", "NN0", "SHEEP"),
                        record("sheep", "NN2", "SHEEP")],
    "child_NN1_CHAILD": [record("children", "NN2", "CHILDREN"),
                         record("child", "NN1", "CHAILD")],
    "bass_NN1_BAS": [record("bass", "NN1", "BAS"), record("bass", "NN2", "BAS")],
    "bass_NN1_BEIS": [record("bass", "NN1", "BEIS"),
                      record("basses", "NN2", "BEISIZ")],
    "tomato_NN1_TOMAHTO": [
        record("tomato", "NN1", "TOMAHTO"), record("tomatoes", "NN2", "TOMAHTOZ"),
        record("tomato", "NN1", "TOMEITO"), record("tomatoes", "NN2", "TOMEITOZ"),
    ],
})


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def load_rules(script):
    records = {
        f"{entry['Latn']}_{entry['pos']}_{entry['Shaw']}{index}": [entry]
        for index, entry in enumerate(AFFIXES)
    }
    with tempfile.TemporaryDirectory() as directory:
        records_path = Path(directory) / "readlex-affixes.json"
        records_path.write_text(json.dumps(records))
        return inflection_rules.load_suffix_rules(script, records_path)


RULES = load_rules("latin")
RULE_PRODUCING = {rule.produces: rule for rule in RULES}
SUPPRESSED = inflection_rules.suppressed_slots_by_lemma(
    READLEX, RULES, lambda entry: entry["Latn"]
)


def readings(key):
    """Each record's column reading under `key`, by (Latn, pos, Shaw)."""
    return {
        (entry["Latn"], entry["pos"], entry["Shaw"]):
            inflection_rules.reading_for(entry, SUPPRESSED)
        for entry in READLEX[key]
    }


def test_irregular_verb_forms_suppress_their_own_slots():
    """`flew` and `flown` rule out `flied` in two slots; `flies` is the
    regular VVZ, so that slot still generates."""
    verb = readings("fly_VVI_FLAI")
    lemma_reading = verb[("fly", "VVI", "FLAI")]
    check(lemma_reading == Reading("VVI", frozenset({"VVD", "VVN"})),
          f"fly VVI suppresses VVD and VVN only (got {lemma_reading})")
    for slot, expected in (("VVD", False), ("VVN", False), ("VVZ", True)):
        licensed = RULE_PRODUCING[slot].licenses({lemma_reading})
        check(licensed == expected,
              f"fly VVI {'generates' if expected else 'does not generate'} "
              f"its {slot} slot")
    check(verb[("fly", "VVB", "FLAI")] == Reading("VVB"),
          "the VVB form of the verb carries no suppression — it is a form of "
          "the lemma, not the lemma's reading")


def test_a_form_filed_under_its_own_key_suppresses_through_its_link():
    """`gave` is filed apart from `give` but links to it, so `gived` is ruled
    out; `given` under the lemma's own key rules out `gived` as a participle."""
    give = readings("give_VVI_GIV")[("give", "VVI", "GIV")]
    check(give == Reading("VVI", frozenset({"VVD", "VVN"})),
          f"give VVI suppresses VVD through `gave`'s link, and VVN "
          f"(got {give})")
    check(not RULE_PRODUCING["VVD"].licenses({give}), "give generates no VVD")
    check(readings("gave_VVD_GEIV")[("gave", "VVD", "GEIV")] == Reading("VVD"),
          "`gave` itself carries no suppression — it is a form, not a lemma")


def test_a_pronunciation_with_no_forms_takes_its_words_suppression():
    """`stop` /stɔp/ is linked to itself and attests no past tense; `stopped`,
    attested for `stop` /stɒp/, still rules out `stoped` for it."""
    variant = readings("stop_VVI_STAWP")[("stop", "VVI", "STAWP")]
    check(variant == Reading("VVI", frozenset({"VVD", "VVN"})),
          f"the variant stop VVI suppresses VVD and VVN (got {variant})")
    check(not RULE_PRODUCING["VVD"].licenses({variant}),
          "the variant generates no `stoped`")


def test_a_homograph_with_no_forms_decides_for_itself():
    """A plain RRP lemma is a word in its own right, not a variant: its lack
    of forms rules nothing out, whatever its homographs attest."""
    homograph = readings("stop_VVI_STAHP")[("stop", "VVI", "STAHP")]
    check(homograph == Reading("VVI"),
          f"the RRP homograph suppresses nothing (got {homograph})")


def test_a_lemma_does_not_attest_the_slot_it_already_fills():
    """`--like` makes an adjective from an adjective: `red` AJ0 is the lemma
    itself, not an attested irregular `red-like`."""
    red = readings("red_AJ0_RED")[("red", "AJ0", "RED")]
    check(red == Reading("AJ0"), f"red AJ0 suppresses nothing (got {red})")


def test_a_lemma_suppresses_only_its_own_slots():
    """The noun `fly` shares a spelling with the verb but not its forms."""
    noun = readings("fly_NN1_FLAI")[("fly", "NN1", "FLAI")]
    check(noun == Reading("NN1"),
          f"fly NN1 suppresses nothing — `flies` is its regular plural "
          f"(got {noun})")
    check(RULE_PRODUCING["NN2"].licenses({noun}), "fly NN1 generates a plural")


def test_a_neutral_noun_is_never_pluralised():
    """sheep is NN0, which no plural attaches to: it generates nothing, and
    so its attested `sheep` NN2 marks no slot either."""
    sheep = readings("sheep_NN0_SHEEP")[("sheep", "NN0", "SHEEP")]
    check(not RULE_PRODUCING["NN2"].licenses({sheep}),
          "sheep NN0 generates no plural")
    check(("sheep", "NN0", "SHEEP") not in SUPPRESSED,
          "sheep NN0 records no suppression for a slot nothing could fill")


def test_an_irregular_plural_suppresses_the_regular():
    child = readings("child_NN1_CHAILD")[("child", "NN1", "CHAILD")]
    check(child == Reading("NN1", frozenset({"NN2"})),
          f"child NN1 suppresses NN2, readlex attesting `children` "
          f"(got {child})")
    check(not RULE_PRODUCING["NN2"].licenses({child}),
          "child generates no plural")


def test_a_homographs_readings_suppress_independently():
    """`bass` the fish attests a bare plural; `bass` the voice attests
    `basses`. One Latin surface, two readings, two answers."""
    fish = readings("bass_NN1_BAS")[("bass", "NN1", "BAS")]
    voice = readings("bass_NN1_BEIS")[("bass", "NN1", "BEIS")]
    plural = RULE_PRODUCING["NN2"]
    check(fish == Reading("NN1", frozenset({"NN2"})),
          f"the fish reading suppresses its plural (got {fish})")
    check(voice == Reading("NN1"),
          f"the voice reading suppresses nothing (got {voice})")
    check(not plural.licenses({fish}), "the fish alone generates no plural")
    check(plural.licenses({fish, voice}),
          "the surface spelling both generates the voice's plural")


def test_dialect_spellings_of_a_lemma_share_its_suppression():
    """readlex files both pronunciations of `tomato` under one key; the
    Latin `tomatos` is ruled out for each, not just the key's."""
    tomato = readings("tomato_NN1_TOMAHTO")
    for shavian in ("TOMAHTO", "TOMEITO"):
        reading = tomato[("tomato", "NN1", shavian)]
        check(reading == Reading("NN1", frozenset({"NN2"})),
              f"tomato NN1 {shavian} suppresses NN2 (got {reading})")


def test_each_spelling_of_a_lemma_is_checked_for_its_own_regular():
    """In Shavian the two `tomato` spellings have different regular plurals.
    Only the GenAm one is attested here, and it is regular for its own
    spelling, so nothing is suppressed — though it is not the regular of the
    key's spelling."""
    key = "tomato_NN1_TOMAHTO"
    readlex = linked_to_keys({key: [
        record("tomato", "NN1", "TOMAHTO"), record("tomato", "NN1", "TOMEITO"),
        record("tomatoes", "NN2", "TOMEITOZ"),
    ]})
    suppressed = inflection_rules.suppressed_slots_by_lemma(
        readlex, load_rules("shavian"), lambda entry: entry["Shaw"]
    )
    check(suppressed == {},
          f"tomato suppresses nothing in Shavian — TOMEITOZ is TOMEITO's "
          f"regular plural (got {suppressed})")


def main():
    for test in (
        test_irregular_verb_forms_suppress_their_own_slots,
        test_a_form_filed_under_its_own_key_suppresses_through_its_link,
        test_a_pronunciation_with_no_forms_takes_its_words_suppression,
        test_a_homograph_with_no_forms_decides_for_itself,
        test_a_lemma_does_not_attest_the_slot_it_already_fills,
        test_a_lemma_suppresses_only_its_own_slots,
        test_a_neutral_noun_is_never_pluralised,
        test_an_irregular_plural_suppresses_the_regular,
        test_a_homographs_readings_suppress_independently,
        test_dialect_spellings_of_a_lemma_share_its_suppression,
        test_each_spelling_of_a_lemma_is_checked_for_its_own_regular,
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
