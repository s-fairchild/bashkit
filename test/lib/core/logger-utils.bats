#!/usr/bin/env bats
#
# Tests for the log file that local/lib/bashkit/core/logger-utils.sh chooses
# from BASHKIT_LOG_FILE, BASHKIT_LOG_DIR and BASHKIT_ENV, and for the checks
# core::logger_init makes before it loads bash-logger.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

load '../../test_helper'

setup() {
  common_setup
}

teardown() {
  common_teardown
}

###################################
### core::_logger_log_file_path ###
###################################

@test "log file: none unless a variable asks for one" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE BASHKIT_LOG_DIR
. "${TEST_BOOTSTRAP}"
import core/logger-utils
echo "[$(core::_logger_log_file_path)]"
CASE
  assert_success
  assert_output '[]'
}

@test "log file: the environment's file in BASHKIT_LOG_DIR" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR=/var/log/app BASHKIT_ENV=ci
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::_logger_log_file_path
CASE
  assert_success
  assert_output '/var/log/app/ci.log'
}

@test "log file: a trailing slash on BASHKIT_LOG_DIR" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR=/var/log/app/ BASHKIT_ENV=ci
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::_logger_log_file_path
CASE
  assert_success
  assert_output '/var/log/app/ci.log'
}

@test "log file: bashkit.log when BASHKIT_ENV is not set" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE BASHKIT_ENV
export BASHKIT_LOG_DIR=/var/log/app
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::_logger_log_file_path
CASE
  assert_success
  assert_output '/var/log/app/bashkit.log'
}

@test "log file: BASHKIT_LOG_FILE wins over BASHKIT_LOG_DIR" {
  case_run <<'CASE'
export BASHKIT_LOG_FILE=/elsewhere/mine.log BASHKIT_LOG_DIR=/var/log/app
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::_logger_log_file_path
CASE
  assert_success
  assert_output '/elsewhere/mine.log'
}

@test "log file: a BASHKIT_ENV that is not a name is rejected and reported" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR=/var/log/app BASHKIT_ENV=../../etc/passwd
. "${TEST_BOOTSTRAP}"
import core/logger-utils
status=0
out="$(core::_logger_log_file_path)" || status=$?
echo "status=${status} out=[${out}]"
CASE
  assert_success
  assert_output 'status=1 out=[]'
  assert_stderr_line --regexp \
    'core::_logger_log_file_path\(\): BASHKIT_ENV is not a valid environment name'
}

@test "environment name: what is accepted" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/logger-utils
results=()
for name in dev test-1 a.b _x '' .hidden -dash a/b a..b 'a b'; do
  if core::_logger_env_is_valid "${name}"; then
    results+=("${name}=yes")
  else
    results+=("${name}=no")
  fi
done
echo "${results[*]}"
CASE
  assert_success
  assert_output \
    'dev=yes test-1=yes a.b=yes _x=yes =no .hidden=no -dash=no a/b=no a..b=no a b=no'
}

#########################
### core::logger_init ###
#########################

# What .envrc can't do with a file name of its own: one exported directory,
# and a script that is started with another BASHKIT_ENV.
@test "logger_init: each BASHKIT_ENV logs to its own file" {
  require_bash_logger
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR="${PWD}/logs"
cat > run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::logger_init
log_info "hello from ${BASHKIT_ENV}"
SCRIPT
BASHKIT_ENV=test bash run.sh 2> /dev/null
BASHKIT_ENV=ci bash run.sh 2> /dev/null
ls logs | xargs
grep -c 'hello from test' logs/test.log
grep -c 'hello from ci' logs/ci.log
CASE
  assert_success
  assert_output "$(printf '%s\n' 'ci.log test.log' '1' '1')"
}

@test "logger_init: BASHKIT_LOG_FILE is used instead of the directory" {
  require_bash_logger
  case_run <<'CASE'
export BASHKIT_LOG_FILE="${PWD}/mine.log" BASHKIT_LOG_DIR="${PWD}/logs"
cat > run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::logger_init
log_info "hello"
SCRIPT
bash run.sh 2> /dev/null
ls | xargs
CASE
  assert_success
  assert_output 'mine.log run.sh'
}

@test "logger_init: no log file with neither variable set" {
  require_bash_logger
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE BASHKIT_LOG_DIR
cat > run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::logger_init
log_info "hello"
SCRIPT
bash run.sh 2> /dev/null
ls | xargs
CASE
  assert_success
  assert_output 'run.sh'
}

@test "logger_init: through import, the same file is chosen" {
  require_bash_logger
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR="${PWD}/logs"
cat > run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
core::logger_init
log_info "hello"
SCRIPT
bash run.sh 2> /dev/null
ls logs | xargs
CASE
  assert_success
  assert_output 'test.log'
}

@test "logger_init: a BASHKIT_VERBOSE that is not a boolean fails before loading" {
  case_run <<'CASE'
export BASHKIT_VERBOSE=maybe
. "${TEST_BOOTSTRAP}"
import core/logger-utils
status=0
core::logger_init || status=$?
echo "status=${status} init_logger=$(declare -F init_logger || echo undefined)"
CASE
  assert_success
  assert_output 'status=1 init_logger=undefined'
  assert_stderr --partial 'maybe'
}

@test "logger_init: a BASHKIT_ENV with no config file is an error" {
  case_run <<'CASE'
export BASHKIT_ENV=nowhere BASHKIT_LOG_CONFIG_DIR="${PWD}"
export XDG_CONFIG_HOME="${PWD}/xdg"
. "${TEST_BOOTSTRAP}"
import core/logger-utils
status=0
core::logger_init || status=$?
echo "status=${status} init_logger=$(declare -F init_logger || echo undefined)"
CASE
  assert_success
  assert_output 'status=1 init_logger=undefined'
  assert_stderr --partial 'nowhere'
}

@test "logger_init: does nothing once init_logger is defined" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/logger-utils
init_logger() { echo "init_logger called" >&2; }
core::logger_init
echo "ok"
CASE
  assert_success
  assert_output 'ok'
  refute_stderr
}

@test "logger_init: BASHKIT_LEVEL is passed on to bash-logger" {
  require_bash_logger
  case_run <<'CASE'
export BASHKIT_LEVEL=DEBUG
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::logger_init
log_debug "a debug line"
CASE
  assert_success
  assert_stderr_line --partial 'a debug line'
}

@test "logger_init: log lines go to stderr, never stdout" {
  require_bash_logger
  case_run <<'CASE'
export BASHKIT_LEVEL=DEBUG
. "${TEST_BOOTSTRAP}"
import core/logger-utils
core::logger_init
log_debug "debug"
log_info "info"
log_warn "warn"
log_error "error"
CASE
  assert_success
  assert_output ''
  assert_stderr_line --partial 'warn'
  assert_stderr_line --partial 'error'
}
