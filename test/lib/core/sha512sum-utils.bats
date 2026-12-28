#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/core/sha512sum-utils.sh, against the real
# coreutils sha512sum.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports core/sha512sum-utils
}

teardown() {
  common_teardown
}

# sha512_of(data)
#
# Prints the sha512 digest of <data>, exactly as given, as hex.
#
# Globals:
#   None.
# Arguments:
#   $1   The data.
# Outputs:
#   The hex digest on stdout.
# Returns:
#   sha512sum's status.
sha512_of() {
  printf '%s' "$1" | sha512sum | cut -d ' ' -f 1
}

##########################
### core::sha512sum_gen ###
##########################

@test "sha512sum_gen_stdin: hashes stdin exactly as given" {
  bashkit_run -i 'some data' core::sha512sum_gen_stdin
  assert_success
  assert_output "$(sha512_of 'some data')  -"
  refute_stderr
}

# A here-string ends in a newline, and so does what is hashed.
@test "sha512sum_gen: hashes its operands, with a newline added" {
  bashkit_run core::sha512sum_gen some data
  assert_success
  assert_output "$(sha512_of $'some data\n')  -"
}

@test "sha512sum_gen: hashes stdin when there are no operands" {
  bashkit_run -i 'from stdin' core::sha512sum_gen
  assert_success
  assert_output "$(sha512_of $'from stdin\n')  -"
}

#############################
### core::sha512sum_check ###
#############################

@test "sha512sum_check: a file that matches its checksum" {
  printf 'payload' > "${TEST_DIR}/payload"
  local -r line="$(sha512_of 'payload')  ${TEST_DIR}/payload"

  bashkit_run core::sha512sum_check "${line}"
  assert_success
  assert_output "${TEST_DIR}/payload: OK"
}

@test "sha512sum_check: a checksum line on stdin" {
  printf 'payload' > "${TEST_DIR}/payload"
  local -r line="$(sha512_of 'payload')  ${TEST_DIR}/payload"

  bashkit_run -i "${line}" core::sha512sum_check
  assert_success
  assert_output "${TEST_DIR}/payload: OK"
}

@test "sha512sum_check: a file that doesn't match fails" {
  printf 'changed' > "${TEST_DIR}/payload"
  local -r line="$(sha512_of 'payload')  ${TEST_DIR}/payload"

  bashkit_run core::sha512sum_check "${line}"
  assert_failure 1
  assert_output "${TEST_DIR}/payload: FAILED"
}

# --strict: a line that isn't a checksum line is an error, not a warning.
@test "sha512sum_check: a line that isn't a checksum fails" {
  bashkit_run core::sha512sum_check 'not a checksum line'
  assert_failure
  assert_stderr --partial 'improperly formatted'
}

@test "sha512sum_check: nothing to check is an error" {
  bashkit_run core::sha512sum_check
  assert_failure 1
  assert_stderr_line --partial 'input cannot be empty string.'
}

##################################
### core::checksum_parse_hash ###
##################################

@test "checksum_parse_hash: the first field of a checksum line" {
  bashkit_run core::checksum_parse_hash 'abc123  -'
  assert_success
  assert_output 'abc123'
}

@test "checksum_parse_hash: from stdin" {
  bashkit_run -i 'abc123  some/file' core::checksum_parse_hash
  assert_success
  assert_output 'abc123'
}

@test "checksum_parse_hash: a line that starts with a space has no hash" {
  bashkit_run core::checksum_parse_hash ' abc123'
  assert_failure 1
  assert_stderr_line --partial 'failed to parse checksum value.'
}

@test "checksum_parse_hash: nothing to parse is an error" {
  bashkit_run core::checksum_parse_hash
  assert_failure 1
  assert_stderr_line --partial 'input cannot be empty string.'
}

#####################################################
### core::checksum_format_verification_hash_sha512 ###
#####################################################

@test "checksum_format_verification_hash_sha512: an Ignition verification hash" {
  bashkit_run core::checksum_format_verification_hash_sha512 'abc123  -'
  assert_success
  assert_output 'sha512-abc123'
}

# How ignition::merge_compile_entry uses it.
@test "checksum_format_verification_hash_sha512: piped from sha512sum_gen_stdin" {
  case_run 'merged config' <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/sha512sum-utils
os::logger_init
core::sha512sum_gen_stdin | core::checksum_format_verification_hash_sha512
CASE
  assert_success
  assert_output "sha512-$(sha512_of 'merged config')"
}

@test "checksum_format_verification_hash_sha512: nothing to format is an error" {
  bashkit_run core::checksum_format_verification_hash_sha512
  assert_failure 1
  assert_stderr_line --partial 'input cannot be empty string.'
}
