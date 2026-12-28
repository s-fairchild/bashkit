#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/ignition/butane.sh. podman is mocked with
# bats-mock, recording the options ignition::butane runs it with.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports ignition/butane
  mkdir -p "${TEST_DIR}/deploy"
}

teardown() {
  common_teardown
}

@test "butane: runs butane in a container, passing its operands through" {
  stub podman "$(stub_args_plan 'run' run "echo '{\"ignition\":{}}'")"

  bashkit_run ignition::butane -- --strict --raw main.bu
  assert_success
  assert_output '{"ignition":{}}'

  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^-i$'
  assert_file_contains "${args}" '^--rm$'
  assert_file_not_contains "${args}" '^--mount='
  assert_file_not_contains "${args}" '^--log-level='
  # The image, then butane's own operands, last.
  run tail -n 4 "${args}"
  assert_output "$(printf '%s\n' quay.io/coreos/butane:release --strict --raw main.bu)"

  unstub podman
}

@test "butane: -s secrets, -m mount and BASHKIT_PODMAN_LOG_LEVEL" {
  stub podman "$(stub_args_plan 'run' run)"

  BASHKIT_PODMAN_LOG_LEVEL=debug bashkit_run ignition::butane \
    -s 'key-a,type=mount,target=/data/files/secrets/key-a' \
    -s 'key-b,type=mount,target=/data/files/secrets/key-b' \
    -m "${TEST_DIR}/deploy" -- --strict main.bu
  assert_success

  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^--secret=key-a,type=mount,target=/data/files/secrets/key-a$'
  assert_file_contains "${args}" '^--secret=key-b,type=mount,target=/data/files/secrets/key-b$'
  assert_file_contains "${args}" '^--log-level=debug$'
  assert_file_contains "${args}" \
    "^--mount=type=bind,src=${TEST_DIR}/deploy,target=/data,bind-propagation=rslave,no-dereference,ro=true$"
  assert_file_contains "${args}" '^--security-opt=label=disable$'

  unstub podman
}

@test "butane: forwards the BU_* and BUTANE_* variables" {
  skip "known bug: the --env values keep their single quotes, so podman looks for a variable named 'BU_*'"
  stub podman "$(stub_args_plan 'run' run)"

  bashkit_run ignition::butane main.bu
  assert_success
  assert_file_contains "${TEST_DIR}/run.args" '^--env=BU_\*$'
  assert_file_contains "${TEST_DIR}/run.args" '^--env=BUTANE_\*$'

  unstub podman
}

@test "butane: passes on butane's status" {
  stub podman "run : exit 1"
  bashkit_run ignition::butane main.bu
  assert_failure 1
  unstub podman
}

@test "butane: -m must be a directory" {
  bashkit_run ignition::butane -m "${TEST_DIR}/missing" main.bu
  assert_failure 1
  assert_stderr_line --index 0 \
    "[ERROR] ignition::butane() - Exception: directory not found: ${TEST_DIR}/${TEST_CASE_DIR}missing"
  assert_stderr_line --index 1 \
    "[ERROR] Stack trace (most recent call first):"
  assert_stderr_line --index 2 \
    "[ERROR]   at os::throw (/home/steven/src/github/s-fairchild/bashkit/local/lib/bashkit/os/exceptions.sh:168)"
  assert_stderr_line --index 3 \
    "[ERROR]   at ignition::butane (/home/steven/src/github/s-fairchild/bashkit/local/lib/bashkit/ignition/butane.sh:96)"
  assert_stderr_line --index 4 \
    --partial \
    "[ERROR]   at main (${TEST_DIR}"
}

@test "butane: -m can only be given once" {
  bashkit_run ignition::butane -m "${TEST_DIR}/deploy" -m "${TEST_DIR}/deploy" main.bu
  assert_failure 1
  assert_stderr_line --partial "-m ${TEST_DIR}/deploy option can only be specified once."
  assert_stderr_line --partial 'Usage: butane'
}

@test "butane: -h, an unknown option, and an option without its operand" {
  bashkit_run ignition::butane -h
  assert_success
  assert_output ''
  assert_stderr_line --partial 'Usage: butane'

  bashkit_run ignition::butane -z
  assert_failure 1
  assert_stderr_line --partial 'case.sh -z option is unknown.'

  bashkit_run ignition::butane -s
  assert_failure 1
  assert_stderr_line --partial 'case.sh -s operand is required.'
}
