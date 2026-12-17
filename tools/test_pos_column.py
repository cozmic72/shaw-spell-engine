#!/usr/bin/env python3
"""Regression tests for the part-of-speech column's round trip.

THE DEFECT THIS PINS. The writer (then `format_tags`) joined a set on `,`
without asking whether each member survived the join, so three tag values were
written as text the
reader could not tell from a legitimate column. An empty tag vanished into an
adjacent separator: `{'AJ0', ''}` wrote `,AJ0` and read back as `{'', 'AJ0'}`.
A separator-bearing tag split in two: `{'A,B'}` wrote `A,B` and read back as
`{'A', 'B'}`. A tag equal to the no-tags marker erased itself: `{'-'}` wrote
`-` and read back as `set()`.

The first is the one readlex can reach, from either generator that builds
tags out of it: `generate_dictionary.py` and `generate_latin_dictionary.py`
both do `entry.get('pos', '')` and add the result unconditionally, so any entry
lacking a `pos` key, for a spelling that ALSO has a tagged entry, yields
exactly `{'AJ0', ''}`. Readlex has no such entry today, which is why this went
unnoticed — it is upstream data, and the owner has said the tags are not yet
reliable and the inflections not yet pruned.

Both sides validate, because they fail differently: the writer's check catches
a generator assembling a bad tag, the reader's catches a file that predates the
check or was edited by hand. All three rejected values lie outside readlex's
`[A-Z0-9+]+`, so no real tag is refused.

Run: python3 tools/test_pos_column.py
"""

import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

import pos_column
from pos_column import Reading as R

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def check_raises(call, expected_fragment, message):
    """Check that `call` raises a ValueError whose message names the fault."""
    try:
        result = call()
    except ValueError as error:
        check(expected_fragment in str(error),
              f"{message} (message names {expected_fragment!r})")
    else:
        check(False, f"{message} — no raise, got {result!r}")


def test_empty_tag_is_rejected_on_write():
    """The readlex-reachable case: a missing `pos` key unioned with a real tag."""
    check_raises(lambda: pos_column.format_readings({R("AJ0"): 1, R(""): 1}),
                 "empty part-of-speech tag",
                 "format_readings rejects an empty tag beside a real one")
    check_raises(lambda: pos_column.format_readings({R(""): 1}),
                 "empty part-of-speech tag",
                 "format_readings rejects a lone empty tag")


def test_separator_bearing_tag_is_rejected_on_write():
    """One tag containing a comma would read back as two."""
    check_raises(lambda: pos_column.format_readings({R("A,B"): 1}),
                 "contains the separator",
                 "format_readings rejects a tag containing the separator")


def test_none_marker_as_tag_is_rejected_on_write():
    """A tag spelled like the no-tags marker would erase itself on read."""
    check_raises(lambda: pos_column.format_readings({R(pos_column.NONE): 1}),
                 "marker for no tags",
                 "format_readings rejects a tag equal to the no-tags marker")
    check_raises(lambda: pos_column.format_readings({R("AJ0"): 1, R(pos_column.NONE): 1}),
                 "marker for no tags",
                 "format_readings rejects the marker beside a real tag")


def test_valid_tag_sets_round_trip_unchanged():
    """The check must cost nothing a real tag set needs."""
    for tags in (
        {"AJ0", "NN1", "VVB", "VVI"},   # `absent`, the four-way case
        {"VM0+XX0"},                    # `+` is the intra-tag compound joiner
        {"NN1"},
        set(),                          # legitimately no tags
    ):
        readings = {
            R(tag): rank * 1000 for rank, tag in enumerate(sorted(tags))
        }
        column = pos_column.format_readings(readings)
        check(pos_column.parse_readings(column, "roundtrip", 1) == readings,
              f"{sorted(tags)} round-trips through {column!r} unchanged")


def test_bad_column_is_rejected_on_read():
    """A hand-edited or stale file must not depend on the writer being right."""
    for column, fragment, description in (
        (",AJ0:1", "empty part-of-speech tag", "leading separator"),
        ("AJ0:1,", "empty part-of-speech tag", "trailing separator"),
        ("A:1,,B:1", "empty part-of-speech tag", "doubled separator"),
        ("AJ0:1,-", "the marker for no tags", "no-tags marker as a member"),
        ("-,AJ0:1", "the marker for no tags", "no-tags marker first"),
    ):
        check_raises(lambda column=column: pos_column.parse_readings(column, "hand-edited.txt", 7),
                     fragment,
                     f"parse_readings rejects {description} in {column!r}")


def test_suppressed_slots_round_trip_alongside_tags():
    """A suppressed slot rides the column without colliding with a tag."""
    for readings in (
        {R("NN1", frozenset({"NN2"})): 151864},
        {R("NN1", frozenset({"NN2"})): 5, R("VVB"): 7},
        {R("NN1"): 0},
        {R("VVI", frozenset({"VVD", "VVN"})): 12},
        # a homograph's two readings
        {R("NN1"): 104012, R("NN1", frozenset({"NN2"})): 9443},
    ):
        column = pos_column.format_readings(readings)
        check(pos_column.parse_readings(column, "roundtrip", 1) == readings,
              f"{sorted(readings)} round-trips through {column!r}")


def test_suppression_with_no_reading_is_rejected_on_read():
    """Suppression belongs to a reading, so a slot with no tag before it is a
    file from the surface-keyed format, not a value."""
    check_raises(lambda: pos_column.parse_readings("-NN2", "stale.txt", 4),
                 "name no part of speech",
                 "parse_readings rejects a suppressed slot with no reading")


def test_tag_spelled_like_a_suppressed_slot_is_rejected_on_write():
    """A tag carrying the prefix would read back as a suppressed slot."""
    check_raises(lambda: pos_column.format_readings({R("-NN2"): 1}),
                 "would read back as a suppressed slot",
                 "format_readings rejects a tag spelled like a suppressed slot")


def test_empty_suppressed_slot_is_rejected_on_write():
    """An empty slot name would spell the bare no-tags marker."""
    check_raises(lambda: pos_column.format_readings({R("NN1", frozenset({""})): 1}),
                 "empty suppressed slot name",
                 "format_readings rejects an empty suppressed slot name")


def test_reading_frequencies_round_trip_in_their_own_syntax():
    """Each reading carries its own count, written after its tag and before
    its suppressed slots, so a homograph's readings keep different counts."""
    readings = {
        R("NN1"): 104012,
        R("NN1", frozenset({"NN2"})): 9443,
        R("VVB"): 2160,
    }
    column = pos_column.format_readings(readings)
    check(column == "NN1:104012,NN1:9443-NN2,VVB:2160",
          f"readings are written as TAG:FREQUENCY-SLOT (got {column!r})")
    check(pos_column.parse_readings(column, "roundtrip", 1) == readings,
          f"{column!r} reads back with each reading's own frequency")


def test_malformed_reading_frequency_is_rejected_on_read():
    """A reading without a usable count must not pass as some default."""
    for column, fragment, description in (
        ("NN1", "carries no ':' frequency", "a reading with no frequency"),
        ("AJ0:5,NN1", "carries no ':' frequency",
         "one reading of several with no frequency"),
        ("NN1-NN2", "carries no ':' frequency",
         "a suppressing reading with no frequency"),
        ("NN1:", "not a non-negative integer", "an empty frequency"),
        ("NN1:abc", "not a non-negative integer", "a non-numeric frequency"),
        ("NN1:1.5", "not a non-negative integer", "a fractional frequency"),
        ("NN1:+5", "not a non-negative integer", "a signed frequency"),
        ("NN1:-5", "not a non-negative integer", "a negative frequency"),
        ("NN1: 5", "not a non-negative integer", "a padded frequency"),
        ("NN1:\u0665", "not a non-negative integer", "a non-ASCII digit"),
        ("NN1:1:2", "not a non-negative integer", "two frequencies"),
        ("NN1:5,NN1:7", "appears twice", "one reading with two frequencies"),
    ):
        check_raises(
            lambda column=column: pos_column.parse_readings(
                column, "bad.txt", 2),
            fragment,
            f"parse_readings rejects {description} in {column!r}")


def test_malformed_reading_frequency_is_rejected_on_write():
    """A generator handing over a count the column cannot carry fails there."""
    for frequency, description in (
        (-1, "a negative frequency"),
        ("5", "a frequency that is text"),
        (1.5, "a fractional frequency"),
        (None, "a missing frequency"),
        (True, "a boolean frequency"),
    ):
        check_raises(
            lambda frequency=frequency: pos_column.format_readings(
                {R("NN1"): frequency}),
            "not a non-negative integer",
            f"format_readings rejects {description}")


def test_frequency_prefix_inside_a_tag_or_slot_is_rejected_on_write():
    """A `:` inside a tag or slot would read back as a frequency."""
    check_raises(lambda: pos_column.format_readings({R("NN1:5"): 1}),
                 "would read back as a frequency",
                 "format_readings rejects a tag containing the frequency prefix")
    check_raises(
        lambda: pos_column.format_readings({R("NN1", frozenset({"NN2:5"})): 1}),
        "would read back as two entries",
        "format_readings rejects a slot containing the frequency prefix")


def test_empty_column_still_raises():
    """The pre-existing check, pinned so the new ones cannot displace it."""
    check_raises(lambda: pos_column.parse_readings("", "truncated.txt", 3),
                 "empty part-of-speech column",
                 "parse_readings still rejects an empty column")


def test_generated_files_parse():
    """Every shipped artefact's column must survive the stricter reader.

    `latin-word-frequencies.txt` is excluded because it has no tag column to
    check: `generate_latin_dictionary.py` writes it as `word<TAB>frequency`,
    dropping the tags it holds in memory, where `generate_dictionary.py` writes
    a third column for the Shavian variants. That asymmetry predates this check.
    """
    resources = SCRIPT_DIR.parent / "Resources"
    for path, column_index, field_count in (
        [(resources / f"{variant}-dictionary.txt", 3, 4)
         for variant in ("latin", "shavian-gb", "shavian-us")]
        + [(SCRIPT_DIR / f"{variant}-word-frequencies.txt", 2, 3)
           for variant in ("shavian-gb", "shavian-us")]
    ):
        if not path.exists():
            print(f"  skip {path.name} not generated")
            continue
        rows = 0
        for line_number, line in enumerate(
            path.read_text(encoding="utf-8").splitlines(), start=1
        ):
            if not line:
                continue
            fields = line.split("\t")
            if len(fields) != field_count:
                continue
            pos_column.parse_readings(fields[column_index], path, line_number)
            rows += 1
        check(rows > 0, f"{path.name}: all {rows} tag columns parse")


def main():
    for test in (
        test_empty_tag_is_rejected_on_write,
        test_separator_bearing_tag_is_rejected_on_write,
        test_none_marker_as_tag_is_rejected_on_write,
        test_valid_tag_sets_round_trip_unchanged,
        test_bad_column_is_rejected_on_read,
        test_suppressed_slots_round_trip_alongside_tags,
        test_suppression_with_no_reading_is_rejected_on_read,
        test_tag_spelled_like_a_suppressed_slot_is_rejected_on_write,
        test_empty_suppressed_slot_is_rejected_on_write,
        test_reading_frequencies_round_trip_in_their_own_syntax,
        test_malformed_reading_frequency_is_rejected_on_read,
        test_malformed_reading_frequency_is_rejected_on_write,
        test_frequency_prefix_inside_a_tag_or_slot_is_rejected_on_write,
        test_empty_column_still_raises,
        test_generated_files_parse,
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
