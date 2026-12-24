# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What This Repo Is

`bashkit` (github.com:s-fairchild/bashkit.git) is a standalone library of reusable bash functions and containerized-command wrappers. It has its own git history and is consumed as a **vendored git submodule** by other projects (e.g. at `hack/vendor/bashkit/` inside the `forge` repo). The library has no build step or package manifest; every file is plain bash, sourced directly or run as a wrapper executable. `build/` holds the release artifacts built from it: today only the container image (`build/container/`), with other install packages to come, each in its own subdirectory.

## Style guide

**Read `docs/STYLEGUIDE.md` before writing or editing any code here.** It makes the [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html) the baseline and documents every bashkit-specific difference and addition (file naming, namespacing, idempotent sourcing and imports, function comment format, operand validation, getopts pattern, logging/secrets, wrapper entry points). Its appendix lists existing files that don't yet conform — don't copy patterns from those. When a convention changes, update `docs/STYLEGUIDE.md` rather than duplicating rules here.

## Sourcing and paths

- Libraries load their dependencies with `import` (from `os/bk-bootstrap.sh`), at the top of the file, by name: `import core/contract-utils.sh`, or a wrapper relative to the importing file (`import ../../../bin/yq`). Names resolve against bashkit's own library, so libs and wrappers work regardless of the caller's CWD. ShellCheck can't follow `import`, so each one sits under a `# shellcheck source=` directive on a `. /dev/null` line. The directive names a library file the way `import` does (`core/contract-utils.sh`) and a wrapper by its path under `local/` (`bin/yq`), never relative to the file it is in, because ShellCheck resolves directives in followed files against the source paths of the file it started on. A library never sources the bootstrap itself; the entry point does (a consumer's script, or a `local/bin/*` wrapper run as a script). See `docs/STYLEGUIDE.md` §2.2.
- Every library file and wrapper can be sourced any number of times, and each source after the first changes nothing. There are **no `__*_SOURCED` guard variables**; don't add one. A file's top level only imports, defines functions, and defines constants that aren't defined yet (`[[ -v X ]] || readonly X="..."`, or `declare -p` for an array, which also needs `declare -g`). `os/bk-bootstrap.sh` is the one file that keeps a guard, because running it again would empty its record of imported files. `test/lib/sourcing.bats` enforces the rule for every file. See `docs/STYLEGUIDE.md` §2.1.
- The one dependency *outside* this repo is the logging library, `bash-logger/logging.sh`, which supplies `init_logger`, `log_debug`/`log_info`/`log_warn`/`log_error`/`log_fatal`/`log_sensitive`, and the `LOG_LEVEL_*` constants. Neither it nor bashkit defines `ERROR_*` message constants: messages are written out. The boolean spellings are `__BASHKIT_CORE_BOOLEAN_*` (`core/boolean-utils.sh`). Note that `log_*` functions print only their first operand. Nothing sources `logging.sh` by path, and sourcing a library never initializes it: the entry point calls `os::logger_init` from `os/logger.sh`, which does nothing if `init_logger` is already defined (so the first call configures the logger and later calls change nothing) and otherwise sources the first `logging.sh` it finds, in this order:
  1. `vendor/bash-logger/` — this repo's own submodule (`git submodule update --init`)
  2. `../bash-logger/` beside this repo — a copy vendored next to bashkit (e.g. forge's `hack/vendor/bash-logger/`)
  3. `~/.local/lib/bash-logger/`
  4. `/usr/local/lib/bash-logger/`
  5. `/usr/lib/bash-logger/`

  Before sourcing, it rejects a `BASHKIT_VERBOSE` or `BASHKIT_QUIET` that isn't a boolean (`core::bool_is_valid`) and resolves the config file, so a bad environment fails without leaving a half-loaded logger. It then calls `init_logger` with, in order: `--verbose` / `--quiet` when `BASHKIT_VERBOSE` / `BASHKIT_QUIET` are true; `--level "${BASHKIT_LEVEL}"` when set (after `--verbose`, so it wins); `--config <file>` when the environment picks one; `--log <file>` when the environment picks one (`BASHKIT_LOG_FILE`, else `${BASHKIT_ENV}.log` in `BASHKIT_LOG_DIR`; see `os::_logger_log_file_path`); `--name <calling file>`; `--stderr-level DEBUG`; then its own operands, which override everything before them. The config file is `BASHKIT_LOG_CONFIG` (explicit path), else `logging-${BASHKIT_ENV}.conf`, else `logging.conf`. The first directory that has it wins: `BASHKIT_LOG_CONFIG_DIR` (if set), this repo's `.bashkit/` (`dev`, `test`, `ci`, `staging`, `prod`), `../../etc/bashkit` relative to this repo (e.g. forge's `hack/etc/bashkit/`), `${XDG_CONFIG_HOME:-~/.config}/bashkit`, `/usr/local/etc/bashkit`, then `/etc/bashkit`. Installed copies have neither repo-relative directory, so they use the user and system directories. A `BASHKIT_ENV` with no matching file anywhere is a hard error. Shipped configs never set `log_file`, because bash-logger requires it to be absolute and consumers would inherit it.
- Failures are reported with `os::throw "<msg>" || return` (`os/exceptions.sh`), which writes `<caller>() - Exception: <msg>` and a stack trace as one block and returns 1, or `${r}` when the call sets one (`r=5 os::throw ...`). It goes through `log_error` once bash-logger is loaded and straight to stderr before that. `core::fail`, `core::print_stack_trace`, `core::logger_resolve` and `core::_log_entry_debug` no longer exist. `os/bk-bootstrap.sh` sources `os/exceptions.sh` itself, so `os::throw` works as soon as the bootstrap is loaded; most libraries also import it, through `os/logger.sh` or `core/contract-utils.sh`.
- `os/exceptions.sh`, `os/logger.sh` and `core/boolean-utils.sh` run before the logger exists, so they must not use the logging API unguarded and log no entry lines (`core::bool_is_valid` guards its own with `declare -f log_debug`). `os/exceptions.sh` imports nothing, `core/boolean-utils.sh` imports only `os/exceptions.sh`, and `os/logger.sh` imports those two. Don't make `boolean-utils.sh` import `os/logger.sh` (which imports it): ShellCheck, linting from another directory, doesn't recognize that cycle as recursion and follows it until it runs out of memory, which made `make lint` hang.
- `os/bk-bootstrap.sh` is the entry point for scripts that load libraries by name. A script sources it first and then calls `import core/contract-utils virsh` (a file, with or without `.sh`, or a whole directory). A library sourced before it isn't recorded as imported, so the next `import` loads it again, which is harmless because libraries are idempotent. A bare name like those is looked for in bashkit's library first; a script imports its own files as `import ./name`. It sets `nounset`, `errexit` and `pipefail` in the calling shell, and a `PS4` showing file, line and function unless the caller already set its own (kcov's must survive; see *Linting and validation*), and aliases `source` and `.` to `os::import_one` in every file parsed afterwards; that is how the files a library sources itself get recorded, so that `import` loads each file once. Imported files run inside a function, so a library that declares a global at its top level needs `declare -g` or `readonly`. The file's header comment and the comment on `os::import_one` describe the search order.
- Every environment variable bashkit reads for itself is named `BASHKIT_*` (`docs/STYLEGUIDE.md` §3.2; README *Environment variables*). The one unprefixed exception is `XTRACE`, which `local/bin/*` wrappers check when run as scripts. `PODMAN_LOG_LEVEL` was renamed `BASHKIT_PODMAN_LOG_LEVEL` (read by `ignition::{butane,validate,serve}` and the `coreos-installer`/`envsubst`/`yq` wrappers); the old name is no longer read, so don't reintroduce it.
- bashkit only *reads* `BASHKIT_ENV`, `BASHKIT_LOG_FILE`, `BASHKIT_LOG_DIR`, `BASHKIT_LOG_CONFIG`, `BASHKIT_LOG_CONFIG_DIR`, `BASHKIT_VERBOSE`, `BASHKIT_QUIET`, `BASHKIT_LEVEL`, and `BASHKIT_PODMAN_LOG_LEVEL`; never set them inside a library. Development sets them through the committed `.envrc` (direnv, defaults to `dev`), CI through the workflow's `env:`, and consumers through their own environment. Anything that supplies a fallback uses `${BASHKIT_ENV:-default}`, so an outer value always wins.

## Structure

```
.github/workflows/      # release-image.yml: on a published GitHub release, make image-build/image-test/image-push
.bashkit/               # shipped bash-logger configs: logging-{dev,test,ci,staging,prod}.conf
.envrc                  # direnv: BASHKIT_ENV defaults to dev, BASHKIT_LOG_DIR to .log/ (the file is ${BASHKIT_ENV}.log, named at logger init)
.log/                   # local log files; only its .gitignore is tracked
vendor/bash-logger/     # bash-logger submodule (the logging API every file depends on)
build/                  # release artifacts, one subdirectory each
  container/            # Containerfile (docker.io/steve51516/bashkit) and smoke-test.sh (make image-test)
test/                   # bats suites: test_helper.bash (shared setup), coverage.sh (kcov wrapper),
                        #   bin/<name>.bats (local/bin/<name>), lib/<dir>/<file>.bats (local/lib/bashkit/<dir>/<file>.sh),
                        #   lib/sourcing.bats (every file can be sourced again without changing anything),
                        #   lib/os/bk-bootstrap-bench.sh (timings; run by hand)
  vendor/               # bats-core, bats-support, bats-assert, bats-file, bats-mock submodules
coverage-report/        # `make coverage` output (git-ignored)
local/
  bin/                  # wrapper executables; runnable directly OR sourceable (see core/bin-utils.sh)
    bw                  # flatpak Bitwarden CLI passthrough
    coreos-installer    # quay.io/coreos/coreos-installer via podman (getopts -s secret / -m mount)
    envsubst            # envsubst via podman
    yq                  # docker.io/mikefarah/yq via podman
  lib/bashkit/
    array/              # array::* — contains (literal membership test)
    core/               # core::*  — contract-utils (require_operands, require_pipestatus,
                        #            require_nameref, is_option_arg_dup, with_xtrace_suppressed),
                        #            boolean-utils (bool_is_valid, bool_is_true,
                        #            __BASHKIT_CORE_BOOLEAN_* constants), file-utils,
                        #            sha512sum-utils, yq-utils, bin-utils (imports local/bin/*)
    ignition/           # ignition::* — butane, merge (butane -> ignition JSON), validate, serve
    k3s/                # k3s::*   — cluster token generation
    kube/               # kube::*  — kubectl wait/apply/create/delete, kustomize build/build_apply
    openssl/            # openssl::* — private key / self-signed cert generation
    os/                 # os::*    — bk-bootstrap (strict shell options; import / os::import,
                        #            os::import_one, os::source_http), exceptions (throw,
                        #            print_stack_trace; sourced by the bootstrap), logger (logger_init,
                        #            finds and starts bash-logger)
    podman/             # podman::* — container, secret, volume helpers
    virsh/              # virsh::* — domain, network, pool/volume wrappers and *_is_* predicates
```

Most directories have an umbrella file named after them (`core/core.sh`, `virsh/virsh.sh`, …) that just imports every leaf file in that directory. Umbrella files are optional: `array/` and `os/` have none, because `import` loads a leaf file or a whole directory by name. Where one exists, add new leaf files to it. Functions are namespaced by directory (`<dir>::<noun>_<verb>`).

## Install

```bash
make install
```

Copies `local/bin/*` to `~/.local/bin/` and recursively installs `local/lib/bashkit/**` (mode 644) into `~/.local/lib/bashkit/`, preserving subdirectories. It also copies `.bashkit/*.conf` into `${XDG_CONFIG_HOME:-~/.config}/bashkit/`, skipping any file already there so local edits survive (delete a file to get the shipped version again). Installed copies find `bash-logger` at `~/.local/lib/bash-logger/`, `/usr/local/lib/bash-logger/`, or `/usr/lib/bash-logger/` (see *Sourcing and paths*); `make install` doesn't install it.

`PREFIX` (default `~/.local`), `CONFDIR` (default `${XDG_CONFIG_HOME:-~/.config}/bashkit`) and `DESTDIR` relocate the install when set on the command line; they are plain `=` assignments, so an exported `PREFIX` doesn't move it. Wrappers always go to `$PREFIX/bin` and libraries to `$PREFIX/lib/bashkit`, because `core/bin-utils.sh` imports the wrappers at `../../../bin`. Packaging builds on this: the container image runs `make install DESTDIR=/rootfs PREFIX=/usr/local CONFDIR=/usr/local/etc/bashkit`.

## Container image

`make image-build` builds `build/container/Containerfile` with podman from the repo root, with a second build context, `bash-logger`, set to `BASH_LOGGER_DIR` (default the `vendor/bash-logger` submodule, which must be checked out). The build stage installs `bash coreutils-single glibc-minimal-langpack` (plus `IMAGE_EXTRA_PACKAGES`) from `registry.fedoraproject.org/fedora:${FEDORA_VERSION}` (default `latest`, the newest stable release) into `/rootfs` with `dnf --installroot`, runs `make install` into it, and adds `logging.sh` at `/usr/local/lib/bash-logger/`; the final stage is `FROM scratch` with that one directory. So the build stage copies only `Makefile`, `.bashkit/` and `local/`: anything `make install` reads at parse time must work without `build/` or `test/` (why `LINT_FILES` is a deferred `=`). `make image-test` pipes `build/container/smoke-test.sh` into the image with `BASHKIT_ENV=ci`; `make image-push` pushes every tag in `IMAGE_TAGS` (default `git describe --tags --always --dirty`). `.github/workflows/release-image.yml` runs the three on `release: published` with `IMAGE_TAGS="<release tag>"`, plus `latest` when GitHub marks that release Latest, and logs in with the `DOCKERHUB_USERNAME` variable and `DOCKERHUB_TOKEN` secret. README *Container image* documents use.

## Linting and validation

Tests are bats suites, in the layout forge uses: `test/lib/<dir>/<file>.bats` for `local/lib/bashkit/<dir>/<file>.sh`, `test/bin/<name>.bats` for `local/bin/<name>`, and `test/lib/sourcing.bats` for the sourcing rule. bats and its libraries are submodules under `test/vendor/` (`git submodule update --init`). `make test` runs every suite (files one after another, the tests in a file in parallel when GNU parallel is installed); `test/vendor/bats-core/bin/bats <file>` runs one, from any directory, since suites `load` the helper relative to themselves. `test/test_helper.bash` holds the shared setup and explains how to write a test. The code under test never runs in the bats process: `case_run` runs a script, `bashkit_run` a function after the bootstrap, its imports (`bashkit_imports` in `setup()`) and `os::logger_init`, and `bin_run` a wrapper as a script, each in a bash process and empty working directory of its own, with `run --separate-stderr` semantics. `common_setup` pins `BASHKIT_ENV=test`, chooses no log file (bash-logger then writes only to stderr, where tests assert on it), and points bats-mock at the test's own directory so parallel stubs don't collide. Commands the code runs (podman, virsh, kubectl, kustomize, flatpak, git) are mocked with bats-mock; `stub_args_plan`/`assert_stub_args` check a call's full argument list. A test marked `skip "known bug: ..."` asserts the correct behavior of a defect that isn't fixed yet; remove the skip with the fix.

`make coverage` runs the suites under kcov (`--include-path=local/bin,local/lib/bashkit`) into `coverage-report/` (HTML, plus `cobertura.xml`/`coverage.json` under `coverage-report/coverage.sh/`). It runs bats through `test/coverage.sh`, not directly as forge does: kcov 43 loses trace lines after bash's quoting confuses its quote counting, and bats' own trace is full of it, so bats runs untraced and `_case_exec` hands kcov's `BASH_ENV` (made absolute) back to each case. Three consequences for tests: under coverage every case has xtrace on with kcov's `PS4`, so a case that changes `PS4` or tests `$-` sets `set +x`/`set -x` explicitly first; kcov's `PS4` expands `${BASH_SOURCE}`, which `nounset` rejects at the top level of `bash -c`, so a case starts such a shell with `BASH_ENV=''`; and xtrace prints a `[[ ]]` test's operands without quoting, so kcov 43 prints each line of a multi-line operand after the first as output, and an operand with a `'` makes it drop the trace lines that follow. Compare multi-line text as files (`cmp`), and test a multi-line value's length (`(( ${#x} > 0 ))`) rather than `[[ -n ]]`, as `os::print_stack_trace` does. Lint with `make lint`, which runs `shellcheck` over every shell file using the checked-in `.shellcheckrc`; `.lefthook.yaml` runs the same check on staged files as a pre-commit hook (`lefthook install`). The `linting-code` skill (`.claude/skills/linting-code/SKILL.md`) explains the enabled optional checks, how to lint from a consumer repo, and which `SC1091` findings to expect. For a file with no test, validate runtime behavior by sourcing `os/bk-bootstrap.sh` and importing the file once `vendor/bash-logger` is initialized, or behind a minimal stub of the logging API.
