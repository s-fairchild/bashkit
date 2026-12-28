#!/usr/bin/env bats
#
# Tests for local/bin/coreos-installer, run as a script and sourced as a
# library. podman is mocked with bats-mock.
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

@test "coreos-installer: runs coreos-installer in a container, passing its operands through" {
  stub podman "$(stub_args_plan 'run' run)"

  bin_run coreos-installer -- iso customize --dest-ignition config.ign out.iso
  assert_success

  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^-i$'
  assert_file_contains "${args}" '^--rm$'
  assert_file_contains "${args}" '^--security-opt=label=disable$'
  assert_file_contains "${args}" "^--volume=${TEST_DIR}/case\.[^/]*/cwd:/data$"
  assert_file_contains "${args}" '^--workdir=/data$'
  assert_file_not_contains "${args}" '^--secret='
  assert_file_not_contains "${args}" '^--mount='
  run tail -n 6 "${args}"
  assert_output "$(printf '%s\n' quay.io/coreos/coreos-installer:release \
    iso customize --dest-ignition config.ign out.iso)"

  unstub podman
}

@test "coreos-installer: -s secrets, -m mounts and BASHKIT_PODMAN_LOG_LEVEL" {
  stub podman "$(stub_args_plan 'run' run)"

  BASHKIT_PODMAN_LOG_LEVEL=info bin_run coreos-installer \
    -s 'key,type=mount,target=/data/key' -s 'cert,type=mount,target=/data/cert' \
    -m 'type=bind,src=/dev/sdz,target=/dev/sdz' -- install /dev/sdz
  assert_success

  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^--secret=key,type=mount,target=/data/key$'
  assert_file_contains "${args}" '^--secret=cert,type=mount,target=/data/cert$'
  assert_file_contains "${args}" '^--mount=type=bind,src=/dev/sdz,target=/dev/sdz$'
  assert_file_contains "${args}" '^--log-level=info$'

  unstub podman
}

@test "coreos-installer: passes on coreos-installer's status" {
  stub podman "run : exit 2"
  bin_run coreos-installer -- install /dev/sdz
  assert_failure 2
  unstub podman
}

@test "coreos-installer: -h prints the usage" {
  bin_run coreos-installer -h
  assert_success
  assert_output ''
  assert_stderr_line --partial 'Usage: coreos-installer'
}

@test "coreos-installer: an unknown option, and an option without its operand" {
  bin_run coreos-installer -z
  assert_failure 1
  assert_stderr_line --partial 'core::coreos-installer(-z) option is unknown'

  bin_run coreos-installer -s
  assert_failure 1
  assert_stderr_line --partial 'core::coreos-installer(-s) operand is required.'
}

# errexit is off for a call on the left of ||, so only the function's own
# returns keep podman from running.
@test "coreos-installer: sourced, a bad option returns before podman runs" {
  stub podman

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${REPO_ROOT}/local/bin/coreos-installer"
os::logger_init
statuses=()
for opt in -z -s; do
  status=0
  core::coreos-installer "${opt}" || status=$?
  statuses+=("${status}")
done
echo "${statuses[*]}"
CASE
  assert_success
  assert_output '1 1'
  assert_stderr_line --partial 'core::coreos-installer(-z) option is unknown.'
  assert_stderr_line --partial 'core::coreos-installer(-s) operand is required.'

  unstub podman
}

@test "coreos-installer: sourced, it defines core::coreos-installer and runs nothing" {
  stub podman

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${REPO_ROOT}/local/bin/coreos-installer"
declare -F core::coreos-installer
CASE
  assert_success
  assert_output 'core::coreos-installer'

  unstub podman
}
