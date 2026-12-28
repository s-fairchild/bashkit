#!/usr/bin/env bats
#
# Tests for local/bin/bw, run as a script and sourced as a library. flatpak
# is mocked with bats-mock.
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

@test "bw: runs bw from the Bitwarden flatpak, passing its operands through" {
  stub flatpak "$(stub_args_plan 'run' run "echo unlocked")"

  bin_run bw status --raw
  assert_success
  assert_output 'unlocked'
  assert_stub_args run run --command=bw com.bitwarden.desktop status --raw

  unstub flatpak
}

@test "bw: passes on bw's status" {
  stub flatpak "run --command=bw com.bitwarden.desktop unlock : exit 1"
  bin_run bw unlock
  assert_failure 1
  unstub flatpak
}

@test "bw: sourced, it defines core::bw and runs nothing" {
  stub flatpak

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
. "${REPO_ROOT}/local/bin/bw"
declare -F core::bw
CASE
  assert_success
  assert_output 'core::bw'

  unstub flatpak
}
