#!/usr/bin/env python3
"""The part-of-speech column shared by the dictionary and frequency files.

Grafting licenses a regular inflection per stem READING, and that licensing is
POS-conditioned — `dog` takes a plural, `quickly` does not — so the tag readlex
carries has to survive the trip from readlex to the trie builder. The column is
NOT stored in the trie; it is an input to generating one.

A surface carries a SET of readings, not one: 22,047 of readlex's 80,910 Latin
surfaces are spelled the same under two or more parts of speech, up to eight
(`absent` is AJ0, NN1, VVB and VVI). Collapsing to one would silently drop the
licensing for the others.

A reading also carries its SUPPRESSED SLOTS: the parts of speech an affix
produces that readlex attests irregularly for that reading (`woman` NN1 ->
`women`), so no regular form may be generated there. Only readlex's lemma links
know that, and they are gone once the dictionary is flat, so the column carries
the mark the rest of the way. Suppression belongs to the reading, not the
surface: Shavian `𐑣𐑺` spells `hair` and `Herr`, and only `Herr`'s attested
`Herren` rules out a regular plural.

A reading also carries its own FREQUENCY. A surface's count aggregates its
readings, but a generated inflection is priced from the stem reading it
inflects: `lead` is counted far more often as an adjective than as a noun, and
only the noun takes a plural.

Readlex tags match `[A-Z0-9+]+` across all 114,350 entries, `+` being the
intra-tag compound joiner (`VM0+XX0`), so none of `,`, `-` or `:` can occur
inside one. A reading is written as its tag, `:FREQUENCY`, then `-SLOT` for
each suppressed slot (`NN1:9443-NN2`), and readings are separated by `,`.
"""

import re
from typing import NamedTuple

PROPER_NOUN_TAG = "NP0"


def is_proper_noun(pos: str) -> bool:
    return PROPER_NOUN_TAG in pos

SEPARATOR = ","

FREQUENCY_PREFIX = ":"

_FREQUENCY_TEXT = re.compile(r"[0-9]+")

# Introduces a suppressed slot after a reading's tag; outside readlex's
# `[A-Z0-9+]+`, so it cannot occur inside a tag.
SUPPRESSED_SLOT_PREFIX = "-"

# Stands for "no readings". Readlex gives every entry a tag, so this can only
# arise from a row assembled without one; it is spelled with a character no tag
# can contain so it stays distinguishable from an empty column, which is a parse
# error rather than a value.
NONE = SUPPRESSED_SLOT_PREFIX


class Reading(NamedTuple):
    """A reading's identity. Its frequency is not part of it: two readlex
    entries can spell the same reading of one surface, and the generator
    combining their counts must find them equal."""
    tag: str
    suppressed: frozenset = frozenset()


def _reject_unrepresentable(tag, context):
    """Raise unless `tag` survives the round trip through the column's text.

    All rejected values are outside readlex's `[A-Z0-9+]+`, so refusing them
    costs no real tag.
    """
    if not tag:
        raise ValueError(
            f"{context}: empty part-of-speech tag — expected a tag matching "
            f"[A-Z0-9+]+"
        )
    if SEPARATOR in tag:
        raise ValueError(
            f"{context}: part-of-speech tag {tag!r} contains the separator "
            f"{SEPARATOR!r} — it would read back as two tags"
        )
    if FREQUENCY_PREFIX in tag:
        raise ValueError(
            f"{context}: part-of-speech tag {tag!r} contains "
            f"{FREQUENCY_PREFIX!r} — it would read back as a frequency"
        )
    if SUPPRESSED_SLOT_PREFIX in tag:
        raise ValueError(
            f"{context}: part-of-speech tag {tag!r} contains "
            f"{SUPPRESSED_SLOT_PREFIX!r} — it would read back as a suppressed "
            f"slot, or as the marker for no tags"
        )


def _reject_unrepresentable_slot(slot, context):
    """Raise unless `slot` survives the round trip as a suppressed slot."""
    if not slot:
        raise ValueError(f"{context}: empty suppressed slot name")
    for reserved in (SEPARATOR, SUPPRESSED_SLOT_PREFIX, FREQUENCY_PREFIX):
        if reserved in slot:
            raise ValueError(
                f"{context}: suppressed slot {slot!r} contains {reserved!r} — "
                f"it would read back as two entries"
            )


def _reject_unrepresentable_frequency(frequency, context):
    if type(frequency) is not int or frequency < 0:
        raise ValueError(
            f"{context}: reading frequency {frequency!r} is not a "
            f"non-negative integer"
        )


def _format_reading(reading, frequency, context):
    _reject_unrepresentable(reading.tag, context)
    _reject_unrepresentable_frequency(frequency, context)
    for slot in reading.suppressed:
        _reject_unrepresentable_slot(slot, context)
    return f"{reading.tag}{FREQUENCY_PREFIX}{frequency}" + "".join(
        SUPPRESSED_SLOT_PREFIX + slot for slot in sorted(reading.suppressed)
    )


def format_readings(frequency_by_reading):
    """Render a {Reading: frequency} map as the column's text, sorted so output
    is stable. No readings spells `NONE`."""
    entries = [
        _format_reading(reading, frequency, "part-of-speech column")
        for reading, frequency in frequency_by_reading.items()
    ]
    return SEPARATOR.join(sorted(entries)) if entries else NONE


def _parse_reading(entry, context):
    if entry == NONE:
        raise ValueError(
            f"{context}: {NONE!r} among readings — it is the marker for no tags"
        )
    head, *slots = entry.split(SUPPRESSED_SLOT_PREFIX)
    if not head and slots:
        raise ValueError(
            f"{context}: suppressed slot(s) {entry!r} name no part of speech "
            f"to belong to"
        )
    tag, has_frequency, frequency = head.partition(FREQUENCY_PREFIX)
    _reject_unrepresentable(tag, context)
    if not has_frequency:
        raise ValueError(
            f"{context}: reading {entry!r} carries no {FREQUENCY_PREFIX!r} "
            f"frequency — written by a generator that predates reading "
            f"frequencies"
        )
    if not _FREQUENCY_TEXT.fullmatch(frequency):
        raise ValueError(
            f"{context}: reading {entry!r} has frequency {frequency!r}, not a "
            f"non-negative integer"
        )
    for slot in slots:
        _reject_unrepresentable_slot(slot, context)
    return Reading(tag, frozenset(slots)), int(frequency)


def parse_readings(column, source, line_number):
    """Read the column's text back as a {Reading: frequency} map, refusing an
    empty column.

    An empty column is indistinguishable from a trailing tab, so accepting it
    would let a truncated row pass as a tagless word.

    The members are validated too: this file may predate the writer's checks or
    have been hand-edited, so a well-formed writer is no guarantee here.
    """
    if not column:
        raise ValueError(
            f"{source}:{line_number}: empty part-of-speech column — expected "
            f"readings separated by {SEPARATOR!r}, or {NONE!r} for none"
        )
    if column == NONE:
        return {}
    context = f"{source}:{line_number}"
    frequency_by_reading = {}
    for entry in column.split(SEPARATOR):
        reading, frequency = _parse_reading(entry, context)
        if reading in frequency_by_reading:
            raise ValueError(
                f"{context}: reading {entry!r} appears twice — which "
                f"frequency it carries is ambiguous"
            )
        frequency_by_reading[reading] = frequency
    return frequency_by_reading
