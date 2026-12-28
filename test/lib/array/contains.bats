#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/array/contains.sh.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
}

teardown() {
  common_teardown
}

@test "contains: found" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
array::contains b a b c && echo yes
CASE
  assert_success
  assert_output 'yes'
}

@test "contains: not found returns 1 and prints nothing" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
status=0
array::contains z a b c || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
  refute_stderr
}

@test "contains: an empty list holds nothing" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
status=0
array::contains z || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
}

@test "contains: an expanded array" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
names=("first item" second)
array::contains "first item" "${names[@]}" && printf 'yes '
array::contains first "${names[@]}" || echo no
CASE
  assert_success
  assert_output 'yes no'
}

@test "contains: glob characters compare literally" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
array::contains 'a*' abc || printf 'no '
array::contains 'a*' 'a*' && echo yes
CASE
  assert_success
  assert_output 'no yes'
}

@test "contains: an empty element can be looked for" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
array::contains '' a '' && printf 'yes '
array::contains '' a b || echo no
CASE
  assert_success
  assert_output 'yes no'
}

@test "contains: leaves the caller's variables alone" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
e=keep
item=keep
element=keep
array::contains z a b || true
echo "e=${e} item=${item} element=${element}"
CASE
  assert_success
  assert_output 'e=keep item=keep element=keep'
}

@test "contains: a missing element returns 2 and is reported" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import array/contains
status=0
array::contains || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=2'
  assert_stderr_line --regexp \
    '^array::contains\(\) - Exception: element=[$]1 is required\.$'
}
