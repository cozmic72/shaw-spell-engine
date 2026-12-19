# shaw-spell-engine

A Swift library that checks, corrects and completes words typed in Shavian or
in Latin script, with the tools that build its dictionaries.

This is a copy of the engine inside the Shaw Keys keyboard. The
`shaw-imperial` repository still has its own copy and does not use this one, and
nothing keeps the two in step.

## Architecture

**`Sources/SpellingCorrectionKit`** is the library. It depends on nothing but
Foundation, so that it builds wherever Swift does. `AutocompleteTrie` holds one
script's dictionary for one dialect, British or American, and `lookUp` answers
whether a word is valid and which corrections are nearest. `isValidWord` gives
the same verdict without searching for corrections, for a caller such as a
spell checker that only accepts or rejects words. Corrections follow weighted
rules: likely misspellings for each script and, in Latin, neighbouring keys.

The library writes nothing to standard output, and nothing to standard error
unless it traps, so a service answering on either can host it. A trie file that
is missing or malformed throws an `AutocompleteError` saying why; one that
cannot be read throws the Foundation error from reading it.

**`tools`** builds the dictionaries. They are tries in a private binary format,
one file per script with both dialects inside. Suffixes such as plurals and
possessives are attached by rule rather than listed word by word.
`build_trie.py` writes the format and `AutocompleteTrie` reads it. The format
has no version number, so an old file can be misread: change both together.

**`external/shaw-spell-data`** is a submodule holding the source lexicon,
`readlex.json`, and the suffix rules, `readlex-affixes.json`.

**`tools/wordnet-words.txt`** lists ordinary English words that `readlex.json`
lacks, such as "softball", leaving out those rare in film subtitles. It also
lists the names `readlex.json` lacks, such as "Socrates", however rare. It is a
stopgap until a supplementary lexicon, `readlex-supplemental.json`, is
published. The Latin dictionaries take its words at frequency 0, so they rank no
higher than any other word. The Shavian dictionaries cannot use it, because it
has no pronunciations. `derive_wordnet_words.py` wrote it and says how to remake
or retire it. That script, which no build runs, also needs PyYAML.

**`external/english-wordnet`** is the submodule that script reads. Keep it at
its present commit, `9cb02f2`: WordNet removed its proper nouns soon after, in
`f302054`, so a list made from any later commit loses the names.

The library does not bundle the tries or look for them. The host program passes
a `ResourceLoading` that says where they are.

## Prerequisites

- **Both:** git, GNU make, and Python 3.9 or later. The Python tools use only
  the standard library.
- **macOS:** Xcode 16 or later, which provides Swift 6 and XCTest.
- **Ubuntu:** `sudo apt install git make python3 curl`, and Swift 6.0 or later
  from [swift.org](https://www.swift.org/install/linux/). Swift needs further
  system packages: install the ones its installer names before building.

The data submodule, the only one a build needs, is fetched over SSH, so the
machine needs a key registered with GitHub. It takes about 600 MB on disk once
checked out.

This has been built and tested on macOS only. Linux is untested.

## Build and test

In a fresh clone:

```sh
git submodule update --init external/shaw-spell-data
make build    # the library
make tries    # the dictionaries, into Resources/
make test     # Python tests, then Swift tests; builds the tries it needs
```

`make` alone lists the targets. Everything generated is ignored by git.

Two Swift tests fail, so `make test` exits with an error. Both
report on the dictionary data, not the engine, and any other failure is new:

- `ShippedDictionaryDataChecks/aConfusableLetterSwapIsCorrectedToTheIntendedWord`,
  for one of its argument pairs
- `ShippedDictionaryDataChecks/theLettersISpellOnlyTheCapitalisedPronoun`

## Licence

The code is under the MIT licence in `LICENSE`. `tools/wordnet-words.txt` is
derived from [Open English WordNet](https://github.com/globalwordnet/english-wordnet)
and Princeton WordNet, under CC BY 4.0 and the WordNet licence; its header
carries both notices. The Latin trie contains those words, so a program that
ships it must credit both.
