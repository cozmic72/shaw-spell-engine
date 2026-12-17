#!/usr/bin/env python3
"""The log-frequency weight each grafted affix is priced with.

Upstream encodes an affix's weight in its family's frequency count, so the
weight is that count over one denominator, and nothing is fitted here.
"""

import math

# The count a zero is priced as: uncounted, not absent. Applied to a stem
# reading's frequency and to an affix family's count alike. MUST match
# `AutocompleteTrie.unknownFrequencyFloor` in Swift, which applies it to a
# stored word's frequency at the same point.
UNKNOWN_FREQUENCY_FLOOR = 2

# With the plural's family count (17,758,705 at data 9ac9e65), this prices a
# plural about 2.0 nats below its stem, there being no surcharge on top: the
# owner dropped it.
FAMILY_COUNT_DENOMINATOR = 131_000_000

# Produced tags whose affixes spell one surface off one reading (`-ed` as past
# tense and as participle), counted once rather than summed.
SAME_SURFACE_TAKES_ONE_NOT_THE_SUM = [("VVD", "VVN")]


class AffixWeights:
    """Every affix's log weight, and which affixes spell one surface as
    alternatives rather than as separate words."""

    def __init__(self, log_weight_by_affix, twin_groups):
        self._log_weight_by_affix = log_weight_by_affix
        self._twin_group_by_affix = {}
        for group in twin_groups:
            members = frozenset(group)
            for affix in group:
                if affix in self._twin_group_by_affix:
                    raise ValueError(f"{affix!r} is in two twin groups")
                self._twin_group_by_affix[affix] = members

    def log_weight(self, affix):
        if affix not in self._log_weight_by_affix:
            raise ValueError(
                f"no weight for affix {affix!r} — a grafted affix must be "
                f"priced; weighted affixes are "
                f"{sorted(self._log_weight_by_affix)}"
            )
        return self._log_weight_by_affix[affix]

    def twin_group(self, affix):
        """The affixes that, producing one surface off one reading, count once
        rather than summing (`-ed` as VVD and as VVN)."""
        return self._twin_group_by_affix.get(affix, frozenset({affix}))


def load(rules):
    """The weights of `inflection_rules.SuffixRule`s, from their family
    counts."""
    log_weight_by_affix = {
        rule.affix: math.log(max(rule.family_count, UNKNOWN_FREQUENCY_FLOOR)
                             / FAMILY_COUNT_DENOMINATOR)
        for rule in rules
    }
    twin_groups = [
        sorted({rule.affix for rule in rules if rule.produces in tags})
        for tags in SAME_SURFACE_TAKES_ONE_NOT_THE_SUM
    ]
    return AffixWeights(log_weight_by_affix,
                        [group for group in twin_groups if len(group) > 1])
