#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/os/exceptions.sh: os::throw,
# os::print_stack_trace, and os::_logger_entry_resolve, which picks the
# command they write with. os/bk-bootstrap.sh sources this file itself, so a
# case needs only the bootstrap unless it is about importing the file or
# about bash-logger.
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

#################
### os::throw ###
#################

@test "throw: names its caller and prints the call stack" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
outer() { inner; }
inner() { os::throw "something broke" "badly"; }
outer 2> err
echo "status=$?"
sed -n 1,2p err
sed -n 's/^  at \([^ ]*\) .*/\1/p' err | xargs
CASE
  assert_success
  assert_output "$(printf '%s\n' 'status=1' \
    'inner() - Exception: something broke badly' \
    'Stack trace (most recent call first):' \
    'os::throw inner outer main')"
}

@test "throw: the frames name the file and line of each call" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
fails() { os::throw "x"; }
fails 2> err
grep -qE "^  at fails \(${BASH_SOURCE[0]}:[0-9]+\)$" err && echo yes
CASE
  assert_success
  assert_output 'yes'
}

@test "throw: r sets the status, and can never make it 0" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
exec 2> /dev/null
statuses=()
r=2 os::throw x; statuses+=("$?")
r=255 os::throw x; statuses+=("$?")
r=256 os::throw x; statuses+=("$?")
r=0 os::throw x; statuses+=("$?")
r=abc os::throw x; statuses+=("$?")
r='1; echo injected' os::throw x; statuses+=("$?")
os::throw x; statuses+=("$?")
# a variable of the calling script that happens to be named r
r=0
os::throw x; statuses+=("$?")
echo "${statuses[*]}"
CASE
  assert_success
  assert_output '2 255 1 1 1 1 1 1'
}

@test "throw: writes through log_error once a logger is loaded" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
set +e
log_error() { echo "LOGGED: $1" 1>&2; }
# pipefail is on, and os::throw returns 1
os::throw "via the logger" 2>&1 | sed -n 1p || true
CASE
  assert_success
  assert_output 'LOGGED: main() - Exception: via the logger'
}

# kcov's PS4 expands ${BASH_SOURCE}, which is empty at the top level of
# `bash -c`, and the bootstrap's nounset turns that into an error. The empty
# BASH_ENV keeps kcov out of this one shell under `make coverage`.
@test "throw: at the top level of bash -c, where it has no caller" {
  case_run <<'CASE'
BASH_ENV='' bash -c '. "${TEST_BOOTSTRAP}"; os::throw "no caller" 2>&1 | sed -n 1p || true'
CASE
  assert_success
  assert_output 'main() - Exception: no caller'
}

@test "throw: with bash-logger loaded, writes at ERROR level" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
os::logger_init
checked() { os::throw "input" "was bad" || return; }
status=0
checked || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line '[ERROR] checked() - Exception: input was bad'
  assert_stderr_line --partial 'Stack trace (most recent call first):'
  assert_stderr_line --regexp 'at checked \(.*/case\.sh:[0-9]+\)$'
}

@test "throw: with no message, only the caller is named" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
os::logger_init
checked() { os::throw || return; }
checked || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line '[ERROR] checked() - Exception: '
}

@test "throw: import os/exceptions loads it again without changing it" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
# Compared as files: xtrace prints a [[ ]] test's operands without quoting,
# and kcov prints every line of them but the first as output.
declare -f os::throw os::print_stack_trace > "${TEST_CASE_DIR}/before"
import os/exceptions
declare -f os::throw os::print_stack_trace > "${TEST_CASE_DIR}/after"
cmp -s "${TEST_CASE_DIR}/before" "${TEST_CASE_DIR}/after" && echo "unchanged"
echo "${__bk_imported_files[*]##*/}"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'unchanged' 'exceptions.sh')"
}

#############################
### os::print_stack_trace ###
#############################

@test "stack trace: without a message, and returns 0" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
show() { os::print_stack_trace; }
show 2> err
echo "status=$? first=$(sed -n 1p err) frames=$(grep -c '^  at ' err)"
CASE
  assert_success
  assert_output 'status=0 first=Stack trace (most recent call first): frames=2'
}

@test "stack trace: never writes to stdout, with or without bash-logger" {
  require_bash_logger
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
show() { os::print_stack_trace "a message"; }
before="$(show 2> /dev/null)"
os::logger_init
after="$(show 2> /dev/null)"
echo "before=[${before}] after=[${after}]"
show 2>&1 >/dev/null | sed -n 1p
CASE
  assert_success
  assert_output "$(printf '%s\n' 'before=[] after=[]' '[ERROR] a message')"
}

#################################
### os::_logger_entry_resolve ###
#################################

@test "logger entry: log_<level> once bash-logger defines it, the fallbacks before" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
before="$(os::_logger_entry_resolve error) $(os::_logger_entry_resolve sensitive)"
before+=" $(os::_logger_entry_resolve)"
log_error() { :; }
log_sensitive() { :; }
log_info() { :; }
after="$(os::_logger_entry_resolve error) $(os::_logger_entry_resolve sensitive)"
after+=" $(os::_logger_entry_resolve)"
echo "before: ${before}"
echo "after: ${after}"
CASE
  assert_success
  assert_output "$(printf '%s\n' \
    'before: os::_echo_stderr os::_sensitive_noop os::_echo_stderr' \
    'after: log_error log_sensitive log_info')"
}

@test "logger entry: before bash-logger, errors reach stderr and sensitive values nothing" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
"$(os::_logger_entry_resolve sensitive)" "s3cret"
"$(os::_logger_entry_resolve error)" "an error"
CASE
  assert_success
  assert_output ''
  assert_stderr 'an error'
}
