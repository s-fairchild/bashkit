# shellcheck shell=bash
#
# Shared bats setup for bashkit's test suite. Every .bats file loads it with a
# path relative to its own directory, so a suite runs from any working
# directory:
#
#   load '../../test_helper'   # in test/lib/<dir>/<file>.bats
#   load '../test_helper'      # in test/bin/<name>.bats and test/lib/<file>.bats
#
# Tests for local/lib/bashkit/<dir>/<file>.sh go in test/lib/<dir>/<file>.bats,
# and tests for local/bin/<name> in test/bin/<name>.bats. Tests that cover the
# whole library sit in test/lib/ itself. `make test` runs every .bats file
# under both directories; `make coverage` runs them under kcov.
#
# The code under test always runs in a bash process of its own, started by
# case_run, bashkit_run or bin_run, and never in the bats process. Each test
# gets the fresh shell a consumer's script would have, and the bootstrap's
# strict options and aliases stay out of bats. It is also the only way kcov
# can measure that code (see test/coverage.sh).

REPO_ROOT="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)"
# Physical paths: the bootstrap records imported files by their physical
# path, and tests compare against these.
TEST_LIB="${REPO_ROOT}/local/lib/bashkit"
TEST_BOOTSTRAP="${TEST_LIB}/os/bk-bootstrap.sh"
export REPO_ROOT TEST_LIB TEST_BOOTSTRAP

# shellcheck source=vendor/bats-support/load.bash
. /dev/null
# shellcheck source=vendor/bats-support/src/error.bash
. /dev/null
# shellcheck source=vendor/bats-support/src/lang.bash
. /dev/null
# shellcheck source=vendor/bats-support/src/output.bash
. /dev/null
load "${REPO_ROOT}/test/vendor/bats-support/load"
# shellcheck source=vendor/bats-assert/load.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_equal.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_failure.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_line.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_not_equal.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_output.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_regex.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/assert_success.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/refute.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/refute_line.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/refute_output.bash
. /dev/null
# shellcheck source=vendor/bats-assert/src/refute_regex.bash
. /dev/null
load "${REPO_ROOT}/test/vendor/bats-assert/load"
# shellcheck source=vendor/bats-file/load.bash
. /dev/null
# shellcheck source=vendor/bats-file/src/file.bash
. /dev/null
# shellcheck source=vendor/bats-file/src/temp.bash
. /dev/null
load "${REPO_ROOT}/test/vendor/bats-file/load"
# shellcheck source=vendor/bats-mock/stub.bash
. /dev/null
load "${REPO_ROOT}/test/vendor/bats-mock/stub"

# For `run --separate-stderr`.
bats_require_minimum_version 1.5.0

# What bashkit_run imports; see bashkit_imports.
BASHKIT_RUN_IMPORTS=()

# common_setup_file()
#
# Call from a .bats file's setup_file() when its tests share fixtures. Points
# TEST_WORK at bats' scratch directory for the file, which fixture_write
# writes under and bats removes when the file is done.
#
# Globals:
#   BATS_FILE_TMPDIR   Read.
#   TEST_WORK          Set and exported.
# Arguments:
#   None.
# Outputs:
#   None.
# Returns:
#   Non-zero if the directory can't be resolved.
common_setup_file() {
  TEST_WORK="$(cd "${BATS_FILE_TMPDIR}" && pwd -P)" || return
  export TEST_WORK
}

# fixture_write(path)
#
# Writes stdin to <path> under ${TEST_WORK}, creating the directories on the
# way. Fixtures are shared by every test in the file, and the tests in a file
# run in parallel, so a test must not change one.
#
# Globals:
#   TEST_WORK   Read; set by common_setup_file.
# Arguments:
#   $1   The file's path, relative to ${TEST_WORK}.
# Outputs:
#   None.
# Returns:
#   The status of `mkdir` or `cat`.
fixture_write() {
  local -r path="${TEST_WORK}/$1"

  mkdir -p "${path%/*}" || return
  cat > "${path}"
}

# require_bash_logger()
#
# Skips the test unless this repo's own bash-logger submodule is checked out
# (`git submodule update --init`), for a test that needs that copy in
# particular.
#
# Globals:
#   REPO_ROOT   Read.
# Arguments:
#   None.
# Outputs:
#   None.
# Returns:
#   0 if vendor/bash-logger is checked out; otherwise bats' skip ends the
#   test.
require_bash_logger() {
  if [[ ! -f "${REPO_ROOT}/vendor/bash-logger/logging.sh" ]]; then
    skip 'vendor/bash-logger is not checked out'
  fi
}

# common_setup()
#
# Call from every .bats file's setup(). Creates TEST_DIR, a fresh scratch
# directory for the test, and fixes the environment the code under test sees,
# so that a developer's own settings can't change a result.
#
# BASHKIT_ENV is pinned to test: the prod config logs to the journal, and
# journald broadcasts the emergency level log_fatal uses to every terminal.
# No log file is chosen, so bash-logger writes only to stderr, where the tests
# check it, and doesn't announce a log file there when it starts. A test that
# is about log files sets the variables itself.
#
# bats-mock's stub.bash keeps its plans in BATS_TMPDIR, one directory shared
# by every test in the run. Tests that stub the same command, one after the
# other or in parallel under --jobs, would then corrupt each other's
# call-index-based matching. This re-points it at BATS_TEST_TMPDIR, which is
# unique to each test, and puts the stubs' new directory first on PATH.
#
# Globals:
#   BATS_TEST_TMPDIR      Read.
#   TEST_DIR              Set and exported.
#   BATS_MOCK_TMPDIR, BATS_MOCK_BINDIR, PATH, BASHKIT_ENV
#                         Set.
#   BASH_ENV, CDPATH, BASHKIT_LOG_FILE, BASHKIT_LOG_DIR, BASHKIT_LOG_CONFIG,
#   BASHKIT_LOG_CONFIG_DIR, BASHKIT_VERBOSE, BASHKIT_QUIET, BASHKIT_LEVEL,
#   XTRACE, BASHKIT_PODMAN_LOG_LEVEL
#                         Unset.
# Arguments:
#   None.
# Outputs:
#   None.
# Returns:
#   Non-zero if the scratch directory can't be created.
common_setup() {
  TEST_DIR="$(mktemp -d "${BATS_TEST_TMPDIR}/bashkit-test.XXXXXX")" || return
  TEST_DIR="$(cd "${TEST_DIR}" && pwd -P)" || return
  export TEST_DIR

  BATS_MOCK_TMPDIR="${BATS_TEST_TMPDIR}"
  BATS_MOCK_BINDIR="${BATS_MOCK_TMPDIR}/bin"
  PATH="${BATS_MOCK_BINDIR}:${PATH}"

  unset -v BASH_ENV CDPATH BASHKIT_LOG_FILE BASHKIT_LOG_DIR \
    BASHKIT_LOG_CONFIG BASHKIT_LOG_CONFIG_DIR BASHKIT_VERBOSE BASHKIT_QUIET \
    BASHKIT_LEVEL XTRACE BASHKIT_PODMAN_LOG_LEVEL
  export BASHKIT_ENV="test"
}

# common_teardown()
#
# Call from every .bats file's teardown(). Removes the scratch directory
# common_setup created.
#
# Globals:
#   TEST_DIR   Read; set by common_setup.
# Arguments:
#   None.
# Outputs:
#   None.
# Returns:
#   Always 0.
common_teardown() {
  if [[ -n "${TEST_DIR:-}" ]]; then
    rm -rf -- "${TEST_DIR}"
  fi
  return 0
}

# case_run([stdin])
#
# Runs a bash script, read from this function's stdin, the way
# `run --separate-stderr` runs a command: its exit status, stdout and stderr
# end up in ${status}, ${output} and ${stderr}. The script runs in a bash
# process of its own, in an empty working directory, with <stdin> as its
# input. It sits beside that directory, not in it, so that "beside the
# calling script" and "in the working directory" are different places.
#
# The script can read TEST_CASE_DIR, the directory that holds it and its
# working directory, and the variables the helper exports (REPO_ROOT,
# TEST_LIB, TEST_BOOTSTRAP, TEST_DIR, and TEST_WORK where the file has
# fixtures).
#
# Globals:
#   TEST_DIR                      Read; set by common_setup.
#   status, output, lines, stderr, stderr_lines
#                                 Set, by bats' run.
# Arguments:
#   $1   Optional. What the script reads on stdin. Defaults to nothing.
# Outputs:
#   None; see bats' run.
# Returns:
#   0 once the script has run, whatever its own status; non-zero if it can't
#   be written.
case_run() {
  local -r input="${1:-}"

  local dir
  dir="$(mktemp -d "${TEST_DIR}/case.XXXXXX")" || return
  readonly dir
  mkdir -p "${dir}/cwd" || return
  cat > "${dir}/case.sh" || return
  printf '%s' "${input}" > "${dir}/stdin" || return

  run --separate-stderr _case_exec "${dir}" bash "${dir}/case.sh"
}

# _case_exec(dir command [arg...])
#
# What case_run and bin_run hand to bats' run: runs <command> in <dir>/cwd,
# with <dir>/stdin as its input. Under `make coverage`, it is started with
# kcov's BASH_ENV, which turns kcov's tracing on in it (see
# test/coverage.sh). The 60-second limit stops a case that waits for input
# that never comes, such as ImageMagick's import(1) run in place of bashkit's.
#
# Globals:
#   BASHKIT_TEST_KCOV_BASH_ENV   Read; set by test/coverage.sh.
#   TEST_CASE_DIR                Set and exported, for the command.
# Arguments:
#   $1   The case's directory.
#   $@   The command, from $2 on.
# Outputs:
#   Whatever <command> writes.
# Returns:
#   <command>'s exit status; 124 if it ran out of time.
_case_exec() {
  local -r dir="$1"
  shift

  cd "${dir}/cwd" || return
  export TEST_CASE_DIR="${dir}"
  BASH_ENV="${BASHKIT_TEST_KCOV_BASH_ENV:-}" timeout 60 "$@" < "${dir}/stdin"
}

# bashkit_imports(name...)
#
# Sets what bashkit_run imports before it runs a command. Call it from the
# file's setup(), after common_setup.
#
# Globals:
#   BASHKIT_RUN_IMPORTS   Set.
# Arguments:
#   $@   Names for `import`, e.g. core/contract-utils virsh/virsh-domain.
# Outputs:
#   None.
# Returns:
#   Always 0.
bashkit_imports() {
  BASHKIT_RUN_IMPORTS=("$@")
}

# bashkit_run([-i stdin] command [arg...])
#
# Runs <command> with case_run, in a script that first sources the bootstrap,
# imports what the file's setup() gave bashkit_imports, and starts the
# logger.
#
#   setup() {
#     common_setup
#     bashkit_imports virsh/virsh-domain
#   }
#
#   @test "virsh::domain_start starts the domain" {
#     stub virsh "start vm1 : echo started"
#     bashkit_run virsh::domain_start vm1
#     assert_success
#     assert_output "started"
#     unstub virsh
#   }
#
# Each operand is quoted with printf %q, so the command sees them as given.
# A test that needs more than one command, or a variable or function of its
# own, writes the script itself with case_run.
#
# Globals:
#   BASHKIT_RUN_IMPORTS   Read; set by bashkit_imports.
# Arguments:
#   -i stdin   Optional. What the command reads on stdin.
#   $@         The command and its operands.
# Outputs:
#   None; see case_run.
# Returns:
#   See case_run.
bashkit_run() {
  local input=""
  local opt OPTIND=1
  while getopts ':i:' opt; do
    case "${opt}" in
      i) input="${OPTARG}" ;;
      *) fail "bashkit_run: -${OPTARG} is not an option" || return ;;
    esac
  done
  shift $((OPTIND - 1))
  readonly input

  if (( ${#BASHKIT_RUN_IMPORTS[@]} == 0 )); then
    fail 'bashkit_run: call bashkit_imports from setup() first' || return
  fi

  local imports command
  printf -v imports '%q ' "${BASHKIT_RUN_IMPORTS[@]}"
  printf -v command '%q ' "$@"
  readonly imports command

  case_run "${input}" <<CASE
. "\${TEST_BOOTSTRAP}"
import ${imports}
os::logger_init
${command}
CASE
}

# bin_run([-i stdin] name [arg...])
#
# Runs local/bin/<name> as a script, the way a user would, with case_run's
# empty working directory and environment. The wrappers mount ${PWD} into
# their containers, so a test can expect "${TEST_CASE_DIR}/cwd" in the
# podman options.
#
# Globals:
#   REPO_ROOT   Read.
#   TEST_DIR    Read; set by common_setup.
# Arguments:
#   -i stdin   Optional. What the wrapper reads on stdin.
#   $1         The wrapper's name, e.g. yq.
#   $@         Its operands, from $2 on.
# Outputs:
#   None; see bats' run.
# Returns:
#   0 once the wrapper has run; non-zero if its directory can't be created.
bin_run() {
  local input=""
  local opt OPTIND=1
  while getopts ':i:' opt; do
    case "${opt}" in
      i) input="${OPTARG}" ;;
      *) fail "bin_run: -${OPTARG} is not an option" || return ;;
    esac
  done
  shift $((OPTIND - 1))
  readonly input
  local -r name="$1"
  shift

  local dir
  dir="$(mktemp -d "${TEST_DIR}/case.XXXXXX")" || return
  readonly dir
  mkdir -p "${dir}/cwd" || return
  printf '%s' "${input}" > "${dir}/stdin" || return

  run --separate-stderr _case_exec "${dir}" "${REPO_ROOT}/local/bin/${name}" "$@"
}

# stub_args_plan(patterns name [command])
#
# Prints a bats-mock plan line for one call whose leading arguments match
# <patterns>. The call writes every argument it was given, one per line, to
# ${TEST_DIR}/<name>.args, then runs <command>. bats-mock only matches as many
# arguments as a plan line has patterns, so this is how a test checks the
# rest, e.g. with assert_file_contains:
#
#   stub podman "$(stub_args_plan 'run' run 'echo ok')"
#   ...
#   assert_file_contains "${TEST_DIR}/run.args" '^--rm$'
#
# Globals:
#   TEST_DIR   Read; set by common_setup.
# Arguments:
#   $1   The plan line's argument patterns, e.g. 'secret create'.
#   $2   The file name to record under ${TEST_DIR}.
#   $3   Optional. The command the call runs afterwards. Defaults to `:`.
# Outputs:
#   The plan line on stdout.
# Returns:
#   Always 0.
stub_args_plan() {
  local -r patterns="$1"
  local -r name="$2"
  local -r command="${3:-:}"

  printf '%s : %s' "${patterns}" \
    "printf '%s\n' \"\$@\" > '${TEST_DIR}/${name}.args'; ${command}"
}

# assert_stub_args(name [arg...])
#
# Fails unless ${TEST_DIR}/<name>.args, written by a stub_args_plan plan,
# holds exactly <arg>s, one per line. It reads the file itself rather than
# with bats' run, which would replace ${output} and ${stderr}.
#
# Globals:
#   TEST_DIR   Read; set by common_setup.
# Arguments:
#   $1   The name given to stub_args_plan.
#   $@   The arguments the stub must have been called with, from $2 on.
# Outputs:
#   Both lists, on failure.
# Returns:
#   0 if they are the same; 1 otherwise.
assert_stub_args() {
  local -r name="$1"
  shift

  local expected actual
  expected="$(printf '%s\n' "$@")"
  actual="$(cat "${TEST_DIR}/${name}.args")" || return
  assert_equal "${actual}" "${expected}"
}

# assert_stderr_lines_match(regex)
#
# Fails unless every line of ${stderr} matches the extended regular
# expression <regex>. No stderr at all passes.
#
# Globals:
#   stderr, stderr_lines   Read; set by `run --separate-stderr`.
# Arguments:
#   $1   The regular expression.
# Outputs:
#   The first line that doesn't match, and all of stderr, on failure.
# Returns:
#   0 if every line matches; 1 otherwise.
assert_stderr_lines_match() {
  local -r regex="$1"

  local line
  for line in "${stderr_lines[@]}"; do
    if ! [[ "${line}" =~ ${regex} ]]; then
      # The pipeline only builds the failure message.
      # shellcheck disable=SC2312
      batslib_print_kv_single_or_multi 8 \
        'regexp' "${regex}" \
        'line' "${line}" \
        'stderr' "${stderr}" \
        | batslib_decorate 'stderr has a line that does not match' \
        | fail
      return
    fi
  done
  return 0
}
