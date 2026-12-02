#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/k3s/token-utils.sh, against the real openssl,
# tr and sha256sum.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

load '../../test_helper'

setup() {
  common_setup
  bashkit_imports core/contract-utils k3s/token-utils
}

teardown() {
  common_teardown
}

# path_without(command...)
#
# Builds ${TEST_DIR}/path, a directory with links to the commands a token
# generator and the logger need, leaving out <command>s, and prints it, for
# use as PATH.
#
# Globals:
#   TEST_DIR   Read; set by common_setup.
# Arguments:
#   $@   The commands to leave out, e.g. openssl.
# Outputs:
#   The directory on stdout.
# Returns:
#   Non-zero if a link can't be made.
path_without() {
  local -r dir="${TEST_DIR}/path"
  mkdir -p "${dir}" || return

  local command command_path
  for command in cat cut date dirname head openssl sha256sum tr; do
    if [[ " $* " == *" ${command} "* ]]; then
      continue
    fi
    command_path="$(command -v "${command}")" || return
    ln -sf "${command_path}" "${dir}/${command}" || return
  done
  printf '%s' "${dir}"
}

@test "token generators: each prints 64 lowercase hex characters" {
  local generator
  for generator in token_gen token_gen_openssl token_gen_tr token_gen_shasum; do
    bashkit_run "k3s::${generator}"
    assert_success
    assert_output --regexp '^[0-9a-f]{64}$'
  done
}

@test "token_gen: two tokens differ" {
  bashkit_run k3s::token_gen
  local -r first="${output}"
  bashkit_run k3s::token_gen
  assert_not_equal "${output}" "${first}"
}

# The PATH changes after the logger has started, which may need more than
# these commands.
@test "token_gen: falls back to tr without openssl" {
  local path
  path="$(path_without openssl)"
  case_run <<CASE
. "\${TEST_BOOTSTRAP}"
import k3s/token-utils
core::logger_init
PATH='${path}'
k3s::token_gen
CASE
  assert_success
  assert_output --regexp '^[0-9a-f]{64}$'
  assert_stderr_line '[WARN] Command openssl not found. Falling back to tr.'
}

@test "token_gen: falls back to sha256sum without openssl or tr" {
  local path
  path="$(path_without openssl tr)"
  case_run <<CASE
. "\${TEST_BOOTSTRAP}"
import core/contract-utils k3s/token-utils
core::logger_init
PATH='${path}'
k3s::token_gen
CASE
  assert_success
  assert_output --regexp '^[0-9a-f]{64}$'
  assert_stderr_line --partial 'command tr not found. Falling back to k3s::token_gen_shasum.'
}
