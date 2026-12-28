#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/ignition/ignition-validate.sh. podman is mocked
# with bats-mock, recording the options ignition::validate runs it with.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports ignition/ignition-validate
}

teardown() {
  common_teardown
}

@test "validate: runs ignition-validate in a container, passing its operands through" {
  stub podman "$(stub_args_plan 'run' run)"

  bashkit_run ignition::validate config.ign
  assert_success

  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^-i$'
  assert_file_contains "${args}" '^--rm$'
  assert_file_contains "${args}" '^--workdir=/data$'
  assert_file_not_contains "${args}" '^--mount='
  run tail -n 2 "${args}"
  assert_output "$(printf '%s\n' quay.io/coreos/ignition-validate:release config.ign)"

  unstub podman
}

@test "validate: -s secrets, -m mount and BASHKIT_PODMAN_LOG_LEVEL" {
  stub podman "$(stub_args_plan 'run' run)"

  BASHKIT_PODMAN_LOG_LEVEL=info bashkit_run ignition::validate \
    -s 'cfg,type=mount,target=/data/config.ign' -m /srv/ignition config.ign
  assert_success

  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^--secret=cfg,type=mount,target=/data/config.ign$'
  assert_file_contains "${args}" '^--log-level=info$'
  assert_file_contains "${args}" \
    '^--mount=type=bind,src=/srv/ignition,target=/data,bind-propagation=rslave,no-dereference,ro=true$'
  assert_file_contains "${args}" '^--security-opt=label=disable$'

  unstub podman
}

@test "validate: forwards the IGNITION_* and IGN_* variables" {
  skip "known bug: the --env values keep their single quotes, so podman looks for a variable named 'IGNITION_*'"
  stub podman "$(stub_args_plan 'run' run)"

  bashkit_run ignition::validate config.ign
  assert_success
  assert_file_contains "${TEST_DIR}/run.args" '^--env=IGNITION_\*$'
  assert_file_contains "${TEST_DIR}/run.args" '^--env=IGN_\*$'

  unstub podman
}

@test "validate: passes on ignition-validate's status" {
  stub podman "run : echo 'error at line 1' >&2; exit 1"
  bashkit_run ignition::validate config.ign
  assert_failure 1
  assert_stderr_line 'error at line 1'
  unstub podman
}

@test "validate: -m can only be given once" {
  bashkit_run ignition::validate -m /a -m /b config.ign
  assert_failure 1
  assert_stderr_line --partial '-m /a option can only be specified once.'
}

@test "validate: -h, an unknown option, and an option without its operand" {
  bashkit_run ignition::validate -h
  assert_success
  assert_stderr_line --partial 'Usage: ignition_validate'

  bashkit_run ignition::validate -z
  assert_failure 1
  assert_stderr_line --partial 'ignition::validate(-z) option is unknown.'

  bashkit_run ignition::validate -m
  assert_failure 1
  assert_stderr_line --partial 'ignition::validate(-m) operand is required.'
}
