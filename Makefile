.ONESHELL:
  SHELL := /bin/bash

help: ## Show this help message
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-32s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

.PHONY: help

# Every shell file: libs, tests and helpers by extension, wrappers by
# location (no extension). Not test/vendor/, the bats submodules, which
# have their own lint tooling.
LINT_FILES := $(shell find local test -path test/vendor -prune -o -type f \
	\( -name '*.sh' -o -name '*.bash' -o -name '*.bats' -o -path 'local/bin/*' \) \
	-print | sort)

lint: ## Lint all shell files with ShellCheck using .shellcheckrc (docs/STYLEGUIDE.md)
	shellcheck $(LINT_FILES)

.PHONY: lint

test_bats_bin := test/vendor/bats-core/bin/bats
# bats runs the tests of a file in parallel with GNU parallel. Without it,
# they run one at a time.
test_jobs := $(if $(shell command -v parallel 2> /dev/null),--jobs $(shell nproc 2> /dev/null || echo 1))
# Only our own test dirs -- NOT `test` itself, which would make --recursive
# descend into the vendored bats-core/bats-support/bats-assert/bats-file/
# bats-mock submodules' own .bats suites. test/bin holds tests for
# local/bin/* and test/lib those for local/lib/bashkit/**/*.sh. Only the
# ones that exist are passed: bats fails the whole run on a path that
# doesn't.
test_dirs := $(wildcard test/bin test/lib)

test: ## Run the bats suites in test/ in parallel (needs the test/vendor/* and vendor/bash-logger submodules)
	${test_bats_bin} \
		${test_jobs} \
		--no-parallelize-across-files \
		--recursive ${test_dirs} \
		--show-output-of-passing-tests \
		--pretty

# Through test/coverage.sh, which keeps kcov from tracing bats itself and
# losing most of the run; its header explains why.
coverage: ## Run the bats suites under kcov and write an HTML coverage report to coverage-report/
	command -v kcov > /dev/null 2>&1 || { echo "kcov not found; install kcov to run 'make coverage'" >&2; exit 1; }
	rm -rf coverage-report
	kcov --include-path=local/bin,local/lib/bashkit \
		coverage-report \
		test/coverage.sh ${test_bats_bin} \
		--recursive ${test_dirs}

.PHONY: test coverage

# Mounts the checkout and git's common dir the way the gitleaks hook in
# .lefthook.yaml does, so the scan works in a worktree or a submodule; the
# comment there explains why.
gitleaks-report: ## Scan the full git history for secrets with gitleaks (podman)
	top="$$(git rev-parse --show-toplevel)" || exit
	common="$$(git rev-parse --path-format=absolute --git-common-dir)" || exit
	mounts=(-v "$${top}:$${top}:O")
	[[ "$${common}" == "$${top}"/* ]] || mounts+=(-v "$${common}:$${common}:O")
	podman run --rm "$${mounts[@]}" --entrypoint sh \
		ghcr.io/gitleaks/gitleaks:latest -c '
			git -C "$$1" rev-parse --git-dir >/dev/null || exit
			exec gitleaks git -v "$$1"
		' sh "$${top}"

.PHONY: gitleaks-report

install: ## Install local/bin and local/lib/bashkit into ~/.local, and .bashkit/ configs into ~/.config/bashkit
	mkdir -p ~/.local/bin
	install -v -t ~/.local/bin/ local/bin/*

	while IFS= read -r -d '' file; do
	  install -v -Dm644 "$${file}" "$${HOME}/.local/lib/bashkit/$${file#local/lib/bashkit/}"
	done < <(find local/lib/bashkit -type f -print0)

	# Never overwrite an installed config: it may hold local edits. Delete
	# it and re-run `make install` to pick up the shipped version.
	config_dir="$${XDG_CONFIG_HOME:-$${HOME}/.config}/bashkit"
	while IFS= read -r -d '' file; do
	  dest="$${config_dir}/$${file#.bashkit/}"
	  if [[ -e "$${dest}" ]]; then
	    echo "kept existing '$${dest}'"
	  else
	    install -v -Dm644 "$${file}" "$${dest}"
	  fi
	done < <(find .bashkit -type f -name '*.conf' -print0)
