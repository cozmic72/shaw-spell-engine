#!/usr/bin/env python3
"""Tests for reading published affix records into suffix rules.

The records decide which stems a suffix may graft onto, through the
`attaches_to` field. Reading it wrongly fails nothing visibly: the build still
succeeds and the keyboard offers `beautifuls`, or withholds `dog's`. So these
run against fixtures that say something the shipped data does not, where a
loader that ignored the field could not pass by coincidence.

Run: python3 tools/test_affix_records.py
"""

import contextlib
import io
import json
import math
import sys
import tempfile
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import affix_weights
import build_trie
import inflection_rules
from pos_column import Reading

FAILURES = []

ELSEWHERE = [{"condition": ""}]


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def record(latin, part_of_speech, attaches_to=None, productive=True,
           shavian=None, count=1000, rules=None, lemma=None, var="RRP"):
    """A suffix record. Records naming one `lemma` share a family; without
    one, a record is its own lemma."""
    entry = {"Latn": latin, "Shaw": shavian or latin, "pos": part_of_speech,
             "freq": count, "var": var,
             "lemma": {"Latn": lemma or latin, "pos": part_of_speech,
                       "Shaw": lemma or shavian or latin},
             "rules": {"Latn": ELSEWHERE, "Shaw": ELSEWHERE}
             if rules is None else rules}
    if attaches_to is not None:
        entry["attaches_to"] = attaches_to
    if productive:
        entry["productive"] = True
    return entry


def family(latin, part_of_speech, shavian=None, accent="RRP"):
    """The key `load_suffix_rules` names a family by."""
    return (f"{latin}_{part_of_speech}_{shavian or latin}"
            f">{part_of_speech}_{accent}")


PLURAL = family("-s", "NN2")


def load(records, script="latin"):
    """`load_suffix_rules` over a fixture file holding `records`, each filed
    under its own key."""
    with tempfile.TemporaryDirectory() as directory:
        records_path = Path(directory) / "readlex-affixes.json"
        records_path.write_text(json.dumps(
            {f"{entry['Latn']}_{entry['pos']}_{index}": [entry]
             for index, entry in enumerate(records)}
        ))
        return inflection_rules.load_suffix_rules(script, records_path)


def check_raises(call, error_type, expected_fragment, message):
    try:
        result = call()
    except error_type as error:
        check(expected_fragment in str(error),
              f"{message} (message names {expected_fragment!r})")
    else:
        check(False, f"{message} — no raise, got {result!r}")


def test_attaches_to_decides_which_stems_a_suffix_licenses():
    """A plural attached to adjectives, which the shipped data never says."""
    [rule] = load([record("-s", "NN2", attaches_to=["AJ0"])])
    check(rule.licenses({Reading("AJ0")}),
          "an AJ0 stem is licensed by a suffix attaching to AJ0")
    check(not rule.licenses({Reading("NN1")}),
          "an NN1 stem is not licensed by a suffix attaching only to AJ0")


def test_a_suppressed_slot_overrides_the_attachment():
    [rule] = load([record("-s", "NN2", attaches_to=["NN1"])])
    check(not rule.licenses({Reading("NN1", frozenset({"NN2"}))}),
          "an NN1 stem whose NN2 slot is suppressed is not licensed")
    check(rule.licenses({Reading("NN1", frozenset({"POS"}))}),
          "suppressing a different slot leaves the plural licensed")


def test_one_rule_per_family_in_order():
    rules = load([
        record("-s", "NN2", attaches_to=["NN1"]),
        record("-'s", "POS", attaches_to=["NP0"]),
        record("-es", "NN2", attaches_to=["NN1"], lemma="-s",
               rules={"Latn": [{"condition": "s"}]}),
    ])
    check([rule.affix for rule in rules] == [PLURAL, family("-'s", "POS")],
          "rules follow the order the records first name each family, one "
          "per family")
    check(rules[1].graft_for("anne", "NP0") == (4, "'s"),
          "an apostrophe the record spells is grafted as spelled")


def test_a_family_is_its_lemma_pos_and_accent():
    """`RRPVar` is in `RRP`'s family; another accent, or another lemma, is a
    family of its own."""
    rules = load([
        record("-s", "NN2", attaches_to=["NN1"], lemma="-s"),
        record("-es", "NN2", attaches_to=["NN1"], lemma="-s", var="RRPVar",
               rules={"Latn": [{"condition": "s"}]}),
        record("-s", "NN2", attaches_to=["NN1"], lemma="-s", var="GenAm"),
        record("-z", "NN2", attaches_to=["NN1"]),
    ])
    check([rule.affix for rule in rules]
          == [PLURAL, family("-s", "NN2", accent="GenAm"), family("-z", "NN2")],
          f"families by lemma, pos and accent (got "
          f"{[rule.affix for rule in rules]})")
    check(rules[0].rewrite("bus", "NN1") == "buses",
          "a variant record selects within its accent's family")


def test_only_productive_suffixes_generate():
    rules = load([
        record("-s", "NN2", attaches_to=["NN1"], productive=False),
        record("anti-", "PRE", attaches_to=["AJ0"]),
    ])
    check(rules == [],
          f"a witness-only suffix and a prefix yield no rules (got {rules!r})")


def test_a_record_stating_no_stems_admits_every_stem():
    """Nothing stated rules no stem out, as shaw-spell-editor's stem_poses
    reads it."""
    for stemless, described in ((record("-'s", "POS"), "with no attaches_to"),
                                (record("-'s", "POS", attaches_to=[]),
                                 "with an empty attaches_to"),
                                (record("-'s", "POS") | {"attaches_to": None},
                                 "with a null attaches_to")):
        [rule] = load([stemless])
        check(all(rule.admits(tag) for tag in inflection_rules.STEM_TAGS),
              f"a record {described} admits every stem tag")


def test_selection_is_among_the_records_admitting_the_stem():
    """`-'` and `-'s` share a lemma: a plural stem takes the bare apostrophe,
    a singular one `'s`."""
    rules = load([
        record("-'s", "POS", attaches_to=["NN1", "NP0"], lemma="-'s"),
        record("-'", "POS", attaches_to=["NN2"], lemma="-'s"),
    ])
    [possessive] = rules
    check(possessive.rewrite("dog", "NN1") == "dog's", "dog NN1 takes 's")
    check(possessive.rewrite("dogs", "NN2") == "dogs'", "dogs NN2 takes '")
    check(possessive.rewrite("dog", "VVI") is None,
          "a stem no record admits takes nothing")
    check(possessive.licenses({Reading("NN2")})
          and possessive.licenses({Reading("NP0")})
          and not possessive.licenses({Reading("VVI")}),
          "licensing is the union of the records' stems")


def test_no_elsewhere_means_no_form():
    [rule] = load([record("-ies", "NN2", attaches_to=["NN1"],
                          rules={"Latn": [{"condition": "y", "strip": "y"}]})])
    check(rule.rewrite("city", "NN1") == "cities", "a matched stem takes it")
    check(rule.rewrite("dog", "NN1") is None,
          "a family with no elsewhere does not attach to an unmatched stem")


def test_two_forms_for_one_stem_are_refused():
    [rule] = load([
        record("-s", "NN2", attaches_to=["NN1"], lemma="-s",
               rules={"Latn": [{"condition": "s"}]}),
        record("-es", "NN2", attaches_to=["NN1"], lemma="-s",
               rules={"Latn": [{"condition": "[sx]"}]}),
    ])
    check_raises(lambda: rule.rewrite("bus", "NN1"), ValueError, "not one",
                 "overlapping conditions selecting two forms are refused")
    check(rule.rewrite("box", "NN1") == "boxes",
          "a stem only one condition matches is unaffected")


def test_latin_conditions_match_the_lower_cased_stem():
    [rule] = load([
        record("-s", "NN2", attaches_to=["NN1"], lemma="-s"),
        record("-es", "NN2", attaches_to=["NN1"], lemma="-s",
               rules={"Latn": [{"condition": "[sx]"}]}),
    ])
    check(rule.rewrite("BOX", "NN1") == "BOXes",
          f"`BOX` matches `[sx]` (got {rule.rewrite('BOX', 'NN1')!r})")


def test_malformed_data_is_refused():
    check_raises(
        lambda: load([record("-s", "NN2", attaches_to="NN1")]),
        ValueError, "not a list",
        "an attaches_to that is not a list is refused")
    check_raises(
        lambda: load([record("-s", "NN2", attaches_to=["VVB"])]),
        ValueError, "'VVB'",
        "a tag outside the closed stem vocabulary is refused (verb stems "
        "are VVI)")
    check_raises(
        lambda: load([record("-'s", "POS", attaches_to=["NP0", "NN1"])]),
        ValueError, "sorted",
        "an unsorted attaches_to is refused")
    check_raises(
        lambda: load([record("-s", "NN2", attaches_to=["NN1"], shavian="𐑟")],
                     script="shavian"),
        ValueError, "does not lead with",
        "a suffix hyphenated in Latin only is refused")
    check_raises(
        lambda: load([], script="cyrillic"),
        KeyError, "cyrillic",
        "a script with no spelling field is refused")
    check_raises(
        lambda: load([record("-s", "NN2", attaches_to=["NN1"],
                             rules={"Latn": [{"condition": "(s|x)"}]})]),
        ValueError, "restricted",
        "a condition outside the restricted pattern language is refused")
    check_raises(
        lambda: load([record("-s", "NN2", attaches_to=["NN1"],
                             rules={"Latn": [{"when": "s"}]})]),
        ValueError, "condition",
        "a rule stating no condition is refused")
    check_raises(
        lambda: load([record("-s", "NN2", attaches_to=["NN1"],
                             rules={"Cyrl": ELSEWHERE})]),
        ValueError, "Cyrl",
        "rules for a script with no spelling field are refused")


def loaded_with_report(records):
    """`load(records)` and what it printed."""
    report = io.StringIO()
    with contextlib.redirect_stdout(report):
        rules = load(records)
    return rules, report.getvalue()


def test_a_family_is_always_priced():
    """Zero happens: a family counted zero is priced at the floor, and
    records disagreeing on the count give the largest. Both are reported so
    the data stays visible."""
    rules, report = loaded_with_report(
        [record("-like", "AJ0", attaches_to=["NN1"], count=0)])
    like = family("-like", "AJ0")
    weight = affix_weights.load(rules).log_weight(like)
    expected = math.log(affix_weights.UNKNOWN_FREQUENCY_FLOOR
                        / affix_weights.FAMILY_COUNT_DENOMINATOR)
    check(abs(weight - expected) < 1e-12,
          f"a family counted zero is priced at the floor (got {weight})")
    check(like in report and "zero" in report,
          f"the zero-count family is reported (got {report!r})")

    rules, report = loaded_with_report(
        [record("-s", "NN2", attaches_to=["NN1"], lemma="-s"),
         record("-es", "NN2", attaches_to=["NN1"], lemma="-s", count=7)])
    check([(rule.affix, rule.family_count) for rule in rules]
          == [(PLURAL, 1000)],
          "records disagreeing on the family count give the largest")
    check(PLURAL in report and "disagreeing" in report,
          f"the disagreeing family is reported (got {report!r})")


def test_the_stem_ending_selects_the_allomorph():
    """A conditioned allomorph wins over the elsewhere one, and `strip`
    removes stem letters before the ending is added."""
    [rule] = load([
        record("-s", "NN2", attaches_to=["NN1"], lemma="-s"),
        record("-es", "NN2", attaches_to=["NN1"], lemma="-s",
               rules={"Latn": [{"condition": "[cs]h"}, {"condition": "[sxz]"}]}),
        record("-ies", "NN2", attaches_to=["NN1"], lemma="-s",
               rules={"Latn": [{"condition": "[^aeiou]y", "strip": "y"}]}),
    ])
    for stem, expected in (("dog", "dogs"), ("box", "boxes"),
                           ("church", "churches"), ("city", "cities"),
                           ("day", "days"), ("soliloquy", "soliloquys")):
        got = rule.rewrite(stem, "NN1")
        check(got == expected, f"{stem!r} -> {expected!r} (got {got!r})")
    check(rule.graft_for("city", "NN1") == (3, "ies"),
          "a stripped stem mounts the ending off the letters it kept")


def test_each_script_selects_its_own_allomorph():
    """The scripts' rules are independent: an allomorph conditioned in one
    script and stating nothing in the other is absent there."""
    records = [
        record("-s", "NN2", attaches_to=["NN1"], shavian="-𐑟", lemma="-s"),
        record("-s", "NN2", attaches_to=["NN1"], shavian="-𐑕", lemma="-s",
               rules={"Shaw": [{"condition": "[𐑐𐑑𐑒]"}]}),
        record("-ies", "NN2", attaches_to=["NN1"], shavian="-𐑟", lemma="-s",
               rules={"Latn": [{"condition": "[^aeiou]y", "strip": "y"}]}),
    ]
    [latin] = load(records)
    [shavian] = load(records, script="shavian")
    check(latin.rewrite("cat", "NN1") == "cats"
          and latin.rewrite("city", "NN1") == "cities",
          "Latin selects among its own conditions")
    check(shavian.rewrite("𐑒𐑨𐑑", "NN1") == "𐑒𐑨𐑑𐑕"
          and shavian.rewrite("𐑛𐑪𐑜", "NN1") == "𐑛𐑪𐑜𐑟",
          "Shavian selects among its own conditions")


def test_conditions_are_the_editors_language():
    for condition, why in (("[a-z]", "a range"), ("Y", "upper-case Latin"),
                           ("[a]", "a one-member class"),
                           ("𐑐", "a Shavian letter in a Latin condition")):
        check_raises(
            lambda: load([record("-s", "NN2", attaches_to=["NN1"],
                                 rules={"Latn": [{"condition": condition}]})]),
            ValueError, "restricted", f"{why} is refused")
    [rule] = load([record("-s", "NN2", attaches_to=["NN1"],
                          rules={"Latn": [{"condition": "[^a]"}]})])
    check(rule.rewrite("dog", "NN1") == "dogs",
          "a one-member negated class is accepted")


def test_a_stripped_stem_is_matched_as_lower_case():
    [rule] = load([record("-ies", "NN2", attaches_to=["NN1"],
                          rules={"Latn": [{"condition": "[^aeiou]y",
                                           "strip": "y"}]})])
    check(rule.rewrite("CITY", "NN1") == "CITies",
          f"`CITY` is matched and stripped as `city` "
          f"(got {rule.rewrite('CITY', 'NN1')!r})")


def test_a_doubled_hyphen_keeps_one():
    """A productive affix that is itself hyphenated (`--like`) is spelled
    with one hyphen on the stem."""
    entry = record("--like", "AJ0", attaches_to=["NN1"], shavian="--LAIK")
    [latin] = load([entry])
    check(latin.rewrite("dog", "NN1") == "dog-like",
          f"`--like` grafts `-like` (got {latin.rewrite('dog', 'NN1')!r})")
    [shavian] = load([entry], script="shavian")
    check(shavian.rewrite("DOG", "NN1") == "DOG-LAIK",
          f"so does its Shavian (got {shavian.rewrite('DOG', 'NN1')!r})")


def test_prefix_records_are_parked():
    rules = load([record("non--", "PRE", attaches_to=["AJ0"]),
                  record("anti-", "PRE", attaches_to=["AJ0"]),
                  record("-s", "NN2", attaches_to=["NN1"])])
    check([rule.affix for rule in rules] == [PLURAL],
          "a prefix, productive or not, grafts nothing")


def test_a_slot_no_rule_produces_refuses_the_build():
    """A dictionary marking a slot under a superseded name would suppress
    nothing, and `women` would be joined by a generated `womans`."""
    rules = load([record("-s", "NN2", attaches_to=["NN1"])])

    def exit_code(readings_by_surface):
        try:
            build_trie.refuse_unknown_suppressed_slots(
                "latin", rules, readings_by_surface)
        except SystemExit as exit_call:
            return exit_call.code
        return None

    check(exit_code({"woman": {Reading("NN1", frozenset({"NN2"}))}}) is None,
          "a slot the plural rule produces is accepted")
    code = exit_code({"woman": {Reading("NN1", frozenset({"plural"}))}})
    check(code == 1, f"a slot no rule produces refuses with exit 1 (got {code})")


def main():
    for test in (
        test_attaches_to_decides_which_stems_a_suffix_licenses,
        test_a_suppressed_slot_overrides_the_attachment,
        test_one_rule_per_family_in_order,
        test_a_family_is_its_lemma_pos_and_accent,
        test_only_productive_suffixes_generate,
        test_a_record_stating_no_stems_admits_every_stem,
        test_selection_is_among_the_records_admitting_the_stem,
        test_no_elsewhere_means_no_form,
        test_two_forms_for_one_stem_are_refused,
        test_latin_conditions_match_the_lower_cased_stem,
        test_malformed_data_is_refused,
        test_a_family_is_always_priced,
        test_the_stem_ending_selects_the_allomorph,
        test_each_script_selects_its_own_allomorph,
        test_conditions_are_the_editors_language,
        test_a_stripped_stem_is_matched_as_lower_case,
        test_a_doubled_hyphen_keeps_one,
        test_prefix_records_are_parked,
        test_a_slot_no_rule_produces_refuses_the_build,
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
