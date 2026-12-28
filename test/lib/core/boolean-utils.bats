#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/core/boolean-utils.sh.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  # boolean-utils.sh imports only os/exceptions.sh, and bashkit_run starts
  # the logger.
  bashkit_imports os/logger core/boolean-utils
}

teardown() {
  common_teardown
}

@test "bool_is_valid: every spelling, in any case, and nothing else" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/boolean-utils
results=()
for value in true FALSE Yes no ON off 1 0 '' maybe 01 ' 1' 2 -1 truee; do
  if core::bool_is_valid "${value}"; then
    results+=("[${value}]=yes")
  else
    results+=("[${value}]=no")
  fi
done
echo "${results[*]}"
CASE
  assert_success
  assert_output '[true]=yes [FALSE]=yes [Yes]=yes [no]=yes [ON]=yes [off]=yes [1]=yes [0]=yes []=no [maybe]=no [01]=no [ 1]=no [2]=no [-1]=no [truee]=no'
  refute_stderr
}

@test "bool_is_valid: with no operand is false" {
  bashkit_run core::bool_is_valid
  assert_failure 1
  refute_stderr
}

@test "bool_is_true: true, yes, on and 1 are true, in any case" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/boolean-utils
for value in true TRUE Yes on ON 1; do
  core::bool_is_true "${value}"
done
echo "all true"
CASE
  assert_success
  assert_output 'all true'
  refute_stderr
}

@test "bool_is_true: false, no, off and 0 return 1 and print nothing" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/boolean-utils
statuses=()
for value in false NO Off 0; do
  status=0
  core::bool_is_true "${value}" || status=$?
  statuses+=("${status}")
done
echo "${statuses[*]}"
CASE
  assert_success
  assert_output '1 1 1 1'
  refute_stderr
}

@test "bool_is_true: anything else returns 5 and is reported" {
  bashkit_run core::bool_is_true maybe
  assert_failure 5
  assert_stderr_line \
    "[ERROR] core::bool_is_true() - Exception: 'maybe' is not a boolean. Expected true/false, yes/no, on/off, or 1/0."
  assert_stderr_line --partial 'Stack trace (most recent call first):'
}

# os::logger_init uses it before bash-logger is loaded.
@test "bool_is_true: reports an invalid value before the logger is loaded" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/boolean-utils
status=0
core::bool_is_true '' || status=$?
echo "status=${status} init_logger=$(declare -F init_logger || echo undefined)"
CASE
  assert_success
  assert_output 'status=5 init_logger=undefined'
  assert_stderr_line \
    "core::bool_is_true() - Exception: '' is not a boolean. Expected true/false, yes/no, on/off, or 1/0."
  assert_stderr_line --partial 'Stack trace (most recent call first):'
}

@test "constants: the spellings and the invalid status" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/boolean-utils
echo "${__BASHKIT_CORE_BOOLEAN_TRUE} ${__BASHKIT_CORE_BOOLEAN_FALSE}" \
  "${__BASHKIT_CORE_BOOLEAN_YES} ${__BASHKIT_CORE_BOOLEAN_NO}" \
  "${__BASHKIT_CORE_BOOLEAN_ON} ${__BASHKIT_CORE_BOOLEAN_OFF}" \
  "${__BASHKIT_CORE_BOOLEAN_TRUE_INT} ${__BASHKIT_CORE_BOOLEAN_FALSE_INT}" \
  "${__BASHKIT_CORE_BOOLEAN_INVALID_STATUS}"
CASE
  assert_success
  assert_output 'true false yes no on off 1 0 5'
}
