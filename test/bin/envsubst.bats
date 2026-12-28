#!/usr/bin/env bats
#
# Tests for local/bin/envsubst, run as a script and sourced as a library.
# podman is mocked with bats-mock.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../test_helper.bash
. /dev/null
load '../test_helper'

setup() {
  common_setup
}

teardown() {
  common_teardown
}

@test "envsubst: runs envsubst in a container, with stdin and operands passed through" {
  stub podman "$(stub_args_plan 'run' run 'cat')"

  # shellcheck disable=SC2016  # a template, and envsubst's own operand
  bin_run -i 'host: ${HOST}' envsubst '${HOST}'
  assert_success
  # shellcheck disable=SC2016  # the template, unexpanded
  assert_output 'host: ${HOST}'
  # shellcheck disable=SC2016  # envsubst's own operand
  assert_stub_args run run -i --rm '--env=ENVSUBST_*' \
    docker.io/steve51516/envsubst:latest '${HOST}'

  unstub podman
}

@test "envsubst: -s secrets as env secrets, -e variables, and BASHKIT_PODMAN_LOG_LEVEL" {
  stub podman "$(stub_args_plan 'run' run)"

  BASHKIT_PODMAN_LOG_LEVEL=warn bin_run envsubst -s db-password \
    -e 'HOST="r10.example.lan"' -e PORT=8443
  assert_success
  assert_stub_args run run -i --rm '--env=ENVSUBST_*' --log-level=warn \
    --secret=db-password,type=env \
    --env=HOST=r10.example.lan --env=PORT=8443 \
    docker.io/steve51516/envsubst:latest

  unstub podman
}

@test "envsubst: a -e name that isn't a variable name is refused" {
  bin_run envsubst -e '1BAD=value'
  assert_failure 1
  assert_stderr_line --partial 'Variable name identifier is invalid: 1BAD'
}

@test "envsubst: passes on envsubst's status" {
  stub podman "run : exit 3"
  bin_run envsubst
  assert_failure 3
  unstub podman
}

@test "envsubst: -h prints the usage" {
  bin_run envsubst -h
  assert_success
  assert_output ''
  assert_stderr_line --partial 'Usage: envsubst'
}

@test "envsubst: an unknown option, and an option without its operand" {
  bin_run envsubst -z
  assert_failure 1
  assert_stderr_line --partial 'core::envsubst(-z) option is unknown.'

  bin_run envsubst -e
  assert_failure 1
  assert_stderr_line --partial 'core::envsubst(-e) operand is required.'
}

# errexit is off for a call on the left of ||, so only the function's own
# returns keep podman from running.
@test "envsubst: sourced, a bad option or variable name returns before podman runs" {
  stub podman

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${REPO_ROOT}/local/bin/envsubst"
os::logger_init
statuses=()
for args in '-z' '-e' '-e 1BAD=x'; do
  status=0
  # shellcheck disable=SC2086  # split into options on purpose
  core::envsubst ${args} || status=$?
  statuses+=("${status}")
done
echo "${statuses[*]}"
CASE
  assert_success
  assert_output '1 1 1'
  assert_stderr_line --partial 'core::envsubst(-z) option is unknown.'
  assert_stderr_line --partial 'core::envsubst(-e) operand is required.'
  assert_stderr_line --partial 'Variable name identifier is invalid: 1BAD'

  unstub podman
}

@test "envsubst: sourced, it defines core::envsubst and runs nothing" {
  stub podman

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${REPO_ROOT}/local/bin/envsubst"
declare -F core::envsubst
CASE
  assert_success
  assert_output 'core::envsubst'

  unstub podman
}
