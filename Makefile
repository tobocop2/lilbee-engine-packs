SHELL := bash
.SHELLFLAGS := -euo pipefail -c

SHELLCHECK_VERSION := 0.11.0
ACTIONLINT_VERSION := 1.7.12

ENGINE ?= all
CELL ?=
PUBLISHED ?=

REPO ?= tobocop2/lilbee-engine-packs
DIR ?= dist
SUFFIX ?=
LILBEE_TAG ?=
LILBEE_COMMIT ?=

RUN ?=

# The recipes read these from the environment, so no value of them becomes a part of a shell line.
# GIVEN_ENGINE is ENGINE without the default of this file.
export REPO DIR SUFFIX RUN LILBEE_TAG LILBEE_COMMIT
export GIVEN_ENGINE = $(if $(filter file,$(origin ENGINE)),,$(ENGINE))

.PHONY: plan pack publish-dry release publish tools lint test check

# Build each unpublished cell of an engine that this computer can build, then publish them.
# The tag suffix is the engine name unless SUFFIX is given.
#   make release ENGINE=mistralrs
release:
	@GITHUB_REPOSITORY="$$REPO" bash scripts/release.sh "$$GIVEN_ENGINE" "$$SUFFIX"

# Publish the packs of a folder, as the publish job does. RUN takes the packs of an earlier workflow run.
#   make publish DIR=packs SUFFIX=llama
#   make publish RUN=123456 ENGINE=ik SUFFIX=ik
# Give the lilbee commit that built the packs: LILBEE_REF_INPUT=<commit>. The default is main.
publish:
	@GITHUB_REPOSITORY="$$REPO" ENGINE="$$GIVEN_ENGINE" \
	  bash scripts/local_publish.sh "$(if $(RUN),$(if $(filter file,$(origin DIR)),,$$DIR),$$DIR)" "$$SUFFIX"

# Print the tag, the asset names and the notes of a release, and create nothing. gh reads the releases of REPO,
# so it needs a login. DIR holds the pack archives. By default the lilbee tag and commit come from LILBEE_REF_INPUT, else main.
#   make publish-dry DIR=dist SUFFIX=x
publish-dry:
	@tag="$$LILBEE_TAG"; commit="$$LILBEE_COMMIT"; \
	if [ -z "$$tag" ] || [ -z "$$commit" ]; then \
	  out="$$(bash scripts/lilbee_ref.sh)"; \
	  tag="$${tag:-$$(sed -n 's/^tag=//p' <<< "$$out")}"; \
	  commit="$${commit:-$$(sed -n 's/^commit=//p' <<< "$$out")}"; \
	fi; \
	GITHUB_REPOSITORY="$$REPO" bash scripts/publish.sh --dry-run "$$DIR" "$$SUFFIX" "$$tag" "$$commit"

# Print the matrix JSON that build-packs.yml uses: make plan ENGINE=tei CELL=tei-linux-x86_64-cpu
# LILBEE_DIR names a lilbee tree, which holds the cells and the pins. PUBLISHED names the list of published packs, as scripts/published.sh writes it. The plan then drops those cells.
plan:
	@bash scripts/plan.sh "$(ENGINE)" "$(CELL)" "" "$(PUBLISHED)"

# Build and check one cell into dist/<id>/ on this computer: make pack CELL=mistralrs-linux-x86_64-cpu
pack:
	@bash scripts/pack.sh "$(CELL)"

# Fail when a tool is missing or has another version. Nothing is skipped.
tools:
	@for tool in bats git jq uv yq; do \
	  command -v "$$tool" >/dev/null || { echo "make: $$tool is not installed" >&2; exit 1; }; \
	done
	@shellcheck --version 2>/dev/null | grep -qx 'version: $(SHELLCHECK_VERSION)' \
	  || { echo "make: shellcheck $(SHELLCHECK_VERSION) is required (scripts/install_lint_tools.sh installs it)" >&2; exit 1; }
	@actionlint --version 2>/dev/null | head -n 1 | grep -qx '$(ACTIONLINT_VERSION)' \
	  || { echo "make: actionlint $(ACTIONLINT_VERSION) is required (scripts/install_lint_tools.sh installs it)" >&2; exit 1; }

lint: tools
	shellcheck scripts/*.sh scripts/*.bash tests/*.bash tests/stubs/*
	actionlint .github/workflows/*.yml

test: tools
	bats tests/

check: lint test
