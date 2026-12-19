# Builds the engine, the tries it reads, and runs both sets of tests.
# GNU make 3.81, which macOS ships, has no grouped targets: hence the stamps.

TOOLS := tools
DATA := external/shaw-spell-data
RESOURCES := Resources
FIXTURES := Tests/Fixtures
STAMPS := $(TOOLS)/.build

READLEX := $(DATA)/readlex.json
AFFIX_RECORDS := $(DATA)/readlex-affixes.json

SHAVIAN_VARIANTS := shavian-gb shavian-us
LATIN_VARIANTS := latin-gb latin-us
TRIE_NAMES := shavian-trie.bin latin-trie.bin

SHAVIAN_FREQUENCIES := $(SHAVIAN_VARIANTS:%=$(TOOLS)/%-word-frequencies.txt)
LATIN_FREQUENCIES := $(TOOLS)/latin-word-frequencies.txt
SHAVIAN_DICTIONARIES := $(SHAVIAN_VARIANTS:%=$(RESOURCES)/%-dictionary.txt)
LATIN_DICTIONARIES := $(LATIN_VARIANTS:%=$(RESOURCES)/%-dictionary.txt)
TRIES := $(TRIE_NAMES:%=$(RESOURCES)/%)
FIXTURE_TRIES := $(TRIE_NAMES:%=$(FIXTURES)/%)
FIXTURE_INPUTS := $(FIXTURES)/readlex-affixes.json \
    $(patsubst %,$(FIXTURES)/%-dictionary.txt,$(SHAVIAN_VARIANTS) $(LATIN_VARIANTS))

# The dictionary generators bake suppression from the same rules the trie
# builder grafts, so a rule edit must invalidate both.
INFLECTION_MODULES := $(addprefix $(TOOLS)/,inflection_rules.py readlex_lemma.py pos_column.py)
TRIE_BUILDER := $(TOOLS)/build_trie.py $(TOOLS)/affix_weights.py $(INFLECTION_MODULES)

PYTHON_TESTS := $(notdir $(wildcard $(TOOLS)/test_*.py))

.DEFAULT_GOAL := help
.DELETE_ON_ERROR:
.PHONY: help build test test-tools test-engine tries fixture-tries clean

help:
	@echo "make build          Build the Swift library"
	@echo "make tries          Build the dictionary tries into $(RESOURCES)/"
	@echo "make test           Run the Python and the Swift tests"
	@echo "make test-tools     Run the Python tests only"
	@echo "make test-engine    Run the Swift tests only"
	@echo "make fixture-tries  Build the Swift tests' small tries"
	@echo "make clean          Delete everything make builds"

tries: $(TRIES)
fixture-tries: $(FIXTURE_TRIES)

# ---------------------------------------------------------------------------
# Generators
#
# Each writes several files in one pass, so each has one stamp that runs it and
# its outputs depend on the stamp. The stamp is touched BEFORE the generator
# runs: no output is then older than it, and an input edited during the run
# still counts as newer.
# ---------------------------------------------------------------------------

define require
@command -v $(1) >/dev/null || { echo "ERROR: $(1) is not installed or not on PATH. See README.md, Prerequisites." >&2; exit 1; }
endef

define run-generator
$(call require,python3)
@mkdir -p $(STAMPS) $(RESOURCES)
@touch $@
cd $(TOOLS) && python3 $(1) || { rm -f "$(CURDIR)/$@"; exit 1; }
endef

# make sees a current stamp and stops, so a deleted output would stay deleted.
# $(1) is the stamp, $(2) its outputs.
define rerun-if-output-missing
ifneq ($(filter-out $(wildcard $(2)),$(2)),)
.PHONY: $(1)
endif
endef

$(eval $(call rerun-if-output-missing,$(STAMPS)/frequencies,$(SHAVIAN_FREQUENCIES)))
$(eval $(call rerun-if-output-missing,$(STAMPS)/shavian-dictionaries,$(SHAVIAN_DICTIONARIES)))
$(eval $(call rerun-if-output-missing,$(STAMPS)/latin-dictionaries,$(LATIN_DICTIONARIES) $(LATIN_FREQUENCIES)))
$(eval $(call rerun-if-output-missing,$(STAMPS)/tries,$(TRIES)))
$(eval $(call rerun-if-output-missing,$(STAMPS)/fixture-tries,$(FIXTURE_TRIES)))

$(STAMPS)/frequencies: $(TOOLS)/generate_dictionary.py $(INFLECTION_MODULES) \
    $(READLEX) $(AFFIX_RECORDS)
	$(call run-generator,generate_dictionary.py)

$(STAMPS)/shavian-dictionaries: $(TOOLS)/generate_shavian_dictionary.py \
    $(TOOLS)/pos_column.py $(STAMPS)/frequencies
	$(call run-generator,generate_shavian_dictionary.py)

$(STAMPS)/latin-dictionaries: $(TOOLS)/generate_latin_dictionary.py \
    $(TOOLS)/wordnet-words.txt \
    $(TOOLS)/transatlantic_spelling.py $(INFLECTION_MODULES) \
    $(READLEX) $(AFFIX_RECORDS)
	$(call run-generator,generate_latin_dictionary.py)

$(STAMPS)/tries: $(TRIE_BUILDER) $(AFFIX_RECORDS) \
    $(STAMPS)/shavian-dictionaries $(STAMPS)/latin-dictionaries
	$(call run-generator,build_trie.py)

$(STAMPS)/fixture-tries: $(TRIE_BUILDER) $(FIXTURE_INPUTS)
	$(call run-generator,build_trie.py --data-dir ../$(FIXTURES))

$(TRIES): $(STAMPS)/tries ;
$(FIXTURE_TRIES): $(STAMPS)/fixture-tries ;

$(READLEX) $(AFFIX_RECORDS):
	@echo "ERROR: no $@. The dictionary data submodule is not checked out. Run:" >&2
	@echo "         git submodule update --init $(DATA)" >&2
	@false

# ---------------------------------------------------------------------------
# Swift and tests. SwiftPM tracks its own dependencies.
# ---------------------------------------------------------------------------

build:
	$(call require,swift)
	swift build

test: test-tools test-engine

# Every script runs even when an earlier one fails. Some read the generated
# dictionaries and skip those that are absent, so all are built first.
test-tools: $(TRIES)
	$(call require,python3)
	@status=0; \
	for script in $(PYTHON_TESTS); do \
	  echo "== $$script"; \
	  (cd $(TOOLS) && python3 "$$script") || status=1; \
	done; \
	exit $$status

# The tests use Swift Testing, which toolchains before 6.0 do not include.
test-engine: $(TRIES) $(FIXTURE_TRIES)
	$(call require,swift)
	@swift --version 2>&1 | grep -Eq 'Swift version ([6-9]|[1-9][0-9])\.' || { \
	  echo "ERROR: the tests need Swift 6.0 or later. See README.md, Prerequisites." >&2; exit 1; }
	swift test

clean:
	rm -rf .build $(RESOURCES) $(STAMPS) $(TOOLS)/__pycache__
	rm -f $(FIXTURE_TRIES) $(SHAVIAN_FREQUENCIES) $(LATIN_FREQUENCIES)
