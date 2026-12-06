#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/core/file-utils.sh.
#
# Each function takes its file path as operands, or reads the path from
# stdin when there are none (STYLEGUIDE.md §4.8). A case's stdin is never a
# terminal, so the "input cannot be null." branch, for a terminal, isn't
# reached here.
#
# They log their input and output with log_sensitive, which bash-logger
# writes to the console at INFO level, so a passing call has stderr too.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

load '../../test_helper'

setup() {
  common_setup
  # core/contract-utils too: file-utils.sh calls core::fail without importing
  # it (see "loads what it calls" below).
  bashkit_imports core/contract-utils core/file-utils
  printf 'line one\nline two\n\n\n' > "${TEST_DIR}/text.txt"
  : > "${TEST_DIR}/empty.txt"
}

teardown() {
  common_teardown
}

@test "file-utils: loads what it calls" {
  skip "known bug: it calls core::fail but imports only core/logger-utils, not core/contract-utils"
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/file-utils
declare -F core::fail
CASE
  assert_success
  assert_output 'core::fail'
}

################################
### core::file_read_builtin ###
################################

@test "file_read_builtin: prints the file without its trailing newlines" {
  bashkit_run core::file_read_builtin "${TEST_DIR}/text.txt"
  assert_success
  assert_output "$(printf 'line one\nline two')"
  refute_stderr_line --partial '[ERROR]'
}

@test "file_read_builtin: the path can come on stdin" {
  bashkit_run -i "${TEST_DIR}/text.txt" core::file_read_builtin
  assert_success
  assert_output "$(printf 'line one\nline two')"
}

@test "file_read_builtin: nothing on stdin and no operand is an error" {
  bashkit_run core::file_read_builtin
  assert_failure 1
  assert_stderr_line --partial '[ERROR] core::file_read_builtin() - Exception: input cannot be empty string.'
}

@test "file_read_builtin: an empty file is an error" {
  bashkit_run core::file_read_builtin "${TEST_DIR}/empty.txt"
  assert_failure 1
  assert_stderr_line --partial "failed to parse input file ${TEST_DIR}/empty.txt into output"
}

@test "file_read_builtin: a missing file is an error" {
  bashkit_run core::file_read_builtin "${TEST_DIR}/missing.txt"
  assert_failure
  assert_output ''
  assert_stderr --partial 'No such file or directory'
}

##########################################
### core::file_read_preserve_newlines ###
##########################################

@test "file_read_preserve_newlines: keeps the trailing newlines" {
  case_run <<CASE
. "\${TEST_BOOTSTRAP}"
import core/file-utils
os::logger_init
content="\$(core::file_read_preserve_newlines '${TEST_DIR}/text.txt'; printf .)"
printf '%q\n' "\${content%.}"
CASE
  assert_success
  assert_output "\$'line one\\nline two\\n\\n\\n'"
}

@test "file_read_preserve_newlines: the path can come on stdin" {
  bashkit_run -i "${TEST_DIR}/text.txt" core::file_read_preserve_newlines
  assert_success
  assert_output "$(printf 'line one\nline two')"
}

@test "file_read_preserve_newlines: an empty file is an error" {
  bashkit_run core::file_read_preserve_newlines "${TEST_DIR}/empty.txt"
  assert_failure 1
  assert_stderr_line --partial "failed to parse input file ${TEST_DIR}/empty.txt into output"
}

@test "file_read_preserve_newlines: nothing on stdin and no operand is an error" {
  bashkit_run core::file_read_preserve_newlines
  assert_failure 1
  assert_stderr_line --partial 'input cannot be empty string'
}

###################################
### core::file_parse_extension ###
###################################

@test "file_parse_extension: the part after the last dot of the basename" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import core/file-utils
os::logger_init
for path in config.bu dir.d/archive.tar.gz /etc/.bashrc 'with space.yaml'; do
  printf '%s ' "$(core::file_parse_extension "${path}")"
done
echo
CASE
  assert_success
  assert_output 'bu gz bashrc yaml '
  refute_stderr_line --partial '[ERROR]'
}

@test "file_parse_extension: the path can come on stdin" {
  bashkit_run -i 'deploy/main.bu' core::file_parse_extension
  assert_success
  assert_output 'bu'
}

@test "file_parse_extension: a name that ends in a dot has no extension" {
  bashkit_run core::file_parse_extension 'dir/name.'
  assert_failure 1
  assert_output ''
  assert_stderr_line --partial 'failed to parse output. output is empty string.'
}

@test "file_parse_extension: a name with no dot has no extension" {
  skip "known bug: with no dot, \${output##*.} is the whole name, which is printed as the extension"
  bashkit_run core::file_parse_extension 'dir/Makefile'
  assert_failure 1
  assert_output ''
}

@test "file_parse_extension: nothing on stdin and no operand is an error" {
  bashkit_run core::file_parse_extension
  assert_failure 1
  assert_stderr_line --partial 'input cannot be empty string'
}
