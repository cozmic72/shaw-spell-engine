#!/usr/bin/env python3
"""
Build complete Trie structure and serialize to binary format for fast Swift loading.

Output file (per SCRIPT — one merged trie per script, dialect-tagged): GB + US
spellings merged into one hierarchy-tagged trie, shavian-trie.bin and
latin-trie.bin.

Optional-dialect hierarchy (NOT a flat per-edge presence bitmask)
----------------------------------------------------------------
The data is a HIERARCHY, mirroring ReadLex: a universal/RRP base plus sparse
per-dialect exceptions. Two orthogonal exception axes both ride on the SAME
arriving edge as sparse overrides on top of the universal base:

  * SPELLING overrides. A dialect that spells a lexeme differently (GB Teuton
    𐑑𐑿𐑑𐑩𐑯 vs US 𐑑𐑵𐑑𐑩𐑯) produces a DIFFERENT surface → a different trie path
    → an arrival that completes a word only under that dialect. It is tagged
    with that dialect, and no universal entry exists for it.

  * FREQUENCY overrides. A surface shared by every dialect but corpus-weighted
    differently per dialect (𐑢𐑦𐑔 "with": GB 3, US 652030) can flip the rank of
    completions. Such an edge carries a per-dialect frequency entry for each
    dialect instead of a single universal one. Only ~0.04% of shared surfaces
    diverge, so this overlay is sparse; it is DISCOVERED here by comparing the
    per-dialect frequencies of a shared surface, never a hardcoded list.

A surface shared by all dialects with identical frequency is the common case
and carries a single EXPLICIT universal entry (never an implicit "GB is the
default" — universal is its own tag, so the model extends cleanly to more
dialects). At load the Swift side PRUNES to the selected dialect: an arrival's
resident wordhood/frequency is its dialect-specific entry if present, else its
universal entry; an arrival with neither completes no word for that dialect. The
result is a normal single-dialect trie with no per-query dialect checks.

Where the word datum lives
--------------------------
Wordhood and frequency belong to the EDGE arriving at a node, not to the node.
A node can be arrived at from more than one place once suffix tries are grafted,
and a grafted suffix is SHARED by every stem mounting it, so its nodes cannot
carry anything stem-specific; the edge into it belongs to one mount and can.
`hope`+`-ing` mounts at the `hop` node, and `hop` is a word in its own right —
one node, two senses, each needing its own frequency.

Wordhood is STORED, never inferred from having a frequency: entries of frequency
zero are words. And a word is frequently an INTERIOR node — `hop` is a word and
a prefix of `hoping` — so terminal and word are different predicates.

This section is the one statement of that rationale; `Edge` and the Swift
`Arrival` point here rather than restating it.

Dialect tags (must match the Swift `Dialect` raw values):
    UNIVERSAL = 0 (serves every dialect), GB = 1, US = 2.

Baked completions are per-dialect too
--------------------------------------
Each node bakes its top completions (node.suggestions). Under the merge these
must stay correct per dialect AFTER pruning, so the top-K is computed SEPARATELY
for each dialect over that dialect's own word set (its universal + its override
words, with that dialect's frequencies), then the per-dialect lists are
MERGED into one stored list. Each stored suggestion carries the set of dialects
whose top-K it belongs to; at load the list is pruned to the active dialect,
reproducing exactly that dialect's baked completions.

Per-word-node completions bake TOP-2 (the suggestion bar's first slot is the
user's literal typed word, leaving two slots for baked completions); the ROOT
node bakes TOP-3 (the empty-prefix case has no typed word, so all three slots
are fillable). Both are per-dialect then merged.

Deterministic insertion order
-----------------------------
Node indices are load-bearing for downstream trie-indexed seams (the node a word
is completed at is the word's identity), so they must depend only on the data,
never on dictionary file line order. Merged rows are sorted by a fixed (surface, dialect)
key before insertion, so the same dictionaries always yield the same indices.

Dictionaries contain CORRECT WORDS ONLY (word == correction on every row;
enforced below). Spelling correction happens live at query time via the
correction walk, so no misspelling entries exist to bake.

No back-compat: this is a closed system (this tool is the sole producer, the
Swift loader and shaw-imperial's trie_word_index.py the only consumers). When the format
changes the artifacts are regenerated. The magic number says "this is a trie
file"; it does not say which layout, so a stale .bin of an older layout is NOT
detected — `make` rebuilds them, and nothing is released.
"""

import argparse
import math
import struct
import sys
from pathlib import Path

import affix_weights
import inflection_rules
import pos_column

SCRIPT_DIR = Path(__file__).parent
RESOURCES_DIR = SCRIPT_DIR.parent / "Resources"

# ============================================================================
# TRIE GENERATION PARAMETERS
# ============================================================================

# Baked completions per node. The suggestion bar's slot 1 is the user's literal
# typed word, so a word node needs only 2 baked completions; the root (empty
# prefix) has no typed word, so all 3 slots are fillable. MUST match
# AutocompleteTrie.maxSuggestions / maxRootSuggestions in Swift.
MAX_SUGGESTIONS = 2              # Max completions for non-root nodes
MAX_ROOT_SUGGESTIONS = 3         # Max completions for the root node (empty prefix)

# Scoring parameters
LENGTH_PENALTY_FACTOR = 0.9      # Penalty per character depth (shorter words rank higher)
                                 # Score = frequency × (0.9 ^ depth)
                                 # Example: "the" (depth 3) vs "therapeutic" (depth 11)
                                 #          both freq 1000 → "the" scores higher

# Dialect tags. MUST match the Swift `Dialect` enum raw values. UNIVERSAL is its
# own explicit tag (a node serving every dialect), never an implicit default.
DIALECT_UNIVERSAL = 0
DIALECT_GB = 1
DIALECT_US = 2

# A mount's log price is stored in thousandths of a nat. MUST match
# `AutocompleteTrie.mountLogPriceScale` in Swift.
MOUNT_LOG_PRICE_SCALE = 1000

# How many colliding surfaces a shadowing refusal names before eliding; the
# full count is always printed.
SHADOWED_SURFACES_REPORTED = 10

# One merged trie per SCRIPT, from that script's dialect dictionaries.
SCRIPTS = {
    script: [
        (DIALECT_GB, f"{script}-gb-dictionary.txt"),
        (DIALECT_US, f"{script}-us-dictionary.txt"),
    ]
    for script in ("shavian", "latin")
}


class Edge:
    """One parent->child arrival, carrying what that arrival completes.

    `is_word` holds the dialect tags calling this arrival a word;
    `frequency_by_dialect` maps a dialect tag to its frequency for it. See
    "Where the word datum lives" above for why both ride the edge.

    A MOUNT carries `log_price_by_dialect` instead — see
    `mount_price_by_dialect` — and the two share the edge's entries on disk.
    """

    __slots__ = ("child", "is_word", "frequency_by_dialect",
                 "log_price_by_dialect")

    def __init__(self, child):
        self.child = child
        self.is_word = set()
        self.frequency_by_dialect = {}
        self.log_price_by_dialect = {}


class TrieNode:
    def __init__(self, char=None, parent=0):
        self.char = char
        self.parent = parent  # Index, not reference
        self.edges = []  # Arrivals at this node's children, in insertion order
        # Baked completions: list of (word_node_index, dialect_tag_set).
        # The tag set is which dialects' top-K this completion belongs to; at
        # load it is pruned to the active dialect.
        self.suggestions = []


# "SHWT" little-endian, written as the first four bytes. Must match
# AutocompleteTrie.swift.
TRIE_FORMAT_MAGIC = 0x54574853

# What a root in the header's root table is. Only a VALID root may terminate an
# address; a walk reaching any other has left the lexical hierarchy and is
# spelling a composed surface. MUST match the Swift `RootKind` raw values.
ROOT_KIND_VALID = 0
ROOT_KIND_GRAFT = 1


def load_entries(dictionary_path, dialect_tag):
    """Load (surface, freq, {pos_column.Reading: frequency}, dialect_tag) rows
    from one dialect's dictionary.

    Fails fast on a misspelling row: the baked misspelling->correction format is
    retired, so any word != correction row is stale data that must not reach the
    runtime.

    A row of the wrong width fails just as hard. It means a dictionary written
    by an older generator, and skipping it would build a trie quietly missing
    whatever those rows spelled.
    """
    entries = []
    with open(dictionary_path, 'r', encoding='utf-8') as f:
        for line_number, line in enumerate(f, 1):
            line = line.rstrip('\n')
            if not line:
                continue
            parts = line.split('\t')
            if len(parts) != 4:
                print(f"❌ {dictionary_path}:{line_number}: expected 4 "
                      f"tab-separated fields "
                      f"(word, correction, frequency, pos), got {len(parts)}: "
                      f"{line!r} (regenerate with the current generator)")
                sys.exit(1)
            word, correction, freq = parts[0], parts[1], int(parts[2])
            if word != correction:
                print(f"❌ {dictionary_path}:{line_number}: misspelling row "
                      f"'{word}' -> '{correction}' — dictionaries must contain "
                      f"correct words only (regenerate with the current generator)")
                sys.exit(1)
            frequency_by_reading = pos_column.parse_readings(
                parts[3], dictionary_path, line_number
            )
            entries.append((word, freq, frequency_by_reading, dialect_tag))
    return entries


def resolve_dialect_frequencies(dialect_sources, dictionary_dir=None):
    """Fold every dialect's rows into a per-surface {dialect_tag: freq} map,
    collapsing the universal base and its sparse overrides.

    A surface spelled by only one dialect is that dialect's spelling override,
    tagged with it. A surface spelled by every dialect resolves to a single
    UNIVERSAL entry when the frequencies agree, or to per-dialect entries (a
    sparse frequency override) when they diverge. The divergence is DISCOVERED
    by comparison here, so a corpus/dictionary regen recomputes it — never a
    hardcoded set.

    A surface's readings are properties of the word itself, so they union
    across whichever dialects spell it. A reading's suppressed slots are
    derived from all of readlex, not one dialect's slice, so a reading reads
    the same in every dialect that spells it. Its frequency, like the
    surface's, is per-dialect, and collapses by the same rule.

    Returns ({surface: {dialect_tag: freq}},
             {surface: {pos_column.Reading: {dialect_tag: freq}}}).
    """
    if dictionary_dir is None:
        dictionary_dir = RESOURCES_DIR
    all_dialect_tags = {tag for tag, _ in dialect_sources}

    # surface -> {dialect_tag: freq}
    freq_by_surface_dialect = {}
    readings_by_surface = {}
    for dialect_tag, filename in dialect_sources:
        dict_path = dictionary_dir / filename
        if not dict_path.exists():
            print(f"❌ {dict_path} not found — cannot build the merged trie")
            sys.exit(1)
        loaded = load_entries(dict_path, dialect_tag)
        print(f"  Loaded {len(loaded)} entries from {filename} (dialect {dialect_tag})")
        for surface, freq, frequency_by_reading, tag in loaded:
            freq_by_surface_dialect.setdefault(surface, {})[tag] = freq
            readings = readings_by_surface.setdefault(surface, {})
            for reading, reading_freq in frequency_by_reading.items():
                readings.setdefault(reading, {})[tag] = reading_freq

    resolved = {
        surface: collapse_dialect_frequencies(per_dialect, all_dialect_tags)
        for surface, per_dialect in freq_by_surface_dialect.items()
    }
    for readings in readings_by_surface.values():
        for reading, per_dialect in readings.items():
            readings[reading] = collapse_dialect_frequencies(
                per_dialect, all_dialect_tags
            )
    return resolved, readings_by_surface


def collapse_dialect_frequencies(per_dialect, all_dialect_tags):
    """One frequency's {dialect_tag: freq} map, collapsed to the universal base
    when every dialect shares it at one value."""
    distinct_freqs = set(per_dialect.values())
    if set(per_dialect) == all_dialect_tags and len(distinct_freqs) == 1:
        return {DIALECT_UNIVERSAL: distinct_freqs.pop()}
    # A spelling override (spelled by a subset of dialects) or a frequency
    # override (shared, divergent freq): keep the per-dialect entries verbatim.
    return dict(per_dialect)


def build_trie(script, dialect_sources, dictionary_dir=None,
               records_path=inflection_rules.RECORDS_PATH):
    """Build one merged, dialect-tagged Trie for a script."""
    print(f"Building merged Trie for '{script}'")

    # `readings_by_surface` licenses the grafts below: which regular
    # inflections a stem may generate is conditioned on its parts of speech,
    # less whatever readlex attests irregularly for each. It is not written to
    # the trie — it is an input to generating one, not a runtime lookup.
    resolved, readings_by_surface = resolve_dialect_frequencies(
        dialect_sources, dictionary_dir)
    print(f"  Resolved {len(resolved)} distinct surfaces")

    # Deterministic insertion order: sort by surface so node indices depend only
    # on the data, never on file line order. Load-bearing for downstream index
    # stability.
    surfaces = sorted(resolved.keys())

    nodes = []

    def create_node(char=None, parent=0):
        idx = len(nodes)
        nodes.append(TrieNode(char=char, parent=parent))
        return idx

    root_idx = create_node()
    node_index_of_surface = {}

    for surface in surfaces:
        current_idx = root_idx
        arriving_edge = None
        for char in surface:
            edge = None
            for candidate in nodes[current_idx].edges:
                if nodes[candidate.child].char == char:
                    edge = candidate
                    break
            if edge is None:
                edge = Edge(create_node(char=char, parent=current_idx))
                nodes[current_idx].edges.append(edge)
            current_idx = edge.child
            arriving_edge = edge

        # The arrival that completes this surface carries its wordhood and its
        # per-dialect frequencies. The universal base and both sparse override
        # axes land here as tags on the one edge.
        arriving_edge.frequency_by_dialect = resolved[surface]
        arriving_edge.is_word = set(resolved[surface].keys())
        node_index_of_surface[surface] = current_idx

    print(f"Created {len(nodes)} lexical nodes")

    composed_surfaces, graft_roots = graft_suffix_subtries(
        script, nodes, create_node, node_index_of_surface,
        readings_by_surface, sorted({tag for tag, _ in dialect_sources}),
        records_path,
    )
    print(f"  Grafted {len(composed_surfaces)} composed surfaces onto "
          f"{len(graft_roots)} shared suffix subtries "
          f"({len(nodes)} nodes total)")

    refuse_unless_one_valid_root(script, nodes)
    refuse_composed_surfaces_shadowing_lexicon(script, composed_surfaces, surfaces)
    refuse_mounts_inside_a_subtrie(script, nodes, graft_roots)

    roots = build_root_table(script, nodes, root_idx, graft_roots)

    dialect_tags = sorted({tag for tag, _ in dialect_sources})
    bake_suggestions(nodes, root_idx, graft_roots, dialect_tags)

    return nodes, roots


def graft_suffix_subtries(script, nodes, create_node, node_index_of_surface,
                          readings_by_surface, dialect_tags, records_path):
    """Mount one SHARED suffix subtrie per distinct ending onto every stem the
    rules license, and return (composed surfaces, graft root indices).

    ONE SUBTRIE PER ENDING, NOT PER STEM. Every `NN1` stem taking `s` mounts the
    same two nodes; the mount is an edge into a subtrie already built, so the
    cost of licensing another stem is one edge. This is what makes grafting
    affordable, and it is why a suffix node can carry nothing stem-specific —
    wordhood and frequency ride the mounting EDGE, as they do everywhere else
    (see "Where the word datum lives").

    GENERATION IS CONDITIONED, NOT FILTERED AFTERWARDS. Three conditions must
    all hold, and each removes a different class of nonsense:

      * PART OF SPEECH, from the affix record's `attaches_to`. `the` (AT0)
        and `quickly` (AV0) carry no tag the plural attaches to, so no plural
        mounts on them.
      * PHONOLOGICAL ENVIRONMENT, from the stem's final characters. It selects
        WHICH ending mounts and where: `box` takes `es`, `dog` takes `s`, and
        `city` mounts `ies` a node higher.
      * ATTESTED IRREGULARITY, from the suppressed slots readlex marked
        upstream on each reading. `woman` is NN1 and would take `s`, but
        readlex attests `women`, so its plural slot generates nothing. The
        conditions hold per reading: a surface mounts a suffix when ANY of its
        readings is licensed.

    A composed surface that the dictionary ALSO spells outright is not mounted:
    two addresses for one word is the collision `refuse_composed_surfaces_
    shadowing_lexicon` exists to catch, and the lexical path is already there.

    EACH MOUNT EDGE CARRIES ITS PRICE — see `mount_price_by_dialect`. The
    price belongs to the mount, not to the node it leaves from: `acidities`
    mounts off `acidit`, which is no word, and `booties` off `boot`, which is a
    different one.
    """
    rules = inflection_rules.load_suffix_rules(script, records_path)
    refuse_unknown_suppressed_slots(script, rules, readings_by_surface)
    weights = affix_weights.load(rules)
    # composed surface -> (its mount edge, the readings that license it)
    mounts = {}

    # ending text -> the shared subtrie's root index. Built lazily so an ending
    # no stem takes costs nothing.
    subtrie_root_of_ending = {}

    def subtrie_for(ending):
        """The shared subtrie spelling `ending`, built once and reused.

        Its root is a node like any other; what makes it a GRAFT root is that
        every edge arriving at it comes from a stem, not from a parent in the
        lexical hierarchy.

        WORDHOOD RIDES THE ENDING'S LAST EDGE, and says only "an ending
        terminated here" — true for every stem that mounts this subtrie and
        specific to none, which is what lets one subtrie serve all of them. A
        single-character ending has no interior edge, so its last edge is the
        MOUNT edge and each mounting stem marks its own.

        NO FREQUENCY inside the subtrie: a node here is shared by every
        mounting stem, so the price rides each mount edge instead, and the
        loader knows to expect none here because the root table names every
        mounted subtrie.
        """
        if ending not in subtrie_root_of_ending:
            # No parent: a shared node has one per mounting stem, so the single
            # `parent` field cannot name one. Anything reaching here must carry
            # its own accumulated prefix — `surface(of:below:spelling:)` TRAPS
            # on a target it cannot reach by walking `parent` upward.
            root = create_node(char=ending[0])
            current = root
            last_edge = None
            for character in ending[1:]:
                child = create_node(char=character, parent=current)
                last_edge = Edge(child)
                nodes[current].edges.append(last_edge)
                current = child
            if last_edge is not None:
                last_edge.is_word = {DIALECT_UNIVERSAL}
            subtrie_root_of_ending[ending] = (root, last_edge)
        return subtrie_root_of_ending[ending]

    def ancestor_spelling(surface, kept):
        """The node spelling `surface[:kept]` — the stem's own node when the
        rewrite kept all of it, else an ancestor that many edges up.

        Every prefix of an inserted surface has a node, so the walk always
        arrives; `parent` is single-valued here because these are lexical nodes,
        never the shared suffix nodes a mount makes multi-arrival.
        """
        index = node_index_of_surface[surface]
        for _ in range(len(surface) - kept):
            index = nodes[index].parent
        return index

    for surface in sorted(node_index_of_surface):
        readings = readings_by_surface[surface]
        for rule in rules:
            for (kept, ending), licensing in grafts_by_reading(
                    surface, rule, readings).items():
                composed = surface[:kept] + ending
                if composed in node_index_of_surface:
                    continue
                if composed not in mounts:
                    root, interior_last_edge = subtrie_for(ending)
                    mount = Edge(root)
                    if interior_last_edge is None:
                        mount.is_word = {DIALECT_UNIVERSAL}
                    nodes[ancestor_spelling(surface, kept)].edges.append(mount)
                    mounts[composed] = (mount, [])
                mounts[composed][1].extend(licensing)

    for composed, (mount, licensing) in mounts.items():
        mount.log_price_by_dialect = mount_price_by_dialect(
            licensing, weights, dialect_tags
        )
        if not mount.log_price_by_dialect:
            print(f"❌ '{script}': the mount spelling {composed!r} is priced "
                  f"in no dialect — every licensed mount has a reading to "
                  f"price it from")
            sys.exit(1)

    return set(mounts), {
        root for root, _ in subtrie_root_of_ending.values()
    }


def grafts_by_reading(surface, rule, readings):
    """`rule`'s grafts on `surface`, each with the (stem, reading, affix,
    {dialect_tag: reading frequency}) terms its mount is priced from.

    The graft depends on the reading: a family selects among the records
    admitting the reading's part of speech, so one surface can take different
    endings, or none, under different readings.
    """
    grafts = {}
    for reading, frequency_by_dialect in readings.items():
        if not rule.licenses([reading]):
            continue
        graft = rule.graft_for(surface, reading.tag)
        if graft is not None:
            grafts.setdefault(graft, []).append(
                (surface, reading, rule.affix, frequency_by_dialect))
    return grafts


def mount_price_by_dialect(licensing, weights, dialect_tags):
    """A mount's price per dialect: log Σ reading frequency × e^weight over the
    licensing terms, in units of
    `MOUNT_LOG_PRICE_SCALE` and collapsed to the universal base where every
    dialect agrees.

    The price is the log of the count the composed surface would have had, so
    the walk scores it on the same scale as a stored word. A reading counted
    zero is priced as `affix_weights.UNKNOWN_FREQUENCY_FLOOR` before it is
    weighted, as a
    stored word is before it is logged: flooring the weighted sum instead
    would flatten a rare stem's plural and possessive into one tie.

    Every licensing slot ADDS: Shavian's `𐑟` spells the plural and the
    apostrophe-free possessive at once, and is as likely as both together.
    Twins do not: `-ed` is one surface whether read as past tense or as
    participle, and their weights each price that whole surface, so a reading
    contributes the larger of a twin group's terms, once.

    A dialect is priced only from the readings it has. A reading readlex
    spells in one dialect alone contributes nothing to the other; where no
    licensing reading reaches a dialect, the mount has no price there and the
    walk cannot take it.
    """
    price_by_dialect = {}
    for dialect_tag in dialect_tags:
        term_by_slot = {}
        for stem, reading, affix, frequency_by_dialect in licensing:
            frequency = frequency_by_dialect.get(
                dialect_tag, frequency_by_dialect.get(DIALECT_UNIVERSAL)
            )
            if frequency is None:
                continue
            slot = (stem, reading, weights.twin_group(affix))
            term = (max(frequency, affix_weights.UNKNOWN_FREQUENCY_FLOOR)
                    * math.exp(weights.log_weight(affix)))
            term_by_slot[slot] = max(term, term_by_slot.get(slot, term))
        if term_by_slot:
            log_price = math.log(sum(term_by_slot.values()))
            price_by_dialect[dialect_tag] = round(
                log_price * MOUNT_LOG_PRICE_SCALE)
    return collapse_dialect_frequencies(price_by_dialect, set(dialect_tags))


def refuse_unknown_suppressed_slots(script, rules, readings_by_surface):
    """Exit if a dictionary suppresses a slot that no rule produces.

    Such a mark suppresses nothing, so a dictionary written against a
    superseded slot naming would quietly regenerate every irregular it was
    meant to withhold.
    """
    produced = {rule.produces for rule in rules}
    marked = {
        slot for readings in readings_by_surface.values()
        for reading in readings for slot in reading.suppressed
    }
    unknown = sorted(marked - produced)
    if unknown:
        print(f"❌ '{script}': dictionaries suppress slot(s) {unknown} that no "
              f"suffix rule produces (rules produce {sorted(produced)}) — "
              f"regenerate the dictionaries")
        sys.exit(1)


def build_root_table(script, nodes, root_idx, graft_roots):
    """The header's root table: every node an address can start from, ascending.

    A word's address is a string of node indices decoded in REVERSE, terminated
    when the walk reaches a root. Which root it reached decides what it spelled,
    so the loader must be able to tell them apart — and it must not have to
    INFER it. A graft root looks structurally like any other node; only the
    build knows it was mounted rather than descended into, and a root
    mis-classified as valid terminates an address early and decodes a plausible
    WRONG word rather than failing.

    Refuses unless exactly one root is valid, which is the owner's invariant:
    there is one valid root node per script.
    """
    if root_idx in graft_roots:
        print(f"❌ '{script}': node {root_idx} is both the valid root and a "
              f"graft root — one node cannot both terminate an address and "
              f"mount a suffix")
        sys.exit(1)

    roots = [(root_idx, ROOT_KIND_VALID)]
    roots += [(index, ROOT_KIND_GRAFT) for index in sorted(graft_roots)]

    valid = [index for index, kind in roots if kind == ROOT_KIND_VALID]
    if len(valid) != 1:
        print(f"❌ '{script}': {len(valid)} roots are marked valid {valid} — "
              f"exactly one valid root is required, or addresses decode into "
              f"wrong words")
        sys.exit(1)

    return sorted(roots)


def refuse_unless_one_valid_root(script, nodes):
    """Exit unless exactly one node has no arriving edge.

    A word's address is a string of node indices decoded in REVERSE, terminated
    structurally when it reaches the script's valid root, so a second unarrived
    node does not fail — it silently decodes addresses into plausible wrong
    words. The valid root is the one node no edge arrives at; a graft root is
    reached by the edges that mount it.

    This counts unarrived nodes; it does not check reachability. A cycle that
    consumes every root leaves none and is caught, but a cycle in a component
    disconnected from the root leaves the count at one and passes here.
    """
    arrived = {edge.child for node in nodes for edge in node.edges}
    unarrived = [index for index in range(len(nodes)) if index not in arrived]
    if len(unarrived) != 1:
        print(f"❌ '{script}': {len(unarrived)} nodes have no arriving edge "
              f"{unarrived} — exactly one valid root is required, or addresses "
              f"decode into wrong words")
        sys.exit(1)


def refuse_mounts_inside_a_subtrie(script, nodes, graft_roots):
    """Exit if any node below a graft root mounts a subtrie of its own.

    A subtrie spells ONE ending, so the walk that enters one can only descend to
    where that ending finishes. That is what bounds an inflection to a single
    step: `dog` takes `'s` and stops, rather than spelling on to `dog's's`. The
    walk relies on it and tests nothing for it, so the build states it here —
    where a rule change could break it — rather than paying for a guard on every
    edge descent.
    """
    reached = set()
    frontier = list(graft_roots)
    chained = []
    while frontier:
        index = frontier.pop()
        if index in reached:
            continue
        reached.add(index)
        for edge in nodes[index].edges:
            if edge.child in graft_roots:
                chained.append((index, edge.child))
            frontier.append(edge.child)
    if chained:
        print(f"❌ '{script}': {len(chained)} mount edge(s) inside a suffix "
              f"subtrie, the first being {chained[:SHADOWED_SURFACES_REPORTED]} "
              f"— an ending must not mount another, or an inflection chains")
        sys.exit(1)


def refuse_composed_surfaces_shadowing_lexicon(script, composed_surfaces, lexical_surfaces):
    """Exit if any composed surface is also a directly-inserted lexical path.

    A stem+graft, or a word+separator+word, spells its surface by concatenation.
    When the dictionary also carries that surface outright, two addresses spell
    one word and which of them wins is a decision nobody has taken — so refuse
    rather than pick.
    """
    shadowed = sorted(set(composed_surfaces) & set(lexical_surfaces))
    if shadowed:
        print(f"❌ '{script}': {len(shadowed)} composed surface(s) also exist as "
              f"lexical paths, the first being "
              f"{shadowed[:SHADOWED_SURFACES_REPORTED]} — decide which address "
              f"owns each before building")
        sys.exit(1)


def arrival_frequency(edge, dialect_tag):
    """The frequency at which `dialect_tag` sees the word this arrival
    completes, or None when the arrival completes no word for that dialect. A
    dialect-specific entry overrides the universal one; falling back to
    universal is the RRP-covers-all rule."""
    if dialect_tag not in edge.is_word and DIALECT_UNIVERSAL not in edge.is_word:
        return None
    freqs = edge.frequency_by_dialect
    if dialect_tag in freqs:
        return freqs[dialect_tag]
    return freqs.get(DIALECT_UNIVERSAL)


def bake_suggestions(nodes, root_idx, graft_roots, dialect_tags):
    """Bake each node's top completions PER DIALECT, then merge into one stored
    list tagged by the dialects that selected each completion.

    For a single dialect, backpropagation returns each node's descendant
    words (itself included) scored by that dialect's penalized frequency,
    and keeps the top-K. Doing this once per dialect and unioning the results —
    tagging every kept completion with the dialects whose top-K contained it —
    yields a stored list that, pruned to any dialect at load, reproduces exactly
    that dialect's top-K.

    STOPS AT EVERY GRAFT ROOT. A baked completion is a bare node index, and the
    reader spells it by walking `parent` down from the node that stored it — a
    hop that only exists inside the lexical hierarchy. A suffix node is shared,
    so it has no such hop and no spelling of its own; storing one as a
    completion would trap the reader. Composed surfaces are reached by the
    correction walk, which carries what it spelled.
    """
    # node_index -> completion_node_index -> set of dialect tags that kept it.
    kept = [dict() for _ in nodes]

    def backpropagate(node_idx, arriving_edge, dialect_tag, depth=0):
        """Return [(word_node_index, penalized_score)] for this subtree
        under `dialect_tag`, and record this node's top-K for that dialect.

        `arriving_edge` is the edge this walk descended to reach `node_idx`, and
        so is where this node's own wordhood and frequency live. Every LEXICAL
        node has exactly one arrival, so no rule is needed to choose among them;
        the multi-arrival suffix nodes are the ones this walk never enters. The
        root is reached by no edge at all, which is why it can never be a word.
        """
        node = nodes[node_idx]
        scores = {}

        own_freq = (None if arriving_edge is None
                    else arrival_frequency(arriving_edge, dialect_tag))
        if own_freq is not None:
            scores[node_idx] = own_freq * (LENGTH_PENALTY_FACTOR ** depth)

        for edge in node.edges:
            if edge.child in graft_roots:
                continue
            for word_idx, score in backpropagate(edge.child, edge, dialect_tag, depth + 1):
                scores[word_idx] = max(scores.get(word_idx, 0), score)

        ranked = sorted(scores.items(), key=lambda item: -item[1])
        limit = MAX_ROOT_SUGGESTIONS if node_idx == root_idx else MAX_SUGGESTIONS
        for word_idx, _ in ranked[:limit]:
            kept[node_idx].setdefault(word_idx, set()).add(dialect_tag)

        return ranked

    print("Backpropagating per dialect...")
    for dialect_tag in dialect_tags:
        backpropagate(root_idx, None, dialect_tag)

    # Freeze each node's merged suggestion list. Sort by completion node index
    # for a deterministic on-disk order (the active-dialect prune + frequency
    # re-rank at query time decides final display order, so this order is only
    # for reproducibility).
    for node_idx, node in enumerate(nodes):
        node.suggestions = [
            (word_idx, kept[node_idx][word_idx])
            for word_idx in sorted(kept[node_idx].keys())
        ]


def serialize_trie(nodes, roots, output_dir, script):
    """Serialize Trie to binary file (words reconstructed from Trie paths).

    Header layout (little-endian):
      magic       : UInt32
      nodeCount   : UInt32
      rootCount   : UInt32, then per root, ascending by node index:
                      nodeIndex : UInt32
                      kind      : UInt8 (see ROOT_KIND_*) + 3 pad

    Per-node layout (little-endian, 4-byte aligned):
      char        : UInt8 length + UTF-8 bytes, padded to 4 bytes
      parent      : UInt32
      edges       : UInt32 count, then per edge
                      UInt32 child index
                      UInt8 is-word dialect mask
                      UInt8 frequency-entry count
                      2 pad bytes
                      per entry: UInt8 dialect tag + 3 pad + UInt32 frequency
      suggestions : UInt32 count, then count × UInt32 completion indices,
                    then count × UInt8 dialect-tag masks, padded to 4 bytes

    Wordhood and frequency belong to the EDGE that arrives at a node, not to the
    node — see `Edge`. The is-word mask is stored, never inferred from the
    presence of a frequency entry: a word may have frequency zero.

    An edge into a graft root is a MOUNT, and its entries are instead its log
    price (`mount_price_by_dialect`) as an Int32, whether or not it is itself
    a word. The root table is what tells a reader which edges those are.
    """
    output_dir.mkdir(parents=True, exist_ok=True)

    graft_roots = {index for index, kind in roots if kind == ROOT_KIND_GRAFT}
    trie_file = output_dir / f"{script}-trie.bin"
    print(f"Writing {len(nodes)} nodes to {trie_file}")
    with open(trie_file, 'wb') as f:
        f.write(struct.pack('<I', TRIE_FORMAT_MAGIC))

        # Node count
        f.write(struct.pack('<I', len(nodes)))

        write_root_table(f, roots)

        for node in nodes:
            # Char (length-prefixed UTF-8, 0 length = nil, padded to 4 bytes)
            if node.char:
                char_bytes = node.char.encode('utf-8')
                f.write(struct.pack('<B', len(char_bytes)))
                f.write(char_bytes)
                total = 1 + len(char_bytes)
                padding = (4 - (total % 4)) % 4
                f.write(b'\x00' * padding)
            else:
                f.write(struct.pack('<B', 0))
                f.write(b'\x00' * 3)

            # Parent (UInt32) — now aligned
            f.write(struct.pack('<I', node.parent))

            # Edges: child index plus what that arrival completes.
            f.write(struct.pack('<I', len(node.edges)))
            for edge in node.edges:
                f.write(struct.pack('<I', edge.child))
                if edge.child in graft_roots:
                    entries, value_format = edge.log_price_by_dialect, '<i'
                else:
                    entries, value_format = edge.frequency_by_dialect, '<I'
                f.write(struct.pack('<B', dialect_tag_mask(edge.is_word)))
                f.write(struct.pack('<B', len(entries)))
                f.write(b'\x00' * 2)  # Pad to keep the entries 4-byte aligned.
                for dialect_tag, value in sorted(entries.items()):
                    f.write(struct.pack('<B', dialect_tag))
                    f.write(b'\x00' * 3)  # Pad the tag to keep the value aligned.
                    f.write(struct.pack(value_format, value))

            # Suggestions: parallel arrays keep the alignment simple — all
            # indices (UInt32) first, then all dialect masks (UInt8), padded.
            f.write(struct.pack('<I', len(node.suggestions)))
            for word_idx, _ in node.suggestions:
                f.write(struct.pack('<I', word_idx))
            for _, dialect_tags in node.suggestions:
                f.write(struct.pack('<B', dialect_tag_mask(dialect_tags)))
            mask_padding = (4 - (len(node.suggestions) % 4)) % 4
            f.write(b'\x00' * mask_padding)


# nodeIndex (4) + kind (1) + 3 pad, keeping the 4-byte alignment the Swift
# loader's fixed-width reads require. MUST match `rootTableEntryBytes` in
# AutocompleteTrie.swift.
ROOT_TABLE_ENTRY_BYTES = 8


def write_root_table(handle, roots):
    """Write the header's root table: a count, then one entry per root."""
    handle.write(struct.pack('<I', len(roots)))
    for node_index, kind in roots:
        handle.write(struct.pack('<I', node_index))
        handle.write(struct.pack('<B', kind))
        handle.write(b'\x00' * 3)


def dialect_tag_mask(dialect_tags):
    """Pack a set of dialect tags into a bitmask for compact storage: bit N is
    set when tag N is in the set. UNIVERSAL (tag 0) uses bit 0. Reconstructed on
    the Swift side by testing the active dialect's bit."""
    mask = 0
    for tag in dialect_tags:
        mask |= 1 << tag
    return mask


# What a `--data-dir` must hold besides every script's dictionaries.
AFFIX_RECORDS_NAME = "readlex-affixes.json"


def parse_arguments():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument(
        "--data-dir", type=Path,
        help=f"build from the dictionaries and {AFFIX_RECORDS_NAME} in this "
             f"directory, and write the tries beside them — how the "
             f"SpellingCorrectionKit test fixtures are built. Without it, the "
             f"shipped tries are built from the shipped data.")
    return parser.parse_args()


def main():
    data_dir = parse_arguments().data_dir
    if data_dir is None:
        dictionary_dir = output_dir = RESOURCES_DIR
        records_path = inflection_rules.RECORDS_PATH
    else:
        dictionary_dir = output_dir = data_dir
        records_path = data_dir / AFFIX_RECORDS_NAME

    for script, dialect_sources in SCRIPTS.items():
        print(f"\n{'='*60}")
        print(f"Building {script}")
        print(f"{'='*60}")

        nodes, roots = build_trie(script, dialect_sources, dictionary_dir,
                                  records_path)
        serialize_trie(nodes, roots, output_dir, script)

    print(f"\n{'='*60}")
    print("All Tries built and serialized!")
    print(f"{'='*60}")


if __name__ == '__main__':
    main()
