#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/virsh/virsh-pool.sh. virsh is mocked with
# bats-mock.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports virsh/virsh-pool
}

teardown() {
  common_teardown
}

# passes_through(function subcommand operand)
#
# Checks that <function> <operand> runs `virsh <subcommand> <operand>`, prints
# what virsh prints, and returns virsh's status; and that the operand is
# required.
#
# Globals:
#   None.
# Arguments:
#   $1   The wrapper, e.g. virsh::pool_start.
#   $2   The virsh subcommand it runs, e.g. pool-start.
#   $3   The operand to pass.
# Outputs:
#   None; fails the test on error.
# Returns:
#   0 if every check passes.
passes_through() {
  local -r function="$1"
  local -r subcommand="$2"
  local -r operand="$3"

  stub virsh \
    "${subcommand} ${operand} : echo 'virsh ${subcommand} ran'" \
    "${subcommand} ${operand} : exit 3"

  bashkit_run "${function}" "${operand}"
  assert_success
  assert_output "virsh ${subcommand} ran"

  bashkit_run "${function}" "${operand}"
  assert_failure 3

  bashkit_run "${function}"
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'

  unstub virsh
}

while read -r wrapper subcommand operand; do
  bats_test_function \
    --description "${wrapper#virsh::}: runs virsh ${subcommand}" \
    -- passes_through "${wrapper}" "${subcommand}" "${operand}"
done <<'WRAPPERS'
virsh::pool_define pool-define pool.xml
virsh::pool_start pool-start images
virsh::pool_autostart pool-autostart images
WRAPPERS

@test "pool_build: a dir pool is built with no flags" {
  stub virsh \
    "pool-dumpxml images : echo \"<pool type='dir'>\"" \
    "$(stub_args_plan 'pool-build' build)"

  bashkit_run virsh::pool_build images
  assert_success
  assert_stub_args build pool-build images

  unstub virsh
}

@test "pool_build: fs, disk and logical pools are built with --no-overwrite" {
  local type
  for type in fs disk logical; do
    stub virsh \
      "pool-dumpxml images : echo \"<pool type='${type}'>\"" \
      "$(stub_args_plan 'pool-build' "build-${type}")"

    bashkit_run virsh::pool_build images
    assert_success
    assert_stub_args "build-${type}" pool-build images --no-overwrite

    unstub virsh
  done
}

@test "pool_build: a failed pool-dumpxml is reported to a caller that checks" {
  stub virsh "pool-dumpxml images : exit 1"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import virsh/virsh-pool
os::logger_init
virsh::pool_build images || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --partial 'PIPESTATUS[0] exited 1'

  unstub virsh
}

@test "pool_is_defined: answers from virsh pool-uuid, and prints nothing" {
  stub virsh \
    "pool-uuid images : echo 3f1c6e8e-0000-4000-8000-000000000000" \
    "pool-uuid other : exit 1"

  bashkit_run virsh::pool_is_defined images
  assert_success
  assert_output ''

  bashkit_run virsh::pool_is_defined other
  assert_failure 1
  assert_output ''

  unstub virsh
}

@test "pool_is_active: true only when the state is running" {
  stub virsh \
    "pool-info images : printf '%s\n' 'Name:           images' 'State:          running'" \
    "pool-info images : printf '%s\n' 'Name:           images' 'State:          inactive'"

  bashkit_run virsh::pool_is_active images
  assert_success
  assert_output ''

  bashkit_run virsh::pool_is_active images
  assert_failure 1
  assert_output ''

  unstub virsh
}

@test "vol_create: runs virsh vol-create in the pool" {
  stub virsh "vol-create images vol.xml : echo created"
  bashkit_run virsh::vol_create images vol.xml
  assert_success
  assert_output 'created'
  unstub virsh
}

@test "vol_create: the pool and the XML file are required" {
  bashkit_run virsh::vol_create images
  assert_failure 1
  # shellcheck disable=SC2016  # $2 is literal text in the message
  assert_stderr_line --partial '$2 operand is required.'
}

@test "vol_is_present: answers from virsh vol-info, and prints nothing" {
  stub virsh \
    "vol-info --pool images disk.qcow2 : echo 'Name: disk.qcow2'" \
    "vol-info --pool images other.qcow2 : exit 1"

  bashkit_run virsh::vol_is_present images disk.qcow2
  assert_success
  assert_output ''

  bashkit_run virsh::vol_is_present images other.qcow2
  assert_failure 1
  assert_output ''

  unstub virsh
}
