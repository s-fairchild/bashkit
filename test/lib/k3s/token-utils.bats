#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/k3s/token-utils.sh, against the real openssl,
# head, tr and sha256sum. A test that needs one of them to fail, or to print
# something it chooses, replaces it with a shell function of the same name
# once the logger has started. Where a test needs to know which generator
# made a token, its stub prints KNOWN_TOKEN.
#
# The cases never print a generated token: they print whether it matched, so
# a failed assertion can't show one either.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  # 0123456789abcdef four times. Built rather than written out, because
  # gitleaks takes a 64-character hex literal assigned to a *TOKEN variable
  # for a real secret.
  KNOWN_TOKEN="$(printf '0123456789abcdef%.0s' 1 2 3 4)"
  export KNOWN_TOKEN
}

teardown() {
  common_teardown
}

# under_kcov()
#
# Tells whether the test runs under `make coverage`.
#
# Globals:
#   BASHKIT_TEST_KCOV_BASH_ENV   Read; set by test/coverage.sh.
# Arguments:
#   None.
# Outputs:
#   None.
# Returns:
#   0 under kcov; 1 otherwise.
under_kcov() {
  [[ -n "${BASHKIT_TEST_KCOV_BASH_ENV:-}" ]]
}

# skip_under_kcov()
#
# Skips a test that checks what xtrace shows. Under `make coverage`, xtrace is
# on in every case, with kcov's PS4 and BASH_XTRACEFD, so the trace never
# reaches the file such a test reads. token_case also turns the suppression
# off there.
#
# Globals:
#   None.
# Arguments:
#   None.
# Outputs:
#   None.
# Returns:
#   0 without kcov; under kcov, bats' skip ends the test.
skip_under_kcov() {
  if under_kcov; then
    skip 'under kcov, xtrace goes to kcov, not to stderr'
  fi
}

# token_case()
#
# Runs a case script, read from stdin, with case_run, after the lines every
# case here starts with: the bootstrap, the k3s/token-utils import, and the
# logger's start. The logger reads BASHKIT_LEVEL and the rest from the
# environment the test gives this function.
#
# Under `make coverage`, it also replaces core::with_xtrace_suppressed with
# a function that does nothing. kcov measures coverage from xtrace, so
# without that it would see none of the lines that handle a token, which
# all run with xtrace off. The tests that check the suppression skip under
# kcov (skip_under_kcov), and test/lib/core/contract-utils.bats tests
# core::with_xtrace_suppressed itself.
#
# Globals:
#   status, output, lines, stderr, stderr_lines
#                Set, by case_run.
# Arguments:
#   None.
# Outputs:
#   None; see case_run.
# Returns:
#   case_run's status.
token_case() {
  local body
  body="$(cat)" || return

  local no_suppression=''
  if under_kcov; then
    no_suppression='core::with_xtrace_suppressed() { :; }'
  fi

  case_run <<CASE
. "\${TEST_BOOTSTRAP}"
import k3s/token-utils
os::logger_init
${no_suppression}
${body}
CASE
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

##########################
### k3s::_token_verify ###
##########################

@test "_token_verify: accepts 64 lowercase hex characters" {
  token_case <<'CASE'
k3s::_token_verify "${KNOWN_TOKEN}"
echo "status $?"
CASE
  assert_success
  assert_output 'status 0'
  refute_stderr
}

@test "_token_verify: rejects a token that isn't 64 lowercase hex characters" {
  token_case <<'CASE'
check() {
  if k3s::_token_verify "$2" 2> err; then
    echo "$1: accepted"
  else
    echo "$1: $? ($(grep -o 'it has [0-9]* characters' err))"
  fi
}
check '63 characters' "${KNOWN_TOKEN:1}"
check '65 characters' "${KNOWN_TOKEN}0"
check 'uppercase' "${KNOWN_TOKEN^^}"
check 'not hex' "${KNOWN_TOKEN:1}g"
check 'leading space' " ${KNOWN_TOKEN:1}"
check 'trailing newline' "${KNOWN_TOKEN}"$'\n'
CASE
  assert_success
  assert_output "$(printf '%s\n' \
    '63 characters: 1 (it has 63 characters)' \
    '65 characters: 1 (it has 65 characters)' \
    'uppercase: 1 (it has 64 characters)' \
    'not hex: 1 (it has 64 characters)' \
    'leading space: 1 (it has 64 characters)' \
    'trailing newline: 1 (it has 65 characters)')"
}

@test "_token_verify: rejects an empty or missing token" {
  token_case <<'CASE'
if k3s::_token_verify ''; then echo "empty: accepted"; else echo "empty: $?"; fi
if k3s::_token_verify; then echo "missing: accepted"; else echo "missing: $?"; fi
CASE
  assert_success
  assert_output "$(printf '%s\n' 'empty: 1' 'missing: 1')"
  assert_equal "$(grep -c 'token cannot be empty.' <<< "${stderr}")" 2
}

@test "_token_verify: never puts the token in its error" {
  token_case <<'CASE'
k3s::_token_verify "${KNOWN_TOKEN:1}"
CASE
  assert_failure 1
  assert_stderr_line --partial 'token is not 64 lowercase hex characters'
  refute_stderr --partial "${KNOWN_TOKEN:1}"
}

#########################
### token generators ###
#########################

# tok was the generators' own nameref name, so passing it made a circular
# reference before the nameref was prefixed.
@test "token generators: each stores 64 lowercase hex characters in the named variable" {
  token_case <<'CASE'
token=''
tok=''
for generator in openssl tr shasum; do
  for name in token tok; do
    "k3s::token_gen_${generator}" "${name}"
    value="${!name}"
    if [[ ${value} =~ ^[0-9a-f]{64}$ ]]; then
      echo "${generator} ${name}: ok"
    else
      echo "${generator} ${name}: ${#value} characters"
    fi
  done
done
CASE
  assert_success
  assert_output "$(printf '%s\n' \
    'openssl token: ok' 'openssl tok: ok' \
    'tr token: ok' 'tr tok: ok' \
    'shasum token: ok' 'shasum tok: ok')"
}

@test "token generators: each leaves the variable writable" {
  token_case <<'CASE'
token=''
for generator in openssl tr shasum; do
  "k3s::token_gen_${generator}" token
  echo "${generator}: $(declare -p token | cut -d ' ' -f 2)"
  token=''
done
CASE
  assert_success
  assert_output "$(printf '%s\n' 'openssl: --' 'tr: --' 'shasum: --')"
}

@test "token generators: each rejects a name that isn't a variable" {
  token_case <<'CASE'
for generator in openssl tr shasum; do
  if "k3s::token_gen_${generator}" 'not a name'; then
    echo "${generator}: accepted"
  else
    echo "${generator}: $?"
  fi
done
CASE
  assert_success
  assert_output "$(printf '%s\n' 'openssl: 1' 'tr: 1' 'shasum: 1')"
  assert_equal "$(grep -c "'not a name' is not a valid variable name." <<< "${stderr}")" 3
}

@test "token generators: each rejects a variable that isn't declared" {
  token_case <<'CASE'
for generator in openssl tr shasum; do
  if "k3s::token_gen_${generator}" undeclared; then
    echo "${generator}: accepted"
  else
    echo "${generator}: $?"
  fi
done
CASE
  assert_success
  assert_output "$(printf '%s\n' 'openssl: 1' 'tr: 1' 'shasum: 1')"
  assert_equal "$(grep -c "'undeclared' is not declared." <<< "${stderr}")" 3
}

@test "token generators: each rejects an array" {
  token_case <<'CASE'
declare -a tokens=()
for generator in openssl tr shasum; do
  if "k3s::token_gen_${generator}" tokens; then
    echo "${generator}: accepted"
  else
    echo "${generator}: $?"
  fi
done
echo "tokens: ${#tokens[@]}"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'openssl: 1' 'tr: 1' 'shasum: 1' 'tokens: 0')"
  assert_equal "$(grep -c "'tokens' is not of type" <<< "${stderr}")" 3
}

@test "token generators: each rejects a missing operand" {
  token_case <<'CASE'
for generator in openssl tr shasum; do
  if "k3s::token_gen_${generator}"; then
    echo "${generator}: accepted"
  else
    echo "${generator}: $?"
  fi
done
CASE
  assert_success
  assert_output "$(printf '%s\n' 'openssl: 1' 'tr: 1' 'shasum: 1')"
  assert_equal "$(grep -c 'operand is required.' <<< "${stderr}")" 3
}

@test "token generators: keep the token out of xtrace, and turn it back on" {
  skip_under_kcov
  token_case <<'CASE'
token=''
for generator in openssl tr shasum; do
  { set -x; "k3s::token_gen_${generator}" token; on="${-//[^x]/}"; set +x; } 2> trace
  if grep -qF -- "${token}" trace; then
    echo "${generator}: the token is in the trace"
  fi
  if ! grep -q 'with_xtrace_suppressed save' trace; then
    echo "${generator}: nothing was traced"
  fi
  echo "${generator}: xtrace ${on:-off}"
done
CASE
  assert_success
  assert_output "$(printf '%s\n' 'openssl: xtrace x' 'tr: xtrace x' 'shasum: xtrace x')"
}

@test "token generators: leave xtrace off when it was off" {
  skip_under_kcov
  token_case <<'CASE'
set +x
token=''
for generator in openssl tr shasum; do
  "k3s::token_gen_${generator}" token 2> trace
  on="${-//[^x]/}"
  echo "${generator}: xtrace ${on:-off}, $(wc -l < trace) lines on stderr"
done
CASE
  assert_success
  assert_output "$(printf '%s\n' \
    'openssl: xtrace off, 0 lines on stderr' \
    'tr: xtrace off, 0 lines on stderr' \
    'shasum: xtrace off, 0 lines on stderr')"
}

@test "token generators: keep the token out of DEBUG logs" {
  BASHKIT_LEVEL=DEBUG token_case <<'CASE'
token=''
for generator in openssl tr shasum; do
  "k3s::token_gen_${generator}" token 2> log
  if grep -qF -- "${token}" log; then
    echo "${generator}: the token is in the log"
  fi
  echo "${generator}: $(grep -c '^\[DEBUG\] Starting k3s::' log) functions logged"
done
CASE
  assert_success
  assert_output "$(printf '%s\n' \
    'openssl: 2 functions logged' \
    'tr: 3 functions logged' \
    'shasum: 3 functions logged')"
}

@test "token generators: keep the caller's RETURN trap, and leave none behind" {
  token_case <<'CASE'
with_trap() {
  trap 'echo "with_trap returned"; trap - RETURN' RETURN
  local token
  k3s::token_gen_openssl token
  k3s::token_gen_tr token
  k3s::token_gen_shasum token
  k3s::token_gen > /dev/null
  echo "with_trap returning"
}
without_trap() {
  local token
  k3s::token_gen_openssl token
  k3s::token_gen > /dev/null
  trap -p RETURN
}
with_trap
without_trap
trap -p RETURN
echo done
CASE
  assert_success
  assert_output "$(printf '%s\n' 'with_trap returning' 'with_trap returned' 'done')"
}

###############################
### k3s::token_gen_openssl ###
###############################

@test "token_gen_openssl: stores the output of openssl rand -hex 32" {
  token_case <<'CASE'
openssl() { echo "$*" > args; printf '%s\n' "${KNOWN_TOKEN}"; }
token=''
k3s::token_gen_openssl token
echo "args: $(< args)"
if [[ ${token} == "${KNOWN_TOKEN}" ]]; then
  echo "token: openssl's, without the newline"
fi
CASE
  assert_success
  assert_output "$(printf '%s\n' 'args: rand -hex 32' "token: openssl's, without the newline")"
}

@test "token_gen_openssl: reports a failed openssl" {
  token_case <<'CASE'
openssl() { return 3; }
token=''
k3s::token_gen_openssl token
CASE
  assert_failure 1
  assert_stderr_line --partial 'openssl rand failed.'
}

@test "token_gen_openssl: rejects an empty token" {
  token_case <<'CASE'
openssl() { :; }
token=''
k3s::token_gen_openssl token
CASE
  assert_failure 1
  assert_stderr_line --partial 'token cannot be empty.'
}

@test "token_gen_openssl: rejects a token that isn't 64 lowercase hex characters" {
  token_case <<'CASE'
openssl() { echo 'ABC'; }
token=''
k3s::token_gen_openssl token
CASE
  assert_failure 1
  assert_stderr_line --partial 'token is not 64 lowercase hex characters (it has 3 characters).'
}

##########################
### k3s::token_gen_tr ###
##########################

@test "token_gen_tr: keeps the first 64 hex characters of 4096 random bytes" {
  token_case <<'CASE'
head() { echo "$*" > args; printf 'XYZ-%s-%s' "${KNOWN_TOKEN}" 'fedcba9876543210'; }
token=''
k3s::token_gen_tr token
echo "args: $(< args)"
if [[ ${token} == "${KNOWN_TOKEN}" ]]; then
  echo "token: the first 64 hex characters"
fi
CASE
  assert_success
  assert_output "$(printf '%s\n' 'args: -c 4096 /dev/urandom' 'token: the first 64 hex characters')"
}

@test "token_gen_tr: rejects fewer than 64 hex characters" {
  token_case <<'CASE'
head() { printf 'abc'; }
token=''
k3s::token_gen_tr token
CASE
  assert_failure 1
  assert_stderr_line --partial 'token is not 64 lowercase hex characters (it has 3 characters).'
}

@test "token_gen_tr: reports a failed head" {
  token_case <<'CASE'
head() { return 1; }
token=''
k3s::token_gen_tr token
CASE
  assert_failure 1
  assert_stderr_line --partial 'pipeline stage PIPESTATUS[0] exited 1'
}

@test "token_gen_tr: reports a failed tr" {
  token_case <<'CASE'
tr() { cat > /dev/null; return 1; }
token=''
k3s::token_gen_tr token
CASE
  assert_failure 1
  assert_stderr_line --partial 'pipeline stage PIPESTATUS[1] exited 1'
}

##############################
### k3s::token_gen_shasum ###
##############################

@test "token_gen_shasum: hashes 32 random bytes and keeps only the hash" {
  token_case <<'CASE'
head() { echo "$*" > args; command head "$@"; }
sha256sum() { cat > /dev/null; printf '%s  -\n' "${KNOWN_TOKEN}"; }
token=''
k3s::token_gen_shasum token
echo "args: $(< args)"
if [[ ${token} == "${KNOWN_TOKEN}" ]]; then
  echo "token: the hash alone"
fi
CASE
  assert_success
  assert_output "$(printf '%s\n' 'args: -c 32 /dev/urandom' 'token: the hash alone')"
}

@test "token_gen_shasum: rejects a hash that isn't 64 lowercase hex characters" {
  token_case <<'CASE'
sha256sum() { cat > /dev/null; echo 'short  -'; }
token=''
k3s::token_gen_shasum token
CASE
  assert_failure 1
  assert_stderr_line --partial 'token is not 64 lowercase hex characters (it has 5 characters).'
}

@test "token_gen_shasum: reports a failed head" {
  token_case <<'CASE'
head() { return 1; }
token=''
k3s::token_gen_shasum token
CASE
  assert_failure 1
  assert_stderr_line --partial 'pipeline stage PIPESTATUS[0] exited 1'
}

@test "token_gen_shasum: reports a failed sha256sum" {
  token_case <<'CASE'
sha256sum() { cat > /dev/null; return 1; }
token=''
k3s::token_gen_shasum token
CASE
  assert_failure 1
  assert_stderr_line --partial 'pipeline stage PIPESTATUS[1] exited 1'
}

######################
### k3s::token_gen ###
######################

@test "token_gen: prints 64 lowercase hex characters, with no trailing newline" {
  token_case <<'CASE'
k3s::token_gen > out
if [[ $(< out) =~ ^[0-9a-f]{64}$ ]]; then
  echo "token: ok"
fi
echo "bytes: $(wc -c < out)"
CASE
  assert_success
  assert_output "$(printf '%s\n' 'token: ok' 'bytes: 64')"
  refute_stderr
}

@test "token_gen: two tokens differ" {
  token_case <<'CASE'
first="$(k3s::token_gen)"
second="$(k3s::token_gen)"
if [[ ${first} != "${second}" ]]; then
  echo "they differ"
fi
CASE
  assert_success
  assert_output 'they differ'
}

@test "token_gen: prints openssl's token when openssl works" {
  token_case <<'CASE'
openssl() { printf '%s\n' "${KNOWN_TOKEN}"; }
k3s::token_gen
CASE
  assert_success
  assert_output "${KNOWN_TOKEN}"
  refute_stderr
}

# The PATH changes after the logger has started, which may need more than
# these commands.
@test "token_gen: falls back to tr without openssl" {
  local path
  path="$(path_without openssl)"
  token_case <<CASE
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
  token_case <<CASE
PATH='${path}'
k3s::token_gen
CASE
  assert_success
  assert_output --regexp '^[0-9a-f]{64}$'
  assert_stderr_line '[WARN] Command openssl not found. Falling back to tr.'
  assert_stderr_line '[WARN] command tr not found. Falling back to k3s::token_gen_shasum.'
}

@test "token_gen: fails without openssl, tr or sha256sum" {
  local path
  path="$(path_without openssl tr sha256sum)"
  token_case <<CASE
PATH='${path}'
k3s::token_gen
CASE
  assert_failure 1
  refute_output
  assert_stderr_line '[WARN] command sha256sum not found. All fallback options exhausted.'
  assert_stderr_line --partial 'no generator produced a token.'
}

@test "token_gen: falls through to tr when openssl fails" {
  token_case <<'CASE'
openssl() { return 1; }
head() { printf '%s' "${KNOWN_TOKEN}"; }
k3s::token_gen
CASE
  assert_success
  assert_output "${KNOWN_TOKEN}"
  assert_stderr_line --partial 'openssl rand failed.'
  assert_stderr_line '[ERROR] openssl failed. Falling back to tr.'
}

@test "token_gen: falls through to tr when openssl's token is invalid" {
  token_case <<'CASE'
openssl() { echo 'ABC'; }
head() { printf '%s' "${KNOWN_TOKEN}"; }
k3s::token_gen
CASE
  assert_success
  assert_output "${KNOWN_TOKEN}"
  assert_stderr_line --partial 'token is not 64 lowercase hex characters (it has 3 characters).'
  assert_stderr_line '[ERROR] openssl failed. Falling back to tr.'
}

@test "token_gen: falls through to sha256sum when openssl and tr fail" {
  token_case <<'CASE'
openssl() { return 1; }
tr() { cat > /dev/null; return 1; }
sha256sum() { cat > /dev/null; printf '%s  -\n' "${KNOWN_TOKEN}"; }
k3s::token_gen
CASE
  assert_success
  assert_output "${KNOWN_TOKEN}"
  assert_stderr_line '[ERROR] openssl failed. Falling back to tr.'
  assert_stderr_line '[ERROR] tr failed. Falling back to k3s::token_gen_shasum.'
}

@test "token_gen: fails when every generator fails" {
  token_case <<'CASE'
openssl() { return 1; }
tr() { cat > /dev/null; return 1; }
sha256sum() { cat > /dev/null; echo 'short  -'; }
k3s::token_gen
CASE
  assert_failure 1
  refute_output
  assert_stderr_line '[ERROR] openssl failed. Falling back to tr.'
  assert_stderr_line '[ERROR] tr failed. Falling back to k3s::token_gen_shasum.'
  assert_stderr_line '[ERROR] k3s::token_gen_shasum failed.'
  assert_stderr_line --partial 'no generator produced a token.'
}

@test "token_gen: keeps the token out of xtrace, and turns it back on" {
  skip_under_kcov
  token_case <<'CASE'
# openssl's bad token makes it fall through to tr, so the nested traps of
# two generators run too.
openssl() { echo 'ABC'; }
{ set -x; k3s::token_gen > out; on="${-//[^x]/}"; set +x; } 2> trace
token="$(< out)"
if grep -qF -- "${token}" trace; then
  echo "the token is in the trace"
fi
if ! grep -q 'with_xtrace_suppressed save' trace; then
  echo "nothing was traced"
fi
# The trace file gets the log lines too.
if ! grep -qF 'openssl failed. Falling back to tr.' trace; then
  echo "it didn't fall through to tr"
fi
echo "xtrace ${on:-off}"
CASE
  assert_success
  assert_output 'xtrace x'
}

@test "token_gen: keeps the token out of DEBUG logs" {
  BASHKIT_LEVEL=DEBUG token_case <<'CASE'
k3s::token_gen > out 2> log
if grep -qF -- "$(< out)" log; then
  echo "the token is in the log"
fi
echo "$(grep -c '^\[DEBUG\] Starting k3s::' log) functions logged"
CASE
  assert_success
  assert_output '3 functions logged'
}
