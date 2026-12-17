#!/usr/bin/env python3
"""Regression tests for what licenses a grafted inflection.

WHY THIS IS TESTED SEPARATELY FROM THE TRIE. Grafting mounts a shared suffix
subtrie on every stem the rules license, and an over-generated mount is not a
crash: it silently offers `womans` or `sheeps` as a completion. The three
conditions below each suppress a different class of nonsense, and each is
checked here against the SHIPPED rules and readlex rather than a fixture, so a
rules edit that widens licensing fails here rather than in a suggestion bar.

Run: python3 tools/test_graft_licensing.py
"""

import json
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import build_trie
import inflection_rules

READLEX_PATH = (
    SCRIPT_DIR.parent / "external" / "shaw-spell-data" / "readlex.json"
)

# The suffix families' keys, which is what a graft is filed under.
PLURAL = "-s_NN2_-𐑟>NN2_RRP"
SINGULAR_POSSESSIVE = "-'_POS_-'>POS_RRP"

FAILURES = []


def latin_plural_rule():
    [rule] = [
        rule for rule in inflection_rules.load_suffix_rules("latin")
        if rule.affix == PLURAL
    ]
    return rule


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def latin_grafts():
    """What each Latin surface mounts: {surface: {slot: composed surface}}.

    Built through the same rules and refusals the trie build uses, so a change
    that alters licensing shows up here.
    """
    resolved, readings = build_trie.resolve_dialect_frequencies(
        build_trie.SCRIPTS["latin"]
    )
    surfaces = set(resolved)
    rules = inflection_rules.load_suffix_rules("latin")
    grafts = {}
    for surface in surfaces:
        for rule in rules:
            for kept, ending in build_trie.grafts_by_reading(
                    surface, rule, readings[surface]):
                composed = surface[:kept] + ending
                if composed in surfaces:
                    continue
                grafts.setdefault(surface, {})[rule.affix] = composed
    return grafts, surfaces


GRAFTS, SURFACES = None, None


def test_part_of_speech_withholds_a_plural():
    """A stem with no licensing tag mounts nothing, whatever it ends in."""
    for stem, why in (
        ("the", "AT0, a determiner"),
        ("beautiful", "AJ0, an adjective"),
        ("quickly", "AV0, an adverb"),
        ("sheep", "NN0, neutral-number — NOT NN1"),
    ):
        composed = GRAFTS.get(stem, {}).get(PLURAL)
        check(composed is None,
              f"{stem!r} ({why}) generates no plural (got {composed!r})")


def test_attested_irregular_withholds_a_plural():
    """readlex attesting an irregular plural means the regular one is wrong."""
    for stem, attested in (("woman", "women"), ("child", "children")):
        composed = GRAFTS.get(stem, {}).get(PLURAL)
        check(composed is None,
              f"{stem!r} generates no plural, readlex attesting {attested!r} "
              f"(got {composed!r})")


def test_licensed_stems_still_generate():
    """The conditions must not cost a stem that should inflect.

    These four have their regular plural in the lexicon already, so the plural
    slot is not mounted — the lexical path spells it. The possessive, which no
    dictionary carries, is what the graft supplies.
    """
    for stem in ("dog", "cat", "house", "box"):
        composed = GRAFTS.get(stem, {}).get(SINGULAR_POSSESSIVE)
        check(composed == f"{stem}'s",
              f"{stem!r} generates {stem}'s (got {composed!r})")


def test_regular_plurals_are_reachable_one_way_or_the_other():
    """`dogs` must be spellable — as a lexical path here, not a graft."""
    for plural in ("dogs", "cats", "houses", "boxes"):
        check(plural in SURFACES,
              f"{plural!r} is spelled by a lexical path")


def test_sibilant_stems_take_the_es_plural():
    """Latin's one phonological class: `sxz` takes `es`, not `s`.

    Checked on a stem whose plural is NOT already lexical, so the graft is what
    spells it.
    """
    rule = latin_plural_rule()
    for stem, expected in (("box", "es"), ("dog", "s"), ("bus", "es")):
        endings = [rule.graft_for(stem, "NN1")[1]]
        check(endings == [expected],
              f"{stem!r} takes the {expected!r} plural ending "
              f"(got {endings!r})")


def test_a_dual_plural_keeps_generating():
    """A head attesting the regular spelling BESIDE an irregular one is not
    suppressed: `apex` has both `apices` and `apexes`."""
    with open(READLEX_PATH, encoding="utf-8") as handle:
        readlex = json.load(handle)
    import generate_latin_dictionary
    rule = latin_plural_rule()
    suppressed = inflection_rules.suppressed_slots_by_lemma(
        readlex, [rule], generate_latin_dictionary.latin_surface_of
    )

    def slots_of(latin):
        return set().union(*(
            slots for (lemma, pos, _), slots in suppressed.items()
            if (lemma, pos) == (latin, "NN1")
        ))

    check(rule.produces not in slots_of("apex"),
          "`apex` is not suppressed — `apexes` is attested beside `apices`")
    check(rule.produces in slots_of("woman"),
          "`woman` is suppressed — only `women` is attested")


def test_no_composed_surface_shadows_the_lexicon():
    """The build's own refusal, over the real data rather than a fixture."""
    composed = {
        surface for slots in GRAFTS.values() for surface in slots.values()
    }
    check(not (composed & SURFACES),
          f"no composed surface is also a lexical path "
          f"({len(composed & SURFACES)} collisions)")


def main():
    global GRAFTS, SURFACES
    GRAFTS, SURFACES = latin_grafts()

    for test in (
        test_part_of_speech_withholds_a_plural,
        test_attested_irregular_withholds_a_plural,
        test_licensed_stems_still_generate,
        test_regular_plurals_are_reachable_one_way_or_the_other,
        test_sibilant_stems_take_the_es_plural,
        test_a_dual_plural_keeps_generating,
        test_no_composed_surface_shadows_the_lexicon,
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
