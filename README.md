# bashkit

A standalone library of reusable bash functions and containerized-command
wrappers. The library has no build step or package manifest — every
file is plain bash, sourced directly or run as a wrapper executable. It is
also published as a [container image](#container-image).

`bashkit` is designed to be **vendored as a git submodule** into a consuming
project (e.g. under `hack/vendor/bashkit/`). Every file here depends on the
logging API from [`bash-logger`](https://github.com/s-fairchild/bash-logger)'s
`logging.sh`:

- `init_logger`
- `log_debug`, `log_info`, `log_warn`, `log_error`, `log_fatal`, `log_sensitive`

Neither bash-logger nor bashkit defines `ERROR_*` message constants; messages
are written out. bashkit's boolean spellings are `__BASHKIT_CORE_BOOLEAN_*`
(`core/boolean-utils.sh`).

A script sources `local/lib/bashkit/os/bk-bootstrap.sh` first and then loads
bashkit with `import`. Every library imports its own dependencies by name,
so `local/bin/*` wrappers and `local/lib/bashkit/**/*.sh` libraries work
regardless of the caller's CWD. A wrapper run as a script sources the
bootstrap itself. Sourcing a library never initializes the logger: the
script calls `os::logger_init` (`os/logger.sh`) once, which, if
`init_logger` isn't already defined, sources the first `logging.sh` it finds:

1. `vendor/bash-logger/` — bashkit's own submodule. Consumers need
   `git submodule update --init --recursive` to check it out.
2. `../bash-logger/` beside bashkit — a copy the consumer vendored next to
   it (e.g. `hack/vendor/bash-logger/` next to `hack/vendor/bashkit/`)
3. `~/.local/lib/bash-logger/`
4. `/usr/local/lib/bash-logger/`
5. `/usr/lib/bash-logger/`

If a consumer loads and initializes `bash-logger` itself before sourcing
bashkit, bashkit uses that setup as-is and ignores everything in
[Logging configuration](#logging-configuration).

## Logging configuration

`os::logger_init` passes `init_logger --config <file>` when the
environment selects a config file:

1. `BASHKIT_LOG_CONFIG=/path/to/file.conf`: that exact file.
2. `BASHKIT_ENV=<name>`: `logging-<name>.conf`.
3. Neither set: `logging.conf`, if there is one; otherwise bash-logger's
   defaults.

It looks for the file in these directories and uses the first match, so an
earlier directory overrides a later one:

1. `BASHKIT_LOG_CONFIG_DIR`, if set
2. bashkit's own [`.bashkit/`](.bashkit/): the `dev`, `test`, `ci`, `staging`,
   and `prod` configs shipped in this repo
3. `../../etc/bashkit` relative to bashkit (e.g. `hack/etc/bashkit/` for a
   copy vendored at `hack/vendor/bashkit/`)
4. `${XDG_CONFIG_HOME:-~/.config}/bashkit` (user; `make install` copies
   `.bashkit/` here)
5. `/usr/local/etc/bashkit` (local system)
6. `/etc/bashkit` (system)

A checkout or vendored copy of bashkit always finds its own `.bashkit/`
first, so for the shipped environment names every later directory only
matters to installed copies (`make install`), which have no `.bashkit/`
beside them. To override a shipped config from a consumer repo, use
`BASHKIT_LOG_CONFIG_DIR`; `../../etc/bashkit` only supplies environment
names bashkit doesn't ship.

Setting `BASHKIT_ENV` to a name that has no `logging-<name>.conf` in any of
these directories is an error. Every log level always goes to stderr, whatever
the config says, so log lines never end up in a caller's `$(...)` capture.

### Verbosity and level

These map onto `init_logger` options and override the config file:

| Variable | Takes | Effect |
| --- | --- | --- |
| `BASHKIT_VERBOSE` | a boolean | true passes `--verbose` (log at DEBUG) |
| `BASHKIT_QUIET` | a boolean | true passes `--quiet` (no console output) |
| `BASHKIT_LEVEL` | a level name or number, e.g. `DEBUG`, `WARN`, `4` | passes `--level`; bash-logger uses `INFO` for a value it doesn't recognize |

A boolean is `true`/`false`, `yes`/`no`, or `on`/`off` in any case, or `1`/`0`
(see `core::bool_is_valid`). Unset or empty means false. Any other value is an
error, and `os::logger_init` fails before loading the logger.
`BASHKIT_LEVEL` wins over the DEBUG level `BASHKIT_VERBOSE` sets, and an
option passed to `os::logger_init` itself wins over all of them.

### Setting `BASHKIT_ENV`

bashkit never sets `BASHKIT_ENV`; it only reads it. Set it from outside, as
close to where the code runs as possible:

- **Developing bashkit:** the committed [`.envrc`](.envrc) sets `dev` for
  [direnv](https://direnv.net/). Install direnv, add its hook to your shell,
  and run `direnv allow` once in the repo. Avoid exporting it from
  `~/.bashrc`, which would apply to every project on the machine.
- **CI (GitHub Actions):** set it in the workflow:

  ```yaml
  env:
    BASHKIT_ENV: ci
  ```

- **Consumers:** set it the same ways in your own repo (your own `.envrc`,
  your own workflow `env:`). Put your own `logging-<name>.conf` files in a
  directory and point `BASHKIT_LOG_CONFIG_DIR` at it. Any environment you
  don't provide a file for falls back to bashkit's `.bashkit/`. An entry
  script that wants a default should keep outer values overridable:

  ```bash
  export BASHKIT_ENV="${BASHKIT_ENV:-prod}"
  ```

An outer setting always wins: `BASHKIT_ENV=dev ./script` overrides CI or
`.envrc`, which override a script's default.

### Logging to a file

Set `BASHKIT_LOG_DIR` to also write log lines to `${BASHKIT_ENV}.log` in that
directory (`bashkit.log` when `BASHKIT_ENV` isn't set). Or set
`BASHKIT_LOG_FILE` to name the file yourself; it wins when both are set.
`os::logger_init` passes the file to `init_logger --log`, which overrides
any `log_file` in the config and creates the file's directory if needed. With
neither set, logs only go to stderr (and the journal, if the config enables
it).

The file name is put together when a script starts, not when
`BASHKIT_LOG_DIR` is exported, so `BASHKIT_ENV=test ./script` logs to
`test.log` even though direnv loaded `.envrc` with `dev`.

- **Developing bashkit:** `.envrc` sets `BASHKIT_LOG_DIR` to `.log/` in the
  checkout, so logs go to `.log/dev.log` by default. `.log/` is committed
  but its contents are git-ignored.
- **Consumers:** set either variable the same way as `BASHKIT_ENV`, or put an
  absolute `log_file = ...` in your own config. A config file's `log_file` must be an
  absolute path, which is why bashkit's shipped configs don't set one.

## Environment variables

Every environment variable bashkit reads for itself starts with `BASHKIT_`.
bashkit only reads them; set them from outside, the same way as
`BASHKIT_ENV`. The prefix keeps a consumer's own variables, and generic
names set for some other purpose, from changing what bashkit does.

| Variable | Read by | Effect |
| --- | --- | --- |
| `BASHKIT_ENV` | `os::logger_init` | Picks the config file and the log file name ([Setting `BASHKIT_ENV`](#setting-bashkit_env)) |
| `BASHKIT_LOG_CONFIG`, `BASHKIT_LOG_CONFIG_DIR` | `os::logger_init` | Picks the config file ([Logging configuration](#logging-configuration)) |
| `BASHKIT_LOG_FILE`, `BASHKIT_LOG_DIR` | `os::logger_init` | Also logs to a file ([Logging to a file](#logging-to-a-file)) |
| `BASHKIT_VERBOSE`, `BASHKIT_QUIET`, `BASHKIT_LEVEL` | `os::logger_init` | Log level ([Verbosity and level](#verbosity-and-level)) |
| `BASHKIT_PODMAN_LOG_LEVEL` | `ignition::butane`, `ignition::validate`, `ignition::serve`, and the `coreos-installer`, `envsubst` and `yq` wrappers | Passed to `podman run --log-level`. Unset, podman uses its default, `warn`; `ignition::serve` always passes `warn` itself |

`BASHKIT_PODMAN_LOG_LEVEL` used to be `PODMAN_LOG_LEVEL`. bashkit no longer
reads the old name, so rename it wherever you set it.

The one unprefixed exception is `XTRACE`: the `local/bin/*` wrappers, run as
scripts, turn on `set -x` when it is a true boolean (an invalid value is
ignored). It is a convention shared with consumers' own entry scripts.

## Structure

```
local/
  bin/                          # standalone wrapper executables (source+run in one file)
    bw                          # flatpak run --command=bw com.bitwarden.desktop wrapper
    coreos-installer            # runs quay.io/coreos/coreos-installer:release via podman
    envsubst                    # runs docker.io/steve51516/envsubst:latest via podman
    yq                          # runs docker.io/mikefarah/yq via podman
  lib/bashkit/
    array/
      contains.sh                # array::contains — literal membership test
    core/
      core.sh                   # umbrella loader for this directory
      bin-utils.sh               # sources local/bin/{bw,coreos-installer,yq} for library-style use
      boolean-utils.sh           # core::bool_is_{valid,true}, __BASHKIT_CORE_BOOLEAN_* constants
      contract-utils.sh          # core::require_{operands,pipestatus,nameref},
                                  # core::is_option_arg_dup, core::with_xtrace_suppressed
      file-utils.sh               # core::file_read_builtin, core::file_read_preserve_newlines,
                                  # core::file_parse_extension
      sha512sum-utils.sh          # core::sha512sum wrapper + core::checksum_parse_hash
    ignition/
      ignition.sh                # umbrella loader for this directory
      butane.sh                  # ignition::butane — runs butane in a container
      merge.sh                   # ignition::gen and friends — compiles butane -> ignition JSON,
                                  # inlines merge[] entries with verification hashes
      ignition-validate.sh        # ignition::validate — runs ignition-validate in a container
      serve.sh                   # ignition::serve — containerized nginx server for serving
                                  # ignition configs over HTTPS
    k3s/
      k3s.sh                     # umbrella loader for this directory
      token-utils.sh              # k3s::token_gen{,_openssl,_tr,_shasum} — cluster token generation
                                  # with fallback chain
    openssl/
      openssl.sh                 # umbrella loader for this directory
      cert-utils.sh               # openssl::private_key_gen, openssl::self_signed_cert_gen
    os/
      bk-bootstrap.sh             # sourced first by a script: strict shell options, `import`,
                                  # os::source_http; sources exceptions.sh
      exceptions.sh               # os::throw, os::print_stack_trace — work with or without
                                  # bash-logger loaded
      logger.sh                   # os::logger_init — finds, configures and starts bash-logger
    podman/
      podman.sh                  # umbrella loader for this directory
      podman-container.sh         # podman::container — runs a nested podman sharing the host's
                                  # rootless graphroot volume
      podman-secret.sh            # podman::secret_{exists,create_replace_from_stdin,
                                  # create_from_file,showsecret,gen_file_secretsdata,filter_by_label}
      podman-volume.sh            # podman::volume_{exists,create,export_untar_stdout}
    virsh/
      virsh.sh                   # umbrella loader for this directory
      virsh-domain.sh             # virsh::domain_{define,undefine,create,start,destroy,
                                  # autostart,is_defined,is_active}
      virsh-network.sh            # virsh::net_{define,activate,destroy,is_defined,is_active,
                                  # is_persistent,is_autostart,autostart,parse_info}
      virsh-pool.sh               # virsh::pool_{define,build,start,autostart,is_defined,is_active},
                                  # virsh::vol_{create,is_present}
```

Each subdirectory's `*.sh` umbrella file (`core.sh`, `podman.sh`, `virsh.sh`,
`ignition.sh`, `k3s.sh`) just imports every leaf file in that directory.
After sourcing `os/bk-bootstrap.sh`, a script imports a leaf file, an
umbrella file, or a whole directory by name
(`import core/contract-utils virsh`). Umbrella files are optional: `array/`
and `os/` have none, since a directory can be imported directly. A script's
own files are `import ./name`: a bare name is looked for in bashkit first.

## Installing

```bash
make install
```

Copies `local/bin/*` to `~/.local/bin/`, recursively copies
`local/lib/bashkit/**` to `~/.local/lib/bashkit/` (preserving subdirectory
structure), and copies `.bashkit/*.conf` to
`${XDG_CONFIG_HOME:-~/.config}/bashkit/`. A config that is already installed
is never overwritten, so local edits survive; delete it and re-run
`make install` to get the shipped version again.

`make install` doesn't install `bash-logger`. Installed copies look for it in
`~/.local/lib/bash-logger/` or `/usr/local/lib/bash-logger/`.

To install somewhere else, set `PREFIX` (wrappers go in `$PREFIX/bin`,
libraries in `$PREFIX/lib/bashkit`), `CONFDIR` (the configs), and
`DESTDIR` (a staging directory put in front of both) on the command line.
The container image installs this way:

```bash
make install DESTDIR=/rootfs PREFIX=/usr/local CONFDIR=/usr/local/etc/bashkit
```

## Container image

[`docker.io/steve51516/bashkit`](https://hub.docker.com/r/steve51516/bashkit)
holds bashkit, the bash-logger it is tested against (the `vendor/bash-logger`
submodule), and bash and coreutils from the newest stable Fedora release, on
a root file system with nothing else in it: about 26 MB, a 10 MB download.
Publishing a GitHub release pushes it as `:<release tag>`, and the release
GitHub marks Latest also as `:latest`. The examples use `:latest`; pin a
release tag in anything that depends on the image.

| Path | Contents |
| --- | --- |
| `/usr/local/lib/bashkit/` | The libraries. Scripts source `/usr/local/lib/bashkit/os/bk-bootstrap.sh` |
| `/usr/local/lib/bash-logger/logging.sh` | bash-logger, where `os::logger_init` finds it |
| `/usr/local/etc/bashkit/` | The shipped `logging-<env>.conf` files |
| `/usr/local/bin/` | The `local/bin/*` wrappers |

The image runs `bash` as root in `/work`, with `LANG=C.UTF-8`. It has no
package manager, and no time zone data, so log times are UTC.

Libraries that need only bash and coreutils work as they are: `array`,
`core` (except `yq-utils` and `bin-utils`, which call the wrappers), `os`,
and `k3s`, which makes tokens with `tr`, since the image has no `openssl`.
The rest call commands the image doesn't have: podman (`podman`,
`ignition`, and the `coreos-installer`, `envsubst` and `yq` wrappers),
`virsh`, `kubectl` and `kustomize` (`kube`), `openssl`, `jq`
(`ignition/merge`), and flatpak (`bw`). [Building on the
image](#building-on-the-image) shows how to add them. Docker runs every
example the same way as podman.

### Running scripts

The examples share this image name and `hello.sh`:

```bash
image=docker.io/steve51516/bashkit:latest

cat > hello.sh <<'EOF'
#!/bin/bash
#
# Greets someone it knows, through bashkit's logger.

. /usr/local/lib/bashkit/os/bk-bootstrap.sh
import os/logger array/contains

os::logger_init

if array::contains "${1:-}" alice bob; then
  log_info "hello, ${1}"
else
  log_warn "who is '${1:-}'?"
fi
EOF
chmod +x hello.sh
```

Check the bash version:

```bash
podman run --rm "${image}" bash --version
```

Run a script from the current directory, mounted read-only at `/work` (`Z`
relabels it for SELinux):

```bash
podman run --rm -v "${PWD}:/work:ro,Z" "${image}" ./hello.sh alice
# 2026-12-24 07:13:43 [INFO] [hello.sh] hello, alice
```

Send it on stdin, with nothing mounted:

```bash
podman run --rm -i "${image}" bash -s bob < hello.sh
```

Run a one-off command. Logs go to stderr, so only the token reaches the
file:

```bash
podman run --rm --network=none "${image}" bash -c '
  . /usr/local/lib/bashkit/os/bk-bootstrap.sh
  import os/logger k3s
  os::logger_init
  k3s::token_gen
' > k3s-token
```

### Logging in the container

Every variable in [Logging configuration](#logging-configuration) works,
passed with `-e`. Pick a shipped config and turn on debug output:

```bash
podman run --rm -e BASHKIT_ENV=staging -e BASHKIT_VERBOSE=true \
  -v "${PWD}:/work:ro,Z" "${image}" ./hello.sh alice
```

`prod` turns on journal logging. The image has no `logger` command or
journal, so bash-logger warns once and logs to stderr only.

Use your own config: mount its directory and point `BASHKIT_LOG_CONFIG_DIR`
at it (or name one file with `BASHKIT_LOG_CONFIG`). A file mounted in
`/etc/bashkit/` also overrides the shipped one of the same name.

```bash
mkdir -p logging
printf '[logging]\nformat = [%%l] %%m\njournal = false\n' > logging/logging-prod.conf

podman run --rm -e BASHKIT_ENV=prod \
  -v "${PWD}/logging:/config:ro,Z" -e BASHKIT_LOG_CONFIG_DIR=/config \
  -i "${image}" bash -s alice < hello.sh
# [INFO] hello, alice
```

Keep a log file on the host. Rootless podman maps the container's root to
you, so the file is yours; under Docker, add `--user "$(id -u):$(id -g)"`
for that.

```bash
mkdir -p logs
podman run --rm -e BASHKIT_ENV=staging \
  -v "${PWD}/logs:/logs:Z" -e BASHKIT_LOG_DIR=/logs \
  -i "${image}" bash -s alice < hello.sh
cat logs/staging.log
```

### Building on the image

Use it as the base of an image for your own script:

```dockerfile
FROM docker.io/steve51516/bashkit:latest
COPY hello.sh /usr/local/bin/hello
ENTRYPOINT ["hello"]
```

```bash
podman build -t hello . && podman run --rm hello alice
```

To use tools the image doesn't have, copy bashkit into an image that has
them. Everything bashkit adds is under `/usr/local/`:

```dockerfile
FROM registry.fedoraproject.org/fedora-minimal:45
RUN dnf -y install jq openssl && dnf clean all
COPY --from=docker.io/steve51516/bashkit:latest /usr/local/ /usr/local/
```

Or, from a checkout, build the image with more Fedora packages in it
(51 MB with these two):

```bash
git submodule update --init vendor/bash-logger
make image-build IMAGE_EXTRA_PACKAGES="jq openssl" IMAGE_TAGS=jq-openssl
```

### In CI

A GitHub Actions step that runs a script from the checked-out repo:

```yaml
- name: Run checks
  run: >-
    docker run --rm -e BASHKIT_ENV=ci -v "${PWD}:/work"
    docker.io/steve51516/bashkit:latest ./ci/check.sh
```

### Building and publishing

The image is built from [`build/container/Containerfile`](build/container/Containerfile)
with podman, from the repo root. It needs the bash-logger submodule:

```bash
git submodule update --init vendor/bash-logger
make image-build    # build, tagged with `git describe`
make image-test     # run build/container/smoke-test.sh in it
make image-push     # push the tags (podman login docker.io first)
```

Set these on the command line, e.g. `make image-build image-test IMAGE_TAGS="v1.2.0 latest"`:

| Variable | Default | Effect |
| --- | --- | --- |
| `IMAGE_TAGS` | `git describe --tags --always --dirty` | Tags to build and push; the first is also the version label |
| `IMAGE_REPO` | `docker.io/steve51516/bashkit` | Where the tags point |
| `FEDORA_VERSION` | `latest` | The `registry.fedoraproject.org/fedora` tag the packages come from |
| `IMAGE_EXTRA_PACKAGES` | none | More Fedora packages for the image |
| `BASH_LOGGER_DIR` | `vendor/bash-logger` | The bash-logger checkout `logging.sh` comes from |

Publishing a GitHub release runs
[`.github/workflows/release-image.yml`](.github/workflows/release-image.yml),
which does the same three steps with the release's tag. It needs a
`DOCKERHUB_USERNAME` repository variable and a `DOCKERHUB_TOKEN` repository
secret (a Docker Hub access token with Read & Write scope). The bash-logger
version in the image is in its labels:

```bash
podman image inspect "${image}" \
  --format '{{index .Labels "io.github.s-fairchild.bash-logger.version"}}'
```

## Conventions

Code follows the [Google Shell Style Guide](https://google.github.io/styleguide/shellguide.html),
with bashkit-specific differences and additions documented in
[`docs/STYLEGUIDE.md`](docs/STYLEGUIDE.md) — read it before contributing.
In short:

- Functions are namespaced by directory: `core::*`, `virsh::*`, `podman::*`,
  `ignition::*`, `k3s::*`, `openssl::*`.
- Every sourced file can be sourced again without changing anything: there
  are no double-inclusion guards, and constants are only defined if they
  aren't already (`[[ -v X ]] || readonly X="..."`).
- Environment variables bashkit reads are named `BASHKIT_*`, and bashkit
  never sets them ([Environment variables](#environment-variables)). Private
  constants are `__BASHKIT_<MODULE>_*`.
- Argument validation goes through `core::require_operands N "$@" || return`
  followed by `local -r x="$1"`, not manual `${1?...}` checks.
- Function entry is logged as the first line of every function:
  `log_debug "Starting ${FUNCNAME[0]}($(IFS=' '; echo "$*"))"`.
- Anything that could contain secrets (podman `--secret` specs, tokens, file
  contents) is logged with `log_sensitive`, never `log_debug`/`log_info`.
- Thin `virsh`/`podman` wrappers just validate operands and exec the real
  command; `*_is_*` predicate functions parse `virsh ...-info` output and
  return via exit status for direct use in `if`/`&&`.
- A function-scoped temp file is cleaned up with `trap 'rm -f "$file"' RETURN`
  (not `EXIT`).
- Shell libraries (`local/lib/bashkit/**/*.sh`) are not executable; only
  `local/bin/*` wrapper executables are.

## Linting and tests

Lint with:

```bash
make lint
```

This runs `shellcheck` over every shell file using the checked-in
`.shellcheckrc`, which enables optional checks for parts of
`docs/STYLEGUIDE.md`. [lefthook](https://lefthook.dev/) runs the same check
on staged files before each commit once you run `lefthook install`. See
`.claude/skills/linting-code/SKILL.md` for details,
including linting from within a consuming repo and the `SC1091` findings to
expect standalone.

The tests are [bats](https://github.com/bats-core/bats-core) suites in
`test/`, with bats-core, bats-support, bats-assert, bats-file and bats-mock
vendored as submodules under `test/vendor/`. Check those out, and
`vendor/bash-logger`, first:

```bash
git submodule update --init
make test       # every suite; in parallel when GNU parallel is installed
make coverage   # the same under kcov; HTML report in coverage-report/
```

`test/lib/<dir>/<file>.bats` tests `local/lib/bashkit/<dir>/<file>.sh`, and
`test/bin/<name>.bats` tests `local/bin/<name>`. One file runs on its own,
from any directory:

```bash
test/vendor/bats-core/bin/bats test/lib/virsh/virsh-network.bats
```

Commands the code runs (podman, virsh, kubectl, kustomize, flatpak, git) are
mocked with bats-mock; jq, openssl, tar and the coreutils are real. Tests
marked `skip "known bug: ..."` describe the correct behavior of a known
defect, and fail if the skip is removed before the defect is fixed.
`test/test_helper.bash` explains how to write one.
