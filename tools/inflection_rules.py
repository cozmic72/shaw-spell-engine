#!/usr/bin/env python3
"""The suffix rules the trie builder grafts, and the stems readlex exempts.

The rules are shaw-spell's published `readlex-affixes.json`, read as it stands
and selected as shaw-spell-editor's `basis.select` selects them, which is the
reference. Each productive suffix record is one allomorph of a FAMILY — the
records sharing a lemma, a produced part of speech and an accent (`-s`, `-es`,
`-ies` are the NN2 family) — and carries, per script, the stem endings it takes
that allomorph after, and in `attaches_to` the stem parts of speech it admits.
For a stem of one part of speech, only the records admitting it take part;
among them the stem's ending selects, a Latin `city` taking `-ies` where a
Shavian 𐑒𐑨𐑑 takes `-𐑕`, each script independently.

WHY SUPPRESSION IS DERIVED HERE, UPSTREAM OF THE BUILDER. A reading whose
inflection readlex attests irregularly (`woman`->`women`, `fly`->`flew`) must
generate no regular one in that slot, and only readlex knows that: its lemma
links tie each form to the reading it inflects, while the dictionaries the
builder reads are flat, one row per surface, with the links gone. So the
generators — which hold readlex open — mark the slot on the reading, and the
part-of-speech column carries the mark the rest of the way. A slot is named by
the part of speech its affix produces, the mask being per (lemma, POS).
"""

import functools
import json
import re
from pathlib import Path

import pos_column
import readlex_lemma

TOOLS_DIR = Path(__file__).parent
RECORDS_PATH = (TOOLS_DIR.parent / "external" / "shaw-spell-data"
                / "readlex-affixes.json")

SPELLING_FIELD_BY_SCRIPT = {"shavian": "Shaw", "latin": "Latn"}

# Upstream's closed vocabulary for `attaches_to` (shaw-spell-editor
# ATTACHES_TO_TAGS), not the tags the records happen to use: verb stems are
# VVI, never VVB. A record stating none admits all of them.
STEM_TAGS = frozenset({
    "AJ0", "AV0", "CRD", "NN0", "NN1", "NN2", "NP0", "PNI", "VVG", "VVI", "VVN",
})

# A bound form carries a hyphen on the side it attaches to, in both spellings;
# a suffix's leads. A productive affix that is itself hyphenated (`--like`)
# doubles it, so exactly one is stripped.
BOUND_FORM_HYPHEN = "-"

# A var's accent is the var without this; `RRPVar` is in `RRP`'s family.
VARIANT_SUFFIX = "Var"

ATTACHES_TO_FIELD = "attaches_to"
PRODUCTIVE_FIELD = "productive"
RULES_FIELD = "rules"
CONDITION_FIELD = "condition"
STRIP_FIELD = "strip"

# The letters a condition may name, per script, as shaw-spell-editor's
# RULE_ALPHABETS states them: Latin conditions are lower case, and the stem is
# lower-cased to match them; Shavian has no case.
CONDITION_ALPHABET_BY_SCRIPT = {
    "Latn": frozenset("abcdefghijklmnopqrstuvwxyz'"),
    "Shaw": frozenset(map(chr, range(0x10450, 0x10480))),
}
_MATCHED_FORM_BY_SCRIPT = {"Latn": str.lower, "Shaw": lambda stem: stem}

# A condition is a run of atoms matched against the END of the stem: a letter,
# a class `[abc]` of two or more, or a negated class `[^abc]` of one or more.
# An empty condition is "elsewhere".
_CONDITION_ATOM = re.compile(r"\[(\^?)([^\]]*)\]|(.)")


def accent(record):
    return record["var"].removesuffix(VARIANT_SUFFIX)


def is_variant(record):
    return record["var"].endswith(VARIANT_SUFFIX)


def _condition_error(condition, alphabet):
    """Why `condition` is outside the editor's condition language, or None."""
    for atom in _CONDITION_ATOM.finditer(condition):
        negated, members, letter = atom.groups()
        members = letter if letter is not None else members
        if not members or not set(members) <= alphabet:
            return f"{atom.group(0)!r} names a character outside the script"
        if letter is None and not negated and len(set(members)) < 2:
            return f"class {atom.group(0)!r} has fewer than two members"
    return None


class Allomorph:
    """One spelling of a family's ending in one script, the stem endings it is
    selected by, and the stem parts of speech its record admits."""

    __slots__ = ("ending", "condition", "pattern", "strip", "admits")

    def __init__(self, ending, condition, strip, admits, alphabet, context):
        error = _condition_error(condition, alphabet)
        if error:
            raise ValueError(f"{context}: condition {condition!r} is not a "
                             f"restricted end-anchored pattern: {error}")
        self.ending = ending
        self.condition = condition
        self.pattern = re.compile(f"(?:{condition})$") if condition else None
        self.strip = strip
        self.admits = admits

    @property
    def is_elsewhere(self):
        return self.pattern is None

    def matches(self, stem):
        return self.pattern is not None and self.pattern.search(stem) is not None

    def fuse(self, stem, matched_stem):
        if not matched_stem.endswith(self.strip):
            raise ValueError(
                f"condition {self.condition!r} selected {stem!r}, which does "
                f"not end in the {self.strip!r} it strips"
            )
        return stem[:len(stem) - len(self.strip)] + self.ending


class SuffixRule:
    """A suffix family in one script: its count, and the allomorphs a stem's
    part of speech and ending select among."""

    __slots__ = ("affix", "produces", "family_count", "_allomorphs",
                 "_matched_form")

    def __init__(self, affix, produces, family_count, allomorphs, matched_form):
        self.affix = affix
        self.produces = produces
        self.family_count = family_count
        self._allomorphs = allomorphs
        self._matched_form = matched_form

    def admits(self, tag):
        return any(tag in allomorph.admits for allomorph in self._allomorphs)

    def licenses(self, readings):
        """Whether any of a stem's `pos_column.Reading`s may take this suffix
        at all — before its spelling is consulted."""
        return any(
            self.admits(reading.tag)
            and self.produces not in reading.suppressed
            for reading in readings
        )

    def rewrite(self, stem, tag):
        """`stem`, read as `tag`, with this family fused on, or None where it
        does not attach.

        Only the allomorphs admitting `tag` take part. One whose condition the
        stem ends in is selected, else the elsewhere; with neither, nothing
        attaches. Two selected is a family upstream should have refused.
        """
        if not stem:
            return None
        candidates = [allomorph for allomorph in self._allomorphs
                      if tag in allomorph.admits]
        matched_stem = self._matched_form(stem)
        selected = ([a for a in candidates if a.matches(matched_stem)]
                    or [a for a in candidates if a.is_elsewhere])
        forms = {allomorph.fuse(stem, matched_stem) for allomorph in selected}
        if len(forms) > 1:
            raise ValueError(f"{self.affix}: stem {stem!r} as {tag} selects "
                             f"{sorted(forms)}, not one form")
        return forms.pop() if forms else None

    def graft_for(self, stem, tag):
        """Where this family's spelling mounts on `stem` read as `tag`, as
        `(characters kept, suffix text)`, or None where it does not attach.

        Fusing may CONSUME stem characters (`city` -> `cities` drops the `y`),
        so the mount point is not always the stem's own node: the graft hangs
        off whatever node spells the retained prefix. Returning the kept length
        rather than a bare suffix is what lets the caller find it.
        """
        rewritten = self.rewrite(stem, tag)
        if rewritten is None:
            return None
        kept = len(stem)
        while not rewritten.startswith(stem[:kept]):
            kept -= 1
        return (kept, rewritten[kept:]) if rewritten[kept:] else None


def _read_json(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def _spelling_field(script):
    if script not in SPELLING_FIELD_BY_SCRIPT:
        raise KeyError(f"no spelling field for script {script!r} — have "
                       f"{sorted(SPELLING_FIELD_BY_SCRIPT)}")
    return SPELLING_FIELD_BY_SCRIPT[script]


def _is_productive_suffix(record, context):
    """Whether `record` is a suffix a client may generate from.

    A record without `productive` is a witness, kept for its definition, and
    licenses nothing; a prefix is not grafted here.
    """
    if not record.get(PRODUCTIVE_FIELD):
        return False
    if not record["Latn"].startswith(BOUND_FORM_HYPHEN):
        return False
    if not record["Shaw"].startswith(BOUND_FORM_HYPHEN):
        raise ValueError(
            f"{context}: Latin {record['Latn']!r} is a suffix but Shavian "
            f"{record['Shaw']!r} does not lead with {BOUND_FORM_HYPHEN!r} — "
            f"both spellings must mark the same side"
        )
    return True


def _admitted_stems(record, context):
    """The stem parts of speech `record` admits: its `attaches_to`, or every
    stem tag where it states none. A list that is present must be sorted,
    duplicate-free, and drawn from the closed `STEM_TAGS` vocabulary."""
    attaches_to = record.get(ATTACHES_TO_FIELD)
    if attaches_to is None or attaches_to == []:
        return STEM_TAGS
    if not isinstance(attaches_to, list):
        raise ValueError(
            f"{context}: {ATTACHES_TO_FIELD!r} {attaches_to!r} is not a list"
        )
    unknown = sorted(set(attaches_to) - STEM_TAGS)
    if unknown:
        raise ValueError(
            f"{context}: {ATTACHES_TO_FIELD!r} names {unknown}, outside the "
            f"stem vocabulary {sorted(STEM_TAGS)}"
        )
    if attaches_to != sorted(set(attaches_to)):
        raise ValueError(
            f"{context}: {ATTACHES_TO_FIELD!r} {attaches_to} is not sorted and "
            f"duplicate-free"
        )
    return frozenset(attaches_to)


def _allomorphs(record, spelling_field, context):
    """`record`'s allomorphs in the script `spelling_field` spells — none
    where its `rules` state no conditions for that script."""
    rules = record.get(RULES_FIELD) or {}
    unknown_scripts = sorted(set(rules) - set(SPELLING_FIELD_BY_SCRIPT.values()))
    if unknown_scripts:
        raise ValueError(f"{context}: {RULES_FIELD!r} names scripts "
                         f"{unknown_scripts}")
    ending = record[spelling_field][len(BOUND_FORM_HYPHEN):]
    admits = _admitted_stems(record, context)
    allomorphs = []
    for rule in rules.get(spelling_field, []):
        unknown_fields = sorted(set(rule) - {CONDITION_FIELD, STRIP_FIELD})
        if CONDITION_FIELD not in rule or unknown_fields:
            raise ValueError(f"{context}: {spelling_field} rule {rule!r} must "
                             f"state a {CONDITION_FIELD!r} and at most a "
                             f"{STRIP_FIELD!r}")
        allomorphs.append(Allomorph(
            ending, rule[CONDITION_FIELD], rule.get(STRIP_FIELD, ""), admits,
            CONDITION_ALPHABET_BY_SCRIPT[spelling_field], context))
    return allomorphs


def _family_key(record):
    """The family `record` selects within, named as a weight is keyed: its
    lemma (itself where it states none), the part of speech it produces, and
    its accent — the var less its variant suffix."""
    lemma = record.get("lemma") or record
    return (f"{lemma['Latn'].lower()}_{lemma['pos']}_{lemma['Shaw']}"
            f">{record['pos']}_{accent(record)}")


def _family_count(members):
    """The count `members` carry: each should carry the family's, and where
    they disagree the largest stands for it. Pricing floors a zero."""
    return max(record["freq"] for record in members)


def _report(records_path, families, prefixes):
    """Print what the pricing papers over and what is parked, so the data
    stays visible: families whose counts disagree or are zero, and how many
    prefix records are not grafted."""
    if prefixes:
        print(f"   {prefixes} prefix record(s) in {records_path.name} are not "
              f"grafted")
    disagreeing = sorted(
        family for family, members in families.items()
        if len({record["freq"] for record, _ in members}) > 1)
    uncounted = sorted(
        family for family, members in families.items()
        if _family_count([record for record, _ in members]) == 0)
    if disagreeing:
        print(f"   {len(disagreeing)} suffix famil(ies) carry disagreeing "
              f"counts, the largest taken: {disagreeing}")
    if uncounted:
        print(f"   {len(uncounted)} suffix famil(ies) counted zero, priced at "
              f"the floor: {uncounted}")


@functools.cache
def _productive_families(records_path):
    """Each family's productive suffix records, in the order the file first
    names it. Read, and reported, once per file however many scripts and
    generators load it; prefixes are parked."""
    families = {}
    prefixes = 0
    for key, records in _read_json(records_path).items():
        context = f"{records_path}: {key}"
        for record in records:
            if not record["Latn"].startswith(BOUND_FORM_HYPHEN):
                prefixes += 1
            if _is_productive_suffix(record, context):
                families.setdefault(_family_key(record), []).append(
                    (record, context))
    _report(records_path, families, prefixes)
    return families


def load_suffix_rules(script, records_path=RECORDS_PATH):
    """The suffix set for `script`: one rule per productive family that has an
    allomorph in it, in the order the records file first names each family.

    The order is load-bearing: the builder creates shared subtrie nodes in it,
    so it fixes node indices.
    """
    spelling_field = _spelling_field(script)
    families = _productive_families(Path(records_path))

    rules = []
    for family, members in families.items():
        allomorphs = [
            allomorph for record, context in members
            for allomorph in _allomorphs(record, spelling_field, context)
        ]
        if allomorphs:
            rules.append(SuffixRule(
                family, members[0][0]["pos"],
                _family_count([record for record, _ in members]), allomorphs,
                _MATCHED_FORM_BY_SCRIPT[spelling_field]))
    return rules


def _spells_lemma(record, lemma):
    """Whether `record` spells `lemma`'s own reading rather than a form of it.

    A lemma's dialect spellings share its one link (`tomato` 𐑑𐑩𐑥𐑭𐑑𐑴 and
    𐑑𐑩𐑥𐑱𐑑𐑴), so the part of speech is what identifies them, and the records,
    not the link, spell them.
    """
    return record["pos"] == lemma["pos"]


def _is_dialect_variant(records, lemma):
    """Whether `lemma`'s own readings are all dialect variants (`RRPVar`,
    `GenAmVar`)."""
    own = [record for record in records if _spells_lemma(record, lemma)]
    return bool(own) and all(is_variant(record) for record in own)


def suppressed_slots_by_lemma(readlex, rules, spelling_of):
    """Map each lemma, as `readlex_lemma.identity` names its link, to the
    slots its attested forms rule out.

    A form attests slot P for lemma L when its own lemma link names L, wherever
    it is filed, and its own part of speech is P, and P is a slot only where some rule producing it
    attaches to L's part of speech. `spelling_of` takes a record to the
    surface this script spells it with, or None to skip it — the two
    scripts read different fields and case them differently, and neither
    belongs in here.

    The test is over the whole attested set, not each member: a lemma attesting
    the regular spelling ALONGSIDE an irregular one is a genuine dual form
    (`apex` -> `apices` and `apexes`), and must keep generating. A lemma
    attesting nothing in a slot suppresses nothing either — an unattested form
    is the case grafting exists to serve. Checking whether the regular form is
    attested only matters while readlex still carries regular forms; once
    upstream prunes them, any attested form means an irregular one.

    A dialect variant attesting nothing in a slot takes the slot's
    suppression from the lemmas sharing its Latin spelling and part of speech.
    readlex links a variant pronunciation (a `var` ending in `Var`) to itself
    rather than to the lemma it varies (`become` 𐑚𐑩𐑒𐑳𐑥, GenAmVar, has no
    forms; 𐑚𐑦𐑒𐑳𐑥 has `became`), and left alone it would generate `becomed`.
    A homograph in its own right decides for itself, forms or none: `fracas`
    𐑓𐑮𐑨𐑒𐑭𐑟 is RRP, so 𐑓𐑮𐑨𐑒𐑭's attested plural rules nothing out for it.
    """
    records_by_lemma = {}
    for records in readlex.values():
        for record in records:
            lemma = readlex_lemma.record_lemma(record)
            records_by_lemma.setdefault(
                readlex_lemma.identity(lemma), (lemma, []))[1].append(record)

    suppressed = {}
    unattested_slots = {}
    for lemma, records in records_by_lemma.values():
        spellings = {
            spelling_of(record) for record in records
            if _spells_lemma(record, lemma)
        } - {None}
        for rule in rules:
            if not rule.admits(lemma["pos"]):
                continue
            regulars = {
                rule.rewrite(spelling, lemma["pos"]) for spelling in spellings
            } - spellings - {None}
            if not regulars:
                continue
            attested = {
                spelling_of(record) for record in records
                if record["pos"] == rule.produces
                and not _spells_lemma(record, lemma)
            } - {None}
            if not attested:
                if _is_dialect_variant(records, lemma):
                    unattested_slots.setdefault(
                        readlex_lemma.identity(lemma), set()
                    ).add(rule.produces)
            elif not regulars & attested:
                suppressed.setdefault(
                    readlex_lemma.identity(lemma), set()
                ).add(rule.produces)

    suppressed_by_word = {}
    for (latin, pos, _), slots in suppressed.items():
        suppressed_by_word.setdefault((latin, pos), set()).update(slots)
    for identity, slots in unattested_slots.items():
        latin, pos, _ = identity
        inherited = slots & suppressed_by_word.get((latin, pos), set())
        if inherited:
            suppressed.setdefault(identity, set()).update(inherited)
    return suppressed


def reading_for(record, suppressed_by_lemma):
    """`record`'s column reading: its part of speech, and — where it spells
    its lemma's own reading — the slots `suppressed_slots_by_lemma` ruled
    out."""
    lemma = readlex_lemma.record_lemma(record)
    suppressed = (
        suppressed_by_lemma.get(readlex_lemma.identity(lemma), ())
        if _spells_lemma(record, lemma) else ()
    )
    return pos_column.Reading(record["pos"], frozenset(suppressed))
