#!/usr/bin/env bats
# shellcheck shell=bash
#
# Tests for the rule that every library file and wrapper can be sourced any
# number of times, and that a second source changes nothing
# (docs/STYLEGUIDE.md §2.1).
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

# sourced_files_list()
#
# Prints every library file except the bootstrap, which keeps its guard on
# purpose (see os/bk-bootstrap.sh), and every wrapper, relative to
# ${REPO_ROOT}, one per line.
#
# Globals:
#   REPO_ROOT   Read.
# Arguments:
#   None.
# Outputs:
#   The paths on stdout, sorted.
# Returns:
#   find's status.
sourced_files_list() {
  (
    cd "${REPO_ROOT}" || exit
    find local/lib/bashkit -type f -name '*.sh' ! -name bk-bootstrap.sh
    find local/bin -type f
  ) | sort
}

######################
### Sourcing again ###
######################

@test "every file: a second source changes no variable or function" {
  local -a files
  mapfile -t files < <(sourced_files_list)

  case_run <<CASE
cd "\${REPO_ROOT}"
. "\${TEST_BOOTSTRAP}"
import array core ignition k3s kube openssl podman virsh

# The bootstrap's lookup caches and the shell's own counters change on every
# command, so they are left out.
snapshot() {
  { declare -p; declare -f; } 2>/dev/null \\
    | grep -vE '^declare (-[a-zA-Z-]+ )?(BASH_[A-Z_]*|FUNCNAME|PIPESTATUS|_|RANDOM|SECONDS|SRANDOM|EPOCH[A-Z]*|LINENO|__bk__resolved_path|__bk__dir_cache|file)='
}

# Compared as files: xtrace would print the snapshots, without quoting in a
# [[ ]] test, and kcov prints such lines as output under make coverage.
snapshot > "\${TEST_CASE_DIR}/before"
for file in ${files[*]}; do
  builtin source "\${file}"
done
snapshot > "\${TEST_CASE_DIR}/after"

if cmp -s "\${TEST_CASE_DIR}/before" "\${TEST_CASE_DIR}/after"; then
  echo "unchanged"
else
  diff "\${TEST_CASE_DIR}/before" "\${TEST_CASE_DIR}/after" >&2
fi
CASE
  assert_success
  assert_output 'unchanged'
}

#####################################
### Sourced before it is imported ###
#####################################

# sourced_then_imported(file)
#
# A file sourced with the builtin, before anything imports it, isn't recorded
# as imported, so the next import loads it a second time. Checks that this
# works for <file>.
#
# Globals:
#   None.
# Arguments:
#   $1   The file, relative to ${REPO_ROOT}.
# Outputs:
#   None; fails the test on error.
# Returns:
#   0 if the file loads again; non-zero otherwise.
sourced_then_imported() {
  local -r file="$1"

  case_run <<CASE
cd "\${REPO_ROOT}"
. "\${TEST_BOOTSTRAP}"
builtin source "${file}"
import array core ignition k3s kube openssl podman virsh
echo "loaded"
CASE
  assert_success
  assert_output 'loaded'
}

while IFS= read -r sourced_file; do
  bats_test_function \
    --description "sourced, then imported again: ${sourced_file}" \
    -- sourced_then_imported "${sourced_file}"
done < <(sourced_files_list)
