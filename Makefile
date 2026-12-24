.ONESHELL:
  SHELL := /bin/bash

help: ## Show this help message
	@awk 'BEGIN {FS = ":.*##"} /^[a-zA-Z0-9_-]+:.*##/ { printf "  \033[36m%-32s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)

.PHONY: help

# Every shell file: libs, tests and helpers by extension, wrappers by
# location (no extension). Not test/vendor/, the bats submodules, which
# have their own lint tooling. Expanded only by `make lint`, since the
# image build runs `make install` without build/ or test/.
LINT_FILES = $(shell find build local test -path test/vendor -prune -o -type f \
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
		--show-output-of-passing-tests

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

# Where `make install` puts files. The defaults install for the current
# user; the container image (and later, packages) set them on the command
# line:
#
#   make install DESTDIR=/rootfs PREFIX=/usr/local CONFDIR=/usr/local/etc/bashkit
#
# Wrappers go in $(PREFIX)/bin and libraries in $(PREFIX)/lib/bashkit. The
# two can't be split up: core/bin-utils.sh imports the wrappers from
# ../../../bin relative to itself. The shell expands CONFDIR, so the
# default follows XDG_CONFIG_HOME. DESTDIR goes in front of every path, and
# isn't part of the layout the files find each other by.
PREFIX = $(HOME)/.local
CONFDIR = $${XDG_CONFIG_HOME:-$${HOME}/.config}/bashkit
DESTDIR =

install: ## Install local/bin and local/lib/bashkit into ~/.local, and .bashkit/ configs into ~/.config/bashkit (PREFIX, CONFDIR, DESTDIR move them)
	bin_dir="$(DESTDIR)$(PREFIX)/bin"
	lib_dir="$(DESTDIR)$(PREFIX)/lib/bashkit"
	config_dir="$(DESTDIR)$(CONFDIR)"

	mkdir -p "$${bin_dir}" || exit
	install -v -t "$${bin_dir}/" local/bin/* || exit

	while IFS= read -r -d '' file; do
	  install -v -Dm644 "$${file}" "$${lib_dir}/$${file#local/lib/bashkit/}" || exit
	done < <(find local/lib/bashkit -type f -print0)

	# Never overwrite an installed config: it may hold local edits. Delete
	# it and re-run `make install` to pick up the shipped version.
	while IFS= read -r -d '' file; do
	  dest="$${config_dir}/$${file#.bashkit/}"
	  if [[ -e "$${dest}" ]]; then
	    echo "kept existing '$${dest}'"
	  else
	    install -v -Dm644 "$${file}" "$${dest}" || exit
	  fi
	done < <(find .bashkit -type f -name '*.conf' -print0)

.PHONY: install

# The container image, docker.io/steve51516/bashkit (build/container/).
# Set any of these on the command line, e.g.
#
#   make image-build image-test IMAGE_TAGS="v1.2.0 latest"
#
# IMAGE_TAGS are the tags image-build gives the image and image-push
# pushes; the first one is also its version label. FEDORA_VERSION is the
# registry.fedoraproject.org/fedora tag its packages come from (latest: the
# newest stable release). IMAGE_EXTRA_PACKAGES are Fedora packages to add,
# e.g. "jq openssl". BASH_LOGGER_DIR is the bash-logger checkout that
# logging.sh comes from.
IMAGE_REPO = docker.io/steve51516/bashkit
IMAGE_TAGS = $(or $(shell git describe --tags --always --dirty 2> /dev/null),dev)
BUILD_CONTAINER_DIR = build/containers
BUILD_CONTAINER_CONTEXT_DIR_BASHKIT = $(BUILD_CONTAINER_DIR)/bashkit
BASH_LOGGER_DIR = vendor/bash-logger

image_ref = $(IMAGE_REPO):$(firstword $(IMAGE_TAGS))

# $(call containerfile_args,DIR): a --file option for each of DIR's
# Containerfiles: `Containerfile`, `Containerfile-*`, or both. podman joins
# them in the order given and a stage must come after the ones it uses, so
# they are sorted by name: number them (Containerfile-01.fetch, ...).
containerfile_args = $(addprefix --file ,$(or \
	$(sort $(wildcard $(1)/Containerfile $(1)/Containerfile-*)), \
	$(error no Containerfile in $(1))))

image-build: ## Build the container image (build/container/), tagged with each of IMAGE_TAGS
	if [[ ! -f "$(BASH_LOGGER_DIR)/logging.sh" ]]; then
	  echo "$(BASH_LOGGER_DIR)/logging.sh not found; run: git submodule update --init $(BASH_LOGGER_DIR)" >&2
	  exit 1
	fi
	bash_logger_version="$$(sed -n 's/.*BASH_LOGGER_VERSION="\([^"]*\)".*/\1/p' \
	  "$(BASH_LOGGER_DIR)/logging.sh")"
	podman build \
	  --pull=newer \
	  $(call containerfile_args,$(BUILD_CONTAINER_CONTEXT_DIR_BASHKIT)) \
	  --build-context "bash-logger=$(BASH_LOGGER_DIR)" \
	  --build-arg-file $(BUILD_CONTAINER_CONTEXT_DIR_BASHKIT)/argfile.conf \
	  --label "org.opencontainers.image.version=$(firstword $(IMAGE_TAGS))" \
	  --label "org.opencontainers.image.revision=$$(git rev-parse HEAD 2> /dev/null)" \
	  --label "org.opencontainers.image.created=$$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
	  --label "io.github.s-fairchild.bash-logger.version=$${bash_logger_version}" \
	  $(foreach tag,$(IMAGE_TAGS),--tag "$(IMAGE_REPO):$(tag)") \
	  .

# Fed to bash on stdin, so nothing is mounted into the container.
image-test: ## Smoke-test the image built for the first of IMAGE_TAGS (build/container/smoke-test.sh)
	podman run --rm -i --network=none --env BASHKIT_ENV=ci \
	  "$(image_ref)" bash -s < $(BUILD_CONTAINER_CONTEXT_DIR_BASHKIT)/smoke-test.sh

image-push: ## Push the image's IMAGE_TAGS to docker.io; log in first (podman login docker.io)
	for tag in $(IMAGE_TAGS); do
	  podman push "$(IMAGE_REPO):$${tag}" || exit
	done

.PHONY: image-build image-test image-push
