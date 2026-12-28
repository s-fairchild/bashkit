#!/usr/bin/env bats
#
# Tests for local/bin/yq, run as a script and sourced as a library. podman is
# mocked with bats-mock.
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

@test "yq: runs yq in a container, with the working directory mounted" {
  stub podman "$(stub_args_plan 'run' run "echo 'v1'")"

  bin_run yq '.apiVersion' manifest.yaml
  assert_success
  assert_output 'v1'

  # bin_run's working directory is ${TEST_DIR}/case.XXXXXX/cwd.
  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^-i$'
  assert_file_contains "${args}" '^--rm$'
  assert_file_contains "${args}" '^--userns=keep-id$'
  assert_file_contains "${args}" '^--env=YQ_\*$'
  assert_file_contains "${args}" "^--volume=${TEST_DIR}/case\.[^/]*/cwd:/workdir:O$"
  assert_file_contains "${args}" '^--workdir=/workdir$'
  run tail -n 4 "${args}"
  assert_output "$(printf '%s\n' docker.io/mikefarah/yq:4.53.2 --exit-status=1 \
    .apiVersion manifest.yaml)"

  unstub podman
}

@test "yq: stdin reaches yq, and BASHKIT_PODMAN_LOG_LEVEL is passed on" {
  stub podman "$(stub_args_plan 'run' run "cat")"

  BASHKIT_PODMAN_LOG_LEVEL=debug bin_run -i 'kind: Pod' yq '.kind'
  assert_success
  assert_output 'kind: Pod'
  assert_file_contains "${TEST_DIR}/run.args" '^--log-level=debug$'

  unstub podman
}

@test "yq: passes on yq's status" {
  stub podman "run : exit 1"
  bin_run yq '.missing' manifest.yaml
  assert_failure 1
  unstub podman
}

@test "yq: sourced, it defines core::yq and runs nothing" {
  # An empty plan: unstub fails if podman ran at all.
  stub podman

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${REPO_ROOT}/local/bin/yq"
declare -F core::yq
CASE
  assert_success
  assert_output 'core::yq'
  # shellcheck disable=SC2119
  refute_stderr

  unstub podman
}

@test "yq: XTRACE=true traces the wrapper" {
  if [[ -n "${BASHKIT_TEST_KCOV_BASH_ENV:-}" ]]; then
    skip 'under kcov, xtrace goes to kcov, not to stderr'
  fi
  stub podman "run : :"

  XTRACE=true bin_run yq '.kind'
  assert_success
  assert_stderr_line --regexp '^\+\(yq:[0-9]+\): core::yq\(\): '

  unstub podman
}

@test "yq: an XTRACE that isn't a boolean is ignored" {
  stub podman "run : :"

  XTRACE=maybe bin_run yq '.kind'
  assert_success
  assert_stderr_line --partial --index 0 "[SENSITIVE] 'podman' 'run'"

  unstub podman
}
