#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/os/logger.sh: the config file and the log file
# os::logger_init chooses from the environment, where it looks for
# bash-logger, and the checks it makes before it loads it.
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

################################
### os::_logger_env_is_valid ###
################################

@test "environment name: what is accepted" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
results=()
for name in dev test-1 a.b _x '' .hidden -dash a/b a..b 'a b'; do
  if os::_logger_env_is_valid "${name}"; then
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

###############################
### os::_logger_config_path ###
###############################

@test "config: BASHKIT_LOG_CONFIG is used as it is given" {
  case_run <<'CASE'
export BASHKIT_LOG_CONFIG=mine.conf BASHKIT_LOG_CONFIG_DIR="${PWD}/conf"
mkdir conf
: > mine.conf
: > conf/logging-test.conf
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_config_path
CASE
  assert_success
  assert_output 'mine.conf'
}

@test "config: a BASHKIT_LOG_CONFIG that can't be read is rejected and reported" {
  case_run <<'CASE'
export BASHKIT_LOG_CONFIG="${PWD}/missing.conf"
. "${TEST_BOOTSTRAP}"
import os/logger
status=0
out="$(os::_logger_config_path)" || status=$?
echo "status=${status} out=[${out}]"
CASE
  assert_success
  assert_output 'status=1 out=[]'
  assert_stderr_line --regexp \
    '^os::_logger_config_path\(\) - Exception: BASHKIT_LOG_CONFIG is not a readable file: .*/missing\.conf$'
  assert_stderr_line --partial 'Stack trace (most recent call first):'
}

@test "config: logging-\${BASHKIT_ENV}.conf, from BASHKIT_LOG_CONFIG_DIR first" {
  case_run <<'CASE'
export BASHKIT_ENV=ci BASHKIT_LOG_CONFIG_DIR="${PWD}/conf"
mkdir conf
: > conf/logging-ci.conf
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_config_path
CASE
  assert_success
  assert_output --regexp '/cwd/conf/logging-ci\.conf$'
}

@test "config: bashkit's own .bashkit when BASHKIT_LOG_CONFIG_DIR doesn't have it" {
  case_run <<'CASE'
export BASHKIT_ENV=test BASHKIT_LOG_CONFIG_DIR="${PWD}"
. "${TEST_BOOTSTRAP}"
import os/logger
realpath "$(os::_logger_config_path)"
CASE
  assert_success
  assert_output "${REPO_ROOT}/.bashkit/logging-test.conf"
}

@test "config: logging.conf when BASHKIT_ENV is not set" {
  case_run <<'CASE'
unset -v BASHKIT_ENV
export BASHKIT_LOG_CONFIG_DIR="${PWD}"
: > logging.conf
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_config_path
CASE
  assert_success
  assert_output --regexp '/cwd/logging\.conf$'
}

@test "config: a BASHKIT_ENV that is not a name is rejected and reported" {
  case_run <<'CASE'
export BASHKIT_ENV=../x
. "${TEST_BOOTSTRAP}"
import os/logger
status=0
out="$(os::_logger_config_path)" || status=$?
echo "status=${status} out=[${out}]"
CASE
  assert_success
  assert_output 'status=1 out=[]'
  assert_stderr_line \
    'os::_logger_config_path() - Exception: BASHKIT_ENV is not a valid environment name: ../x'
}

@test "config: a BASHKIT_ENV with no config file lists every directory searched" {
  case_run <<'CASE'
export BASHKIT_ENV=nowhere BASHKIT_LOG_CONFIG_DIR="${PWD}/conf"
export XDG_CONFIG_HOME="${PWD}/xdg"
. "${TEST_BOOTSTRAP}"
import os/logger
status=0
out="$(os::_logger_config_path 2> err)" || status=$?
echo "status=${status} out=[${out}]"
sed -n '1,2p;$p' err
grep -c '^  /' err
CASE
  assert_success
  assert_output --regexp "$(printf '%s\n' \
    '^status=1 out=\[\]' \
    'os::_logger_config_path\(\) - Exception: BASHKIT_ENV=nowhere: logging-nowhere\.conf not found\. Searched:' \
    '  /.*/cwd/conf' \
    '  at main \(.*\)' \
    '6$')"
}

#################################
### os::_logger_log_file_path ###
#################################

@test "log file: none unless a variable asks for one" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE BASHKIT_LOG_DIR
. "${TEST_BOOTSTRAP}"
import os/logger
echo "[$(os::_logger_log_file_path)]"
CASE
  assert_success
  assert_output '[]'
}

@test "log file: the environment's file in BASHKIT_LOG_DIR" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR=/var/log/app BASHKIT_ENV=ci
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_log_file_path
CASE
  assert_success
  assert_output '/var/log/app/ci.log'
}

@test "log file: a trailing slash on BASHKIT_LOG_DIR" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR=/var/log/app/ BASHKIT_ENV=ci
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_log_file_path
CASE
  assert_success
  assert_output '/var/log/app/ci.log'
}

@test "log file: bashkit.log when BASHKIT_ENV is not set" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE BASHKIT_ENV
export BASHKIT_LOG_DIR=/var/log/app
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_log_file_path
CASE
  assert_success
  assert_output '/var/log/app/bashkit.log'
}

@test "log file: BASHKIT_LOG_FILE wins over BASHKIT_LOG_DIR" {
  case_run <<'CASE'
export BASHKIT_LOG_FILE=/elsewhere/mine.log BASHKIT_LOG_DIR=/var/log/app
. "${TEST_BOOTSTRAP}"
import os/logger
os::_logger_log_file_path
CASE
  assert_success
  assert_output '/elsewhere/mine.log'
}

@test "log file: a BASHKIT_ENV that is not a name is rejected and reported" {
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR=/var/log/app BASHKIT_ENV=../../etc/passwd
. "${TEST_BOOTSTRAP}"
import os/logger
status=0
out="$(os::_logger_log_file_path)" || status=$?
echo "status=${status} out=[${out}]"
CASE
  assert_success
  assert_output 'status=1 out=[]'
  assert_stderr_line \
    'os::_logger_log_file_path() - Exception: BASHKIT_ENV is not a valid environment name: ../../etc/passwd'
}

##########################
### os::_logger_source ###
##########################

# A copy of the library with no bash-logger beside it, and a HOME with none
# in it, leaves only the system paths, which the test can't empty.
@test "source: no bash-logger anywhere is reported with every path searched" {
  local dir
  for dir in /usr/local/lib /usr/lib; do
    if [[ -e "${dir}/bash-logger/logging.sh" ]]; then
      skip "bash-logger is installed in ${dir}"
    fi
  done

  case_run <<'CASE'
mkdir -p kit/local/lib/bashkit
cp -R "${TEST_LIB}/os" "${TEST_LIB}/core" kit/local/lib/bashkit/
export HOME="${PWD}/home"
. kit/local/lib/bashkit/os/bk-bootstrap.sh
import os/logger
status=0
os::_logger_source 2> err || status=$?
echo "status=${status} init_logger=$(declare -F init_logger || echo undefined)"
sed -n 1,7p err
CASE
  assert_success
  assert_output --regexp "$(printf '%s\n' \
    '^status=1 init_logger=undefined' \
    'os::_logger_source\(\) - Exception: bash-logger/logging\.sh not found\. Searched:' \
    '  .*/kit/local/lib/bashkit/os/\.\./\.\./\.\./\.\./vendor/bash-logger/logging\.sh' \
    '  .*/kit/local/lib/bashkit/os/\.\./\.\./\.\./\.\./\.\./bash-logger/logging\.sh' \
    '  .*/cwd/home/\.local/lib/bash-logger/logging\.sh' \
    '  /usr/local/lib/bash-logger/logging\.sh' \
    '  /usr/lib/bash-logger/logging\.sh' \
    'For the vendored copy, run: git submodule update --init --recursive$')"
}

@test "source: does nothing once init_logger is defined" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
init_logger() { :; }
os::_logger_source
echo "log_info=$(declare -F log_info || echo undefined)"
CASE
  assert_success
  assert_output 'log_info=undefined'
}

#######################
### os::logger_init ###
#######################

# What .envrc can't do with a file name of its own: one exported directory,
# and a script that is started with another BASHKIT_ENV.
@test "logger_init: each BASHKIT_ENV logs to its own file" {
  require_bash_logger
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR="${PWD}/logs"
cat > run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import os/logger
os::logger_init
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
import os/logger
os::logger_init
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
import os/logger
os::logger_init
log_info "hello"
SCRIPT
bash run.sh 2> /dev/null
ls | xargs
CASE
  assert_success
  assert_output 'run.sh'
}

@test "logger_init: through core/contract-utils, the same file is chosen" {
  require_bash_logger
  case_run <<'CASE'
unset -v BASHKIT_LOG_FILE
export BASHKIT_LOG_DIR="${PWD}/logs"
cat > run.sh <<'SCRIPT'
. "${TEST_BOOTSTRAP}"
import core/contract-utils
os::logger_init
log_info "hello"
SCRIPT
bash run.sh 2> /dev/null
ls logs | xargs
CASE
  assert_success
  assert_output 'test.log'
}

@test "logger_init: a BASHKIT_VERBOSE or BASHKIT_QUIET that is not a boolean fails before loading" {
  case_run <<'CASE'
export BASHKIT_VERBOSE=maybe BASHKIT_QUIET=sure
. "${TEST_BOOTSTRAP}"
import os/logger
status=0
os::logger_init || status=$?
echo "status=${status} init_logger=$(declare -F init_logger || echo undefined)"
CASE
  assert_success
  assert_output 'status=1 init_logger=undefined'
  assert_stderr_line \
    'os::logger_init() - Exception: expected true/false, yes/no, on/off, or 1/0: BASHKIT_VERBOSE=maybe BASHKIT_QUIET=sure'
}

@test "logger_init: a BASHKIT_ENV with no config file is an error" {
  case_run <<'CASE'
export BASHKIT_ENV=nowhere BASHKIT_LOG_CONFIG_DIR="${PWD}"
export XDG_CONFIG_HOME="${PWD}/xdg"
. "${TEST_BOOTSTRAP}"
import os/logger
status=0
os::logger_init || status=$?
echo "status=${status} init_logger=$(declare -F init_logger || echo undefined)"
CASE
  assert_success
  assert_output 'status=1 init_logger=undefined'
  assert_stderr_line --partial 'logging-nowhere.conf not found'
}

# A consumer that loaded and set up bash-logger itself keeps that setup.
@test "logger_init: does nothing once init_logger is defined" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
init_logger() { echo "init_logger called" >&2; }
os::logger_init
echo "ok"
CASE
  assert_success
  assert_output 'ok'
  refute_stderr
}

# So that a wrapper sourced after the script started the logger can't change
# its settings (docs/STYLEGUIDE.md §6.1).
@test "logger_init: a second call changes nothing" {
  require_bash_logger
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import os/logger
os::logger_init --level INFO
os::logger_init --level DEBUG
log_debug "a debug line"
log_info "an info line"
CASE
  assert_success
  assert_stderr_line --partial 'an info line'
  refute_stderr_line --partial 'a debug line'
}

@test "logger_init: BASHKIT_LEVEL is passed on to bash-logger" {
  require_bash_logger
  case_run <<'CASE'
export BASHKIT_LEVEL=DEBUG
. "${TEST_BOOTSTRAP}"
import os/logger
os::logger_init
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
import os/logger
os::logger_init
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
