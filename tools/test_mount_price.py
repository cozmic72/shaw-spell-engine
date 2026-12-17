#!/usr/bin/env python3
"""Tests for the price the trie builder stores on each mount edge.

The price is the composed surface's estimated log frequency, and it is the
whole of what the walk scores a grafted form by, so a wrong one is not a crash:
it silently reorders suggestions. The arithmetic is checked against fixtures;
where the price lands is checked against the real Latin build.

Run: python3 tools/test_mount_price.py
"""

import math
import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import affix_weights
import build_trie
import inflection_rules
from pos_column import Reading

GB = build_trie.DIALECT_GB
US = build_trie.DIALECT_US
UNIVERSAL = build_trie.DIALECT_UNIVERSAL
SCALE = build_trie.MOUNT_LOG_PRICE_SCALE

PLURAL = "-s_NN2_-𐑟>NN2_RRP"
POSSESSIVE = "-'_POS_-'>POS_RRP"

WEIGHTS = affix_weights.AffixWeights(
    {PLURAL: -2.0, POSSESSIVE: -2.5, "VVD": -1.0, "VVN": -1.0},
    [["VVD", "VVN"]],
)

# The denominator is a round number, so the plural lands near, not on, 2.0 nats.
PLURAL_COST_TOLERANCE_NATS = 0.01

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def stored(price):
    return round(math.log(price) * SCALE)


def term(stem, tag, affix, frequency_by_dialect):
    return (stem, Reading(tag), affix, frequency_by_dialect)


def test_a_single_reading_is_priced_by_its_weight():
    price = build_trie.mount_price_by_dialect(
        [term("dog", "NN1", PLURAL, {UNIVERSAL: 1000})], WEIGHTS, [UNIVERSAL])
    expected = stored(1000 * math.exp(-2.0))
    check(price == {UNIVERSAL: expected},
          f"NN1:1000 under weight -2.0 stores {expected} (got {price})")


def test_slots_spelling_one_surface_add():
    """Shavian `𐑟` is the plural and the apostrophe-free possessive at once."""
    price = build_trie.mount_price_by_dialect(
        [term("dog", "NN1", PLURAL, {UNIVERSAL: 1000}),
         term("dog", "NN1", POSSESSIVE, {UNIVERSAL: 1000})],
        WEIGHTS, [UNIVERSAL])
    expected = stored(1000 * (math.exp(-2.0) + math.exp(-2.5)))
    check(price == {UNIVERSAL: expected},
          f"plural and possessive sum to {expected} (got {price})")


def test_past_tense_and_participle_count_once():
    """`-ed` is one surface read two ways; its weights each price all of it."""
    price = build_trie.mount_price_by_dialect(
        [term("walk", "VVI", "VVD", {UNIVERSAL: 1000}),
         term("walk", "VVI", "VVN", {UNIVERSAL: 1000})],
        WEIGHTS, [UNIVERSAL])
    expected = stored(1000 * math.exp(-1.0))
    check(price == {UNIVERSAL: expected},
          f"VVD and VVN off one reading store {expected}, not their sum "
          f"(got {price})")


def test_an_uncounted_reading_is_priced_at_the_floor():
    """Floored before it is weighted, so a zero-count stem's plural still
    leads its possessive rather than tying with it at the floor."""
    plural = build_trie.mount_price_by_dialect(
        [term("x", "NN1", PLURAL, {UNIVERSAL: 0})], WEIGHTS, [UNIVERSAL])
    possessive = build_trie.mount_price_by_dialect(
        [term("x", "NN1", POSSESSIVE, {UNIVERSAL: 0})], WEIGHTS, [UNIVERSAL])
    floor = affix_weights.UNKNOWN_FREQUENCY_FLOOR
    check(plural == {UNIVERSAL: stored(floor * math.exp(-2.0))},
          f"NN1:0 is priced as NN1:{floor} (got {plural})")
    check(plural[UNIVERSAL] > possessive[UNIVERSAL],
          f"its plural still outprices its possessive ({plural} vs {possessive})")


def test_dialects_agreeing_collapse_to_the_universal_base():
    price = build_trie.mount_price_by_dialect(
        [term("dog", "NN1", PLURAL, {UNIVERSAL: 1000})], WEIGHTS, [GB, US])
    check(set(price) == {UNIVERSAL},
          f"a universal reading prices one universal entry (got {price})")


def test_dialects_disagreeing_keep_their_own_prices():
    price = build_trie.mount_price_by_dialect(
        [term("dog", "NN1", PLURAL, {GB: 1000, US: 4000})], WEIGHTS, [GB, US])
    check(price == {GB: stored(1000 * math.exp(-2.0)),
                    US: stored(4000 * math.exp(-2.0))},
          f"GB and US price from their own counts (got {price})")


def test_a_reading_one_dialect_lacks_prices_nothing_there():
    """The surface may exist in both dialects while the licensing reading
    exists in one: the other dialect has no price, so no mount."""
    price = build_trie.mount_price_by_dialect(
        [term("news", "NN1", PLURAL, {US: 1000})], WEIGHTS, [GB, US])
    check(price == {US: stored(1000 * math.exp(-2.0))},
          f"a US-only reading prices the mount in US alone (got {price})")


def test_the_shipped_rules_price_each_family_by_its_count():
    """Each family is priced by its count over the one denominator, and
    nothing else, which puts the plural about 2.0 nats below its stem."""
    rules = inflection_rules.load_suffix_rules("latin")
    weights = affix_weights.load(rules)
    for rule in rules:
        if rule.affix in (PLURAL, POSSESSIVE):
            expected = math.log(rule.family_count
                                / affix_weights.FAMILY_COUNT_DENOMINATOR)
            check(abs(weights.log_weight(rule.affix) - expected) < 1e-12,
                  f"{rule.affix} is its family count over the denominator")
    cost = -weights.log_weight(PLURAL)
    check(abs(cost - 2.0) < PLURAL_COST_TOLERANCE_NATS,
          f"a generated plural costs about 2.0 nats below its stem "
          f"(got {cost})")


def mounts_by_spelling(nodes, roots):
    """{(stem node spelling, ending's first character): log price} over the
    built trie's mount edges."""
    graft_roots = {index for index, kind in roots
                   if kind == build_trie.ROOT_KIND_GRAFT}

    def spelling(index):
        characters = []
        while index != 0:
            characters.append(nodes[index].char)
            index = nodes[index].parent
        return "".join(reversed(characters))

    return {
        (spelling(index), nodes[edge.child].char): edge.log_price_by_dialect
        for index, node in enumerate(nodes)
        for edge in node.edges if edge.child in graft_roots
    }


def test_a_mount_off_an_ancestor_is_priced_by_its_own_stem(mounts, readings):
    """`booties` mounts off the `boot` node and `acidities` off `acidit`; each
    is priced from the stem it inflects, never from the node it hangs off."""
    weights = affix_weights.load(inflection_rules.load_suffix_rules("latin"))
    plural = weights.log_weight(PLURAL)
    for node, stem in (("boot", "booty"), ("acidit", "acidity")):
        [stem_frequency] = [frequency[UNIVERSAL]
                            for reading, frequency in readings[stem].items()
                            if reading.tag == "NN1"]
        expected = stored(stem_frequency * math.exp(plural))
        price = mounts.get((node, "i"))
        check(price == {UNIVERSAL: expected},
              f"the `ies` mount off {node!r} is priced from {stem!r} "
              f"NN1:{stem_frequency} as {expected} (got {price})")


def main():
    for test in (
        test_a_single_reading_is_priced_by_its_weight,
        test_slots_spelling_one_surface_add,
        test_past_tense_and_participle_count_once,
        test_an_uncounted_reading_is_priced_at_the_floor,
        test_dialects_agreeing_collapse_to_the_universal_base,
        test_dialects_disagreeing_keep_their_own_prices,
        test_a_reading_one_dialect_lacks_prices_nothing_there,
        test_the_shipped_rules_price_each_family_by_its_count,
    ):
        print(f"\n{test.__name__}:")
        test()

    sources = build_trie.SCRIPTS["latin"]
    nodes, roots = build_trie.build_trie("latin", sources)
    _, readings = build_trie.resolve_dialect_frequencies(sources)
    print("\ntest_a_mount_off_an_ancestor_is_priced_by_its_own_stem:")
    test_a_mount_off_an_ancestor_is_priced_by_its_own_stem(
        mounts_by_spelling(nodes, roots), readings)

    print()
    if FAILURES:
        print(f"❌ {len(FAILURES)} check(s) failed")
        return 1
    print("✅ all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
