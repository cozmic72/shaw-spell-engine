#!/usr/bin/env python3
"""Which spellings of a word are British and which American.

readlex cannot say: its `var` field records ACCENT, and `color` and `colour`
are both plain RRP. So a pair is found by rewriting a British spelling with the
rules below and keeping the result when readlex also holds it -- `colour`
rewrites to `color`, which readlex has, while `motor` is never a British
spelling of anything because no rule turns anything into it. A pair names one
spelling per dialect, and the spelling of a pair that belongs to the OTHER
dialect is foreign in a dictionary.

The rules apply anywhere in a word, not only at its end, so compounds and
derivations pair the way their stems do (`colour-blind`/`color-blind`,
`colourful`/`colorful`); readlex holding the rewritten word is what keeps that
from pairing words that merely contain the letters (`four` is not a British
`for`: the polysyllabic-stem anchor never rewrites it, and nothing would read
`tour` as a spelling of `tor`).

Exceptions are listed, not inferred. The rules pair some words that are not
spelling variants at all, some pairs have a "foreign" member that is also
standard at home (`meter` the instrument is British too), and some pairs no
rule reaches (`practise`/`practice`). Each list below says which of these it
holds.
"""

import re
from collections import defaultdict

from pos_column import is_proper_noun

DIALECTS = ("gb", "us")

# British -> American rewrites, the British-to-American half of shaw-spell's
# symmetric UK/US table (src/tools/spelling_variants.py, at
# shaw-spell commit 9f58900), with two changes: no rule is end-anchored,
# so derivations and compounds pair too, and the -our and -ise families keep
# their stem from being a single syllable (four/for, prise/prize) by needing a
# vowel and then a consonant somewhere before the rewritten letters -- the
# third field. Copied rather than imported because upstream's table serves a
# different question (crediting corpus frequency in both directions) and is
# free to change for it.
_BRITISH_TO_AMERICAN = [
    (r"our", "or", True),                                         # colour
    (r"is(?=e|ing|ation|er|ed|abl)", "iz", True),                 # organise
    (r"ys(?=e|ing|er|ed)", "yz", False),                          # analyse
    # c and g are excluded: acre, lucre and ogre are not -re/-er pairs. Never
    # word-initial, where pre- is a prefix (prefect/perfect).
    (r"(?<=[a-z])([bdfhjklmnpqrstvwxz])re(?![aeiouy])", r"\1er", False),  # centre
    (r"([bdfhjklmnpqrstvwxz])r(?=ed|ing)", r"\1er", False),       # centred
    (r"ogue", "og", True),                                        # catalogue
    (r"([aeiouy][bcdfghjklmnpqrstvwxz]+[aeiouy]|ue|ia)ll(?=ed|ing|er)",
     r"\1l", False),                                              # travelled
    (r"(?<![aeiou])oe(?=[a-z]*[aeiouy])", "e", False),            # oestrogen
    (r"(?<![aeiou])ae(?!r)(?=[a-z]*[aeiouy])", "e", False),       # anaemia
    (r"ence(?![a-z])", "ense", False),                            # licence
    (r"mme(?![a-z])", "m", False),                                # programme
]
_COMPILED_RULES = [
    (re.compile(pattern), replacement, needs_polysyllabic_stem)
    for pattern, replacement, needs_polysyllabic_stem in _BRITISH_TO_AMERICAN
]
_VOWEL_THEN_CONSONANT = re.compile(r"[aeiouy][b-df-hj-np-tv-xz]")

# Pairs the rules find whose members are different words, not two spellings
# of one: (British, American).
NOT_VARIANTS = frozenset({
    ("aether", "ether"),
    ("amour", "amor"),
    ("boeing", "being"),
    ("daemon", "demon"),
    ("enrolled", "enroled"),
    ("enrolling", "enroling"),
    ("expence", "expense"),
    ("outre", "outer"),
    ("petre", "peter"),
    ("soever", "sever"),
    ("timbre", "timber"),
})

# Pairs no rule reaches: (British, American).
EXTRA_PAIRS = frozenset({
    ("aluminium", "aluminum"),
    ("axe", "ax"),
    ("annexe", "annex"),
    ("appal", "appall"),
    ("artefact", "artifact"),
    ("baulk", "balk"),
    ("behove", "behoove"),
    ("blameable", "blamable"),
    ("cheque", "check"),
    ("chequerboard", "checkerboard"),
    ("chequered", "checkered"),
    ("cosy", "cozy"),
    ("counsellor", "counselor"),
    ("draught", "draft"),
    ("draughtsman", "draftsman"),
    ("draughty", "drafty"),
    ("enrol", "enroll"),
    ("enrolment", "enrollment"),
    ("fulfil", "fulfill"),
    ("fulfilment", "fulfillment"),
    ("gaol", "jail"),
    ("grey", "gray"),
    ("greyish", "grayish"),
    ("instalment", "installment"),
    ("jewellery", "jewelry"),
    ("kerb", "curb"),
    ("likeable", "likable"),
    ("liveable", "livable"),
    ("marvellous", "marvelous"),
    ("meagre", "meager"),
    ("mouldy", "moldy"),
    ("moustache", "mustache"),
    ("mum", "mom"),
    ("mummy", "mommy"),
    ("pedlar", "peddler"),
    ("plough", "plow"),
    ("ploughed", "plowed"),
    ("practise", "practice"),
    ("pyjamas", "pajamas"),
    ("rateable", "ratable"),
    ("saleable", "salable"),
    ("sceptic", "skeptic"),
    ("sceptical", "skeptical"),
    ("scepticism", "skepticism"),
    ("skilful", "skillful"),
    ("speciality", "specialty"),
    ("storey", "story"),
    ("sulphur", "sulfur"),
    ("sulphurous", "sulfurous"),
    ("titbit", "tidbit"),
    ("tyre", "tire"),
    ("wilful", "willful"),
    ("woollen", "woolen"),
    ("yoghurt", "yogurt"),
})

# Spellings that are standard in BOTH dialects although a pair names them as
# one dialect's: British `meter` is the instrument, `license` the verb,
# `practice` the noun, `check` and `story` other words entirely, and American
# usage keeps `aesthetic` and `dialogue` as its main spellings; `enrolled` and
# `appalled` are spelled alike in both, though readlex files them under one
# dialect's lemma. Never foreign, so never dropped; they still appear in the
# other spelling's parenthetical.
STANDARD_IN_BOTH = frozenset({
    "advertise", "advertised", "advertises", "advertising",
    "aesthete", "aesthetes", "aesthetic", "aesthetical", "aesthetics",
    "amoeba", "amoebas",
    "analog",
    "annex",
    "appalled", "appalling",
    "arbor",
    "archaeology",
    "check",
    "curb",
    "dialog",
    "dialogue", "dialogues",
    "draft", "draftsman",
    "ecumenical",
    "encyclopedia", "encyclopedic",
    "enrolled", "enrolling",
    "exorcise", "exorcised", "exorcises", "exorcising",
    "fetor",
    "glamour",
    "gram",
    "hyena",
    "jail",
    "license",
    "meter",
    "mum", "mummy",
    "peddler",
    "peony",
    "practice",
    "praetor", "praetorian", "praetors",
    "presidium",
    "primeval",
    "program",
    "rigor",
    "savory",
    "specialty",
    "story",
    "tire",
    "yogurt",
})


_EXCEPTED_LEMMAS = STANDARD_IN_BOTH | {
    word for pair in NOT_VARIANTS for word in pair
}


def _rewrites(word: str) -> set:
    """Every spelling one rule application away from `word`."""
    rewritten = set()
    for pattern, replacement, needs_polysyllabic_stem in _COMPILED_RULES:
        for match in pattern.finditer(word):
            if needs_polysyllabic_stem and not _VOWEL_THEN_CONSONANT.search(
                    word, 0, match.start()):
                continue
            rewritten.add(word[:match.start()] + match.expand(replacement)
                          + word[match.end():])
    rewritten.discard(word)
    return rewritten


def _closure(word: str) -> set:
    """Every spelling any sequence of rule applications reaches from `word`,
    so a word needing two rewrites (`manoeuvre`) still pairs."""
    reached = set()
    frontier = {word}
    while frontier:
        frontier = set().union(*map(_rewrites, frontier)) - reached - {word}
        reached |= frontier
    return reached


def _american_spellings(british: str, spellings: frozenset) -> set:
    """The fully Americanised spellings of `british` that readlex holds.

    A partly rewritten spelling readlex also holds (`anaesthetize`, between
    `anaesthetise` and `anesthetize`) is a third spelling, not the American
    one, so only the spellings no further rewrite leads on from are kept.
    """
    attested = _closure(british) & spellings
    return {
        spelling for spelling in attested
        if not (_closure(spelling) & attested)
    }


class TransatlanticSpellings:
    """The British/American pairs among a set of spellings."""

    def __init__(self, spellings, extra_pairs=EXTRA_PAIRS):
        spellings = frozenset(spelling.lower() for spelling in spellings)
        self._counterparts = {dialect: defaultdict(set) for dialect in DIALECTS}
        for british in spellings:
            for american in _american_spellings(british, spellings):
                self._pair(british, american)
        for british, american in extra_pairs:
            missing = {british, american} - spellings
            if missing:
                raise ValueError(f"exception pair ({british}, {american}) "
                                 f"names {sorted(missing)}, which readlex lacks")
            self._pair(british, american)

    def _pair(self, british: str, american: str):
        if (british, american) in NOT_VARIANTS:
            return
        self._counterparts["gb"][british].add(american)
        self._counterparts["us"][american].add(british)

    def counterparts(self, home_spelling: str, dialect: str) -> list:
        """The other dialect's spellings of a `dialect` spelling, sorted."""
        return sorted(self._counterparts[dialect].get(home_spelling.lower(), ()))

    def home_spellings(self, spelling: str, dialect: str) -> list:
        """The `dialect` spellings `spelling` is the foreign form of, sorted;
        empty when it is not foreign there."""
        spelling = spelling.lower()
        if spelling in STANDARD_IN_BOTH:
            return []
        other = "us" if dialect == "gb" else "gb"
        return sorted(self._counterparts[other].get(spelling, ()))

    def is_foreign_surface(self, spelling: str, lemmas, dialect: str) -> bool:
        """Whether `spelling`, whose readings have `lemmas`, is the other
        dialect's in `dialect`.

        Every reading must be foreign. A reading that is its own lemma counts
        only where no reading inflects another lemma, so the adjective `greyed`
        does not keep the past tense of `grey` in the American dictionary."""
        if spelling.lower() in STANDARD_IN_BOTH:
            return False
        inflecting = [lemma for lemma in lemmas if lemma.lower() != spelling.lower()]
        return all(self._is_foreign_reading(spelling, lemma, dialect)
                   for lemma in inflecting or lemmas)

    def _is_foreign_reading(self, spelling: str, lemma: str, dialect: str) -> bool:
        """A foreign lemma makes every form foreign, so `greyed` follows `grey`
        where no rule reaches it; a form the rules pair is foreign unless its
        lemma is excepted, so `demons` is no American `daemons`."""
        return bool(self.home_spellings(lemma, dialect)) or (
            bool(self.home_spellings(spelling, dialect))
            and lemma.lower() not in _EXCEPTED_LEMMAS)


def readlex_spellings(readlex: dict) -> TransatlanticSpellings:
    """The British/American pairs among readlex's common words. Names are left
    out: `Gray` the surname is no American `Grey`."""
    return TransatlanticSpellings(
        record["Latn"]
        for records in readlex.values()
        for record in records
        if not is_proper_noun(record.get("pos", ""))
    )
