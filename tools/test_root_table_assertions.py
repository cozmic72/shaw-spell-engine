#!/usr/bin/env python3
"""Regression tests for the two build-time refusals guarding the root table.

WHY THESE REFUSE RATHER THAN WARN. A word's address is a string of node indices
decoded in REVERSE, terminated structurally when the walk reaches the script's
valid root. Neither fault below crashes anything: a second unarrived node makes
addresses terminate early and decode into a plausible WRONG word, and a composed
surface that also exists as a lexical path gives one word two addresses with no
rule saying which wins. Both must be caught while the trie is still in memory,
never trusted to the loader.

Run: python3 tools/test_root_table_assertions.py
"""

import sys
from pathlib import Path

SCRIPT_DIR = Path(__file__).parent
sys.path.insert(0, str(SCRIPT_DIR))

from build_trie import (
    ROOT_KIND_GRAFT,
    ROOT_KIND_VALID,
    Edge,
    TrieNode,
    build_root_table,
    refuse_composed_surfaces_shadowing_lexicon,
    refuse_unless_one_valid_root,
)

FAILURES = []


def check(condition, message):
    if condition:
        print(f"  ok   {message}")
    else:
        print(f"  FAIL {message}")
        FAILURES.append(message)


def link(nodes, parent_idx, char):
    """Append a child of `parent_idx` and return its index."""
    child_idx = len(nodes)
    nodes.append(TrieNode(char=char, parent=parent_idx))
    nodes[parent_idx].edges.append(Edge(child_idx))
    return child_idx


def single_root_nodes():
    """Root -> 'a' -> 'b': one unarrived node, as every trie built today is."""
    nodes = [TrieNode()]
    link(nodes, link(nodes, 0, "a"), "b")
    return nodes


def refusal_exit_code(refusal, *arguments):
    """Run `refusal`, returning its exit code, or None if it did not refuse."""
    try:
        refusal(*arguments)
    except SystemExit as exit_call:
        return exit_call.code
    return None


def test_one_valid_root_passes():
    code = refusal_exit_code(refuse_unless_one_valid_root, "shavian", single_root_nodes())
    check(code is None, "a trie with exactly one unarrived node is accepted")


def test_two_unarrived_nodes_refuse():
    nodes = single_root_nodes()
    orphan_idx = len(nodes)
    nodes.append(TrieNode(char="c"))       # No edge arrives at it.
    link(nodes, orphan_idx, "d")

    code = refusal_exit_code(refuse_unless_one_valid_root, "shavian", nodes)
    check(code == 1, f"a second unarrived node refuses with exit 1 (got {code})")


def test_no_unarrived_node_refuses():
    """A cycle leaves the trie rootless — no address can terminate."""
    nodes = [TrieNode()]
    child_idx = link(nodes, 0, "a")
    nodes[child_idx].edges.append(Edge(0))

    code = refusal_exit_code(refuse_unless_one_valid_root, "shavian", nodes)
    check(code == 1, f"a trie with no unarrived node refuses with exit 1 (got {code})")


def test_disjoint_composed_and_lexical_surfaces_pass():
    code = refusal_exit_code(
        refuse_composed_surfaces_shadowing_lexicon,
        "shavian", {"𐑣𐑴𐑐𐑦𐑙"}, {"𐑣𐑪𐑐", "𐑣𐑴𐑐"},
    )
    check(code is None, "composed surfaces absent from the lexicon are accepted")


def test_no_composed_surfaces_pass():
    """Today's build path: nothing composes, so nothing can collide."""
    code = refusal_exit_code(
        refuse_composed_surfaces_shadowing_lexicon,
        "shavian", frozenset(), {"𐑣𐑪𐑐", "𐑣𐑴𐑐"},
    )
    check(code is None, "an empty composed set is accepted")


def test_composed_surface_shadowing_a_lexical_path_refuses():
    code = refusal_exit_code(
        refuse_composed_surfaces_shadowing_lexicon,
        "shavian", {"𐑣𐑴𐑐𐑦𐑙"}, {"𐑣𐑴𐑐", "𐑣𐑴𐑐𐑦𐑙"},
    )
    check(code == 1, f"a composed surface that is also a lexical path refuses with exit 1 (got {code})")


def test_root_table_marks_one_valid_root_and_the_rest_grafts():
    nodes = single_root_nodes()
    roots = build_root_table("shavian", nodes, 0, {2})
    check(roots == [(0, ROOT_KIND_VALID), (2, ROOT_KIND_GRAFT)],
          f"the lexical root is valid and a mounted subtrie root is a graft "
          f"(got {roots})")


def test_root_table_is_ascending_by_node_index():
    """The loader reads the table in order, so the build must write it in one."""
    nodes = single_root_nodes()
    roots = build_root_table("shavian", nodes, 0, {2, 1})
    indices = [index for index, _ in roots]
    check(indices == sorted(indices),
          f"roots are written ascending by node index (got {indices})")


def test_graft_root_colliding_with_the_valid_root_refuses():
    """A graft root equal to the valid root would make the one root ambiguous:
    it would both terminate an address and mount a suffix."""
    nodes = single_root_nodes()
    code = refusal_exit_code(build_root_table, "shavian", nodes, 0, {0})
    check(code == 1,
          f"a graft root colliding with the valid root refuses with exit 1 "
          f"(got {code})")


def main():
    for test in (
        test_one_valid_root_passes,
        test_two_unarrived_nodes_refuse,
        test_no_unarrived_node_refuses,
        test_disjoint_composed_and_lexical_surfaces_pass,
        test_no_composed_surfaces_pass,
        test_composed_surface_shadowing_a_lexical_path_refuses,
        test_root_table_marks_one_valid_root_and_the_rest_grafts,
        test_root_table_is_ascending_by_node_index,
        test_graft_root_colliding_with_the_valid_root_refuses,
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
