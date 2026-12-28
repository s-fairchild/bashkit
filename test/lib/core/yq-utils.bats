#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/core/yq-utils.sh. core::yq_validate_output only
# checks a value it is given, so nothing here runs yq.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports core/yq-utils
}

teardown() {
  common_teardown
}

@test "yq_validate_output: a value passes" {
  bashkit_run core::yq_validate_output 'v1' '.apiVersion' 'manifest.yaml'
  assert_success
  assert_output ''
  refute_stderr
}

@test "yq_validate_output: an empty value fails and names the file and key" {
  bashkit_run core::yq_validate_output '' '.apiVersion' 'manifest.yaml'
  assert_failure 1
  assert_stderr_line --partial 'manifest.yaml - .apiVersion is empty string.'
}

@test "yq_validate_output: null fails and names the file and key" {
  bashkit_run core::yq_validate_output 'null' '.kind' 'manifest.yaml'
  assert_failure 1
  assert_stderr_line --partial 'manifest.yaml - has no .kind'
}

@test "yq_validate_output: without a file, the message says so" {
  bashkit_run core::yq_validate_output 'null' '.kind'
  assert_failure 1
  assert_stderr_line --partial '[No file provided] - has no .kind'
}

@test "yq_validate_output: the value and the key are required" {
  bashkit_run core::yq_validate_output 'v1'
  assert_failure 1
  # shellcheck disable=SC2016  # $2 is literal text in the message
  assert_stderr_line --partial '$2 operand is required.'
}
