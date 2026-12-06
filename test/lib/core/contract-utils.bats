#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/core/contract-utils.sh.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

load '../../test_helper'

setup() {
  common_setup
  bashkit_imports core/contract-utils
}

teardown() {
  common_teardown
}

#################
### os::throw ###
#################

@test "fail: names its caller, prints the call stack, and returns 1" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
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

@test "fail: with no message, only the caller is named" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
checked() { os::throw || return; }
checked || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line '[ERROR] checked() - Exception: '
}

###############################
### core::require_operands ###
###############################

@test "require_operands: enough operands, set even if empty" {
  bashkit_run core::require_operands 3 a '' c
  assert_success
  refute_stderr
}

@test "require_operands: zero required is always met" {
  bashkit_run core::require_operands 0
  assert_success
}

@test "require_operands: reports the first one missing" {
  bashkit_run core::require_operands 3 a
  assert_failure 1
  # shellcheck disable=SC2016  # $2 is literal text in the message
  assert_stderr_line '[ERROR] core::require_operands() - Exception: $2 operand is required.'
  # shellcheck disable=SC2016
  refute_stderr_line --partial '$3 operand'
}

@test "require_operands: the caller returns its status with || return" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
needs_two() {
  core::require_operands 2 "$@" || return
  echo "ran"
}
needs_two a b
status=0
needs_two a 2> /dev/null || status=$?
echo "status=${status}"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'ran' 'status=1')"
}

#################################
### core::require_pipestatus ###
#################################

@test "require_pipestatus: every stage succeeded" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
true | true | true
core::require_pipestatus "${PIPESTATUS[@]}"
echo "ok"
CASE
  assert_success
  assert_output 'ok'
  refute_stderr
}

@test "require_pipestatus: names the first stage that failed" {
  bashkit_run core::require_pipestatus 0 3 4
  assert_failure 1
  assert_stderr_line \
    '[ERROR] core::require_pipestatus() - Exception: pipeline stage PIPESTATUS[1] exited 3: PIPESTATUS=(0 3 4)'
}

@test "require_pipestatus: needs at least one status" {
  bashkit_run core::require_pipestatus
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'
}

##############################
### core::require_nameref ###
##############################

@test "require_nameref: a valid name with no type" {
  bashkit_run core::require_nameref some_name
  assert_success
  refute_stderr
}

@test "require_nameref: an invalid name" {
  bashkit_run core::require_nameref '1bad'
  assert_failure 1
  assert_stderr_line --partial "'1bad' is not a valid variable name."
}

@test "require_nameref: the type must match a declared variable" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
# One-letter names: see "a name with the type's letter in it" below.
declare -a l=()
declare -A m=()
declare s=x
results=()
for check in 'l a' 'm A' 's -' 'l A' 'm a' 's a' 'u a'; do
  read -r name type <<< "${check}"
  if core::require_nameref "${name}" "${type}" 2> /dev/null; then
    results+=("${name}:${type}=ok")
  else
    results+=("${name}:${type}=no")
  fi
done
echo "${results[*]}"
CASE
  assert_success
  assert_output 'l:a=ok m:A=ok s:-=ok l:A=no m:a=no s:a=no u:a=no'
}

@test "require_nameref: a name with the type's letter in it doesn't pass for that type" {
  skip "known bug: the type is matched anywhere in \`declare -p\`'s output, the name included"
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
declare -A map=()
core::require_nameref map a
CASE
  assert_failure 1
  assert_stderr_line --partial "'map' is not of type -a."
}

@test "require_nameref: an undeclared variable is reported" {
  bashkit_run core::require_nameref undeclared a
  assert_failure 1
  assert_stderr_line --partial "'undeclared' is not declared."
}

@test "require_nameref: a variable of another type is reported" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
declare -a list=()
core::require_nameref list A
CASE
  assert_failure 1
  assert_stderr_line --partial "'list' is not of type -A."
}

###############################
### core::is_nameref_valid ###
###############################

@test "is_nameref_valid: a nameref, and a plain variable" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
target=1
declare -n ref=target
core::is_nameref_valid ref && printf 'ref=yes '
status=0
core::is_nameref_valid target 2> err || status=$?
echo "target=${status}"
grep -c "'target' is not a valid nameref." err
CASE
  assert_success
  assert_output "$(printf '%s\n' 'ref=yes target=1' '1')"
}

################################
### core::is_option_arg_dup ###
################################

@test "is_option_arg_dup: the first time a flag is seen" {
  bashkit_run core::is_option_arg_dup f ''
  assert_success
  refute_stderr
}

@test "is_option_arg_dup: a flag seen twice" {
  bashkit_run core::is_option_arg_dup f first.txt
  assert_failure 1
  assert_stderr_line --partial \
    '-f first.txt option can only be specified once.'
}

@test "is_option_arg_dup: both operands are required" {
  bashkit_run core::is_option_arg_dup f
  assert_failure 1
  # shellcheck disable=SC2016  # $2 is literal text in the message
  assert_stderr_line --partial '$2 operand is required.'
}

######################################
### core::with_xtrace_suppressed ###
######################################

# Under `make coverage` xtrace is already on, with kcov's PS4 and
# BASH_XTRACEFD, so these set it explicitly. Without kcov, the trace goes to
# stderr, which the cases send to /dev/null while xtrace is on.
@test "with_xtrace_suppressed: save turns xtrace off and records it was on" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
{
  set -x
  core::with_xtrace_suppressed save saved
} 2> /dev/null
now="${-//[^x]/}"
echo "state=${saved} xtrace=${now:-off}"
{
  core::with_xtrace_suppressed restore saved
  now="${-//[^x]/}"
  set +x
} 2> /dev/null
echo "restored=${now:-off}"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'state=1 xtrace=off' 'restored=x')"
}

@test "with_xtrace_suppressed: restore leaves xtrace off when it was off" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
set +x
core::with_xtrace_suppressed save saved
core::with_xtrace_suppressed restore saved
core::with_xtrace_suppressed restore saved
now="${-//[^x]/}"
echo "state=${saved} xtrace=${now:-off}"
CASE
  assert_success
  assert_output 'state=0 xtrace=off'
  refute_stderr
}

@test "with_xtrace_suppressed: works whatever the caller's variable is named" {
  skip "known bug: its nameref local is named state, so a caller's state is a circular reference"
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
set +x
core::with_xtrace_suppressed save state
echo "state=${state}"
CASE
  assert_success
  assert_output 'state=0'
  refute_stderr
}

@test "with_xtrace_suppressed: an unknown mode fails and is reported" {
  skip "known bug: the message expands \${OPTARG}, which is unset there, so nounset ends the shell first"
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
saved=0
core::with_xtrace_suppressed toggle saved
CASE
  assert_failure 1
  assert_stderr_line --partial 'mode: toggle'
}

################################
### core::is_valid_var_name ###
################################

@test "is_valid_var_name: what is accepted" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
results=()
for name in a _ _x1 A_B a1 1a '' a-b 'a b' 'a$'; do
  if core::is_valid_var_name "${name}"; then
    results+=("[${name}]=yes")
  else
    results+=("[${name}]=no")
  fi
done
echo "${results[*]}"
CASE
  assert_success
  assert_output '[a]=yes [_]=yes [_x1]=yes [A_B]=yes [a1]=yes [1a]=no []=no [a-b]=no [a b]=no [a$]=no'
}

@test "is_valid_var_name: a letter outside ASCII is refused" {
  skip "known bug: [A-Za-z] follows the locale, and matches é in a UTF-8 one"
  # C.UTF-8 orders ranges by code point; a regional locale doesn't.
  local locale
  locale="$(locale -a | grep -m 1 -iE '^[a-z]{2}_[A-Z]{2}\.utf-?8$')" \
    || skip 'no regional UTF-8 locale is installed'
  LC_ALL="${locale}" case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
if core::is_valid_var_name 'é'; then
  echo "accepted"
else
  echo "refused"
fi
CASE
  assert_success
  assert_output 'refused'
}
