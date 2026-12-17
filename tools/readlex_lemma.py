#!/usr/bin/env python3
"""The lemma a readlex record inflects from.

Every record carries a `lemma` link, `{Latn, pos, Shaw}`, naming the reading it
is a form of, and that link — not the key a record is filed under — is what
ties a form to its lemma: `gave` is filed under `gave_VVD_𐑜𐑱𐑝` and links to
`give`. A group's key `latn_POS_shavian` names the lemma of the group as a
whole, for readers that work group by group.
"""

import re

_READLEX_KEY = re.compile(r"^(?P<latn>.*)_(?P<pos>[^_]*)_(?P<shavian>[^_]*)$")

# The only readlex keys that carry no POS/Shavian suffix. Listed rather than
# tolerated wholesale so a newly malformed key fails the build instead of
# silently taking this path.
_KEYS_WITHOUT_POS_SUFFIX = frozenset({"centigrade"})


def lemma_link(key, records):
    """The `{Latn, pos, Shaw}` lemma of the group filed under `key`, its Latin
    lowercased as upstream's lemma slot is.

    A key known to be malformed names its lemma through its first record.
    """
    match = _READLEX_KEY.match(key)
    if match:
        return {"Latn": match["latn"].lower(), "pos": match["pos"],
                "Shaw": match["shavian"]}
    if key not in _KEYS_WITHOUT_POS_SUFFIX:
        raise ValueError(
            f"readlex key '{key}' is not lemma_POS_shavian. Only "
            f"{sorted(_KEYS_WITHOUT_POS_SUFFIX)} are known to be malformed; "
            "a new one means the upstream key convention changed"
        )
    head = records[0]
    return {"Latn": head["Latn"].lower(), "pos": head["pos"], "Shaw": head["Shaw"]}


def record_lemma(record):
    """The `{Latn, pos, Shaw}` lemma `record` links to, its Latin lowercased
    as `lemma_link`'s is."""
    if "lemma" not in record:
        raise ValueError(f"readlex record {record['Latn']!r} {record['pos']} "
                         f"carries no lemma link")
    link = record["lemma"]
    return {"Latn": link["Latn"].lower(), "pos": link["pos"],
            "Shaw": link["Shaw"]}


def identity(lemma):
    """A lemma link as a hashable `(Latn, pos, Shaw)`."""
    return (lemma["Latn"], lemma["pos"], lemma["Shaw"])
