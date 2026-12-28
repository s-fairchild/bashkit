#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/ignition/merge.sh. jq and sha512sum are real.
# podman, which runs both yq (core::yq) and butane (ignition::butane), is
# mocked with bats-mock: each plan line answers one container run, in order.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports ignition/merge
}

teardown() {
  common_teardown
}

# The jq definition ignition::gen_config_merge_inlines shares with the two
# entry functions, for the tests that call those directly. Its quotes and
# $variables are jq's.
# shellcheck disable=SC2016,SC2089,SC2090
export JQ_BOUNDS_CHECK='def bounds_check(expr):
        if (getpath($merge_jq_path) | length) > $idx then expr
        else "Index \($idx) out of bounds" | halt_error(1) end;'

# The compiled ignition JSON the butane stand-in prints for a merge entry.
# Its quotes are JSON's.
# shellcheck disable=SC2089,SC2090
export ENTRY_JSON='{"ignition":{"version":"3.4.0"},"storage":{"files":[]}}'

#####################
### ignition::gen ###
#####################

@test "gen: compiles the file with butane, mounting its directory and the secrets" {
  stub podman "$(stub_args_plan 'run' run "echo '${ENTRY_JSON}'")"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
printf '%s' "${PWD}" > "${TEST_DIR}/cwd"
secrets=(key-a key-b)
ignition::gen deploy/root.bu secrets
CASE
  assert_success
  assert_output "${ENTRY_JSON}"

  local -r cwd="$(cat "${TEST_DIR}/cwd")"
  local -r args="${TEST_DIR}/run.args"
  assert_file_contains "${args}" '^--secret=key-a,type=mount,target=/data/files/secrets/key-a$'
  assert_file_contains "${args}" '^--secret=key-b,type=mount,target=/data/files/secrets/key-b$'
  assert_file_contains "${args}" "^--mount=type=bind,src=${cwd}/deploy,target=/data,"
  run tail -n 5 "${args}"
  assert_output "$(printf '%s\n' quay.io/coreos/butane:release \
    --strict --files-dir=files --raw root.bu)"

  unstub podman
}

@test "gen: without secrets" {
  stub podman "$(stub_args_plan 'run' run "echo '${ENTRY_JSON}'")"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
ignition::gen deploy/root.bu
CASE
  assert_success
  assert_output "${ENTRY_JSON}"
  assert_file_not_contains "${TEST_DIR}/run.args" '^--secret='

  unstub podman
}

@test "gen: a failed compile is reported" {
  stub podman "run : echo 'error: unknown key' >&2; exit 1"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
ignition::gen deploy/root.bu
CASE
  assert_failure 1
  assert_stderr_line --index 1 'error: unknown key'
  assert_stderr_line --index 2 '[ERROR] ignition::gen() - Exception: ignition::gen() failed to compile butane config into JSON: deploy/root.bu'

  unstub podman
}

######################################
### ignition::merge_read_inline_path ###
######################################

@test "merge_read_inline_path: the inline path of an entry" {
  bashkit_run ignition::merge_read_inline_path \
    '{"ignition":{"config":{"merge":[{"inline":"a.bu"},{"inline":"b.bu"}]}}}' \
    '["ignition","config","merge"]' 1 "${JQ_BOUNDS_CHECK}"
  assert_success
  assert_output 'b.bu'
}

@test "merge_read_inline_path: an index past the end" {
  bashkit_run ignition::merge_read_inline_path \
    '{"ignition":{"config":{"merge":[{"inline":"a.bu"}]}}}' \
    '["ignition","config","merge"]' 1 "${JQ_BOUNDS_CHECK}"
  assert_failure
  assert_output ''
  assert_stderr --partial 'Index 1 out of bounds'
}

#################################
### ignition::merge_write_entry ###
#################################

@test "merge_write_entry: writes the inline config and its hash into the entry" {
  bashkit_run ignition::merge_write_entry \
    '{"ignition":{"config":{"merge":[{"inline":"a.bu"},{"inline":"b.bu"}]}}}' \
    '["ignition","config","merge"]' 1 "${JQ_BOUNDS_CHECK}" \
    "${ENTRY_JSON}" 'sha512-abc'
  assert_success

  run jq -c '.ignition.config.merge' <<< "${output}"
  assert_output "$(jq -cn --arg inline "${ENTRY_JSON}" \
    '[{inline: "a.bu"}, {inline: $inline, verification: {hash: "sha512-abc"}}]')"
}

@test "merge_write_entry: an index past the end" {
  bashkit_run ignition::merge_write_entry \
    '{"ignition":{"config":{"merge":[]}}}' \
    '["ignition","config","merge"]' 0 "${JQ_BOUNDS_CHECK}" '{}' 'sha512-abc'
  assert_failure
  assert_stderr --partial 'Index 0 out of bounds'
}

####################################
### ignition::merge_compile_entry ###
####################################

@test "merge_compile_entry: the compiled config, and the sha512 of exactly those bytes" {
  stub podman "run : echo '${ENTRY_JSON}'"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
ignition::merge_compile_entry deploy/sub.bu json hash
printf '%s\n' "${json}" "${hash}"
CASE
  assert_success
  assert_output "$(printf '%s\n' "${ENTRY_JSON}" \
    "sha512-$(printf '%s' "${ENTRY_JSON}" | sha512sum | cut -d ' ' -f 1)")"

  unstub podman
}

@test "merge_compile_entry: a failed compile is reported" {
  stub podman "run : exit 1"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
ignition::merge_compile_entry deploy/sub.bu json hash || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --index 1 \
    '[ERROR] ignition::gen() - Exception: ignition::gen() failed to compile butane config into JSON: deploy/sub.bu'
  assert_stderr_line --index 2 \
    '[ERROR] Stack trace (most recent call first):'

  unstub podman
}

##########################################
### ignition::gen_config_merge_inlines ###
##########################################

@test "gen_config_merge_inlines: inlines each merge entry with its hash, then compiles the whole" {
  stub podman \
    "run : echo '{\"ignition\":{\"config\":{\"merge\":[{\"inline\":\"deploy/sub.bu\"}]}}}'" \
    "run : echo '${ENTRY_JSON}'" \
    "run : cat > '${TEST_DIR}/merged.json'; echo '{\"final\":true}'"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
: > deploy/main.bu
ignition::gen_config_merge_inlines deploy/main.bu result
printf '%s\n' "${result}"
CASE
  assert_success
  assert_output '{"final":true}'
  # ignore "[SENSITIVE] 'podman' 'run'..." lines
  assert_stderr_line --index 2 '[INFO] Generating final main ignition config...'
  assert_stderr_line --index 4 --partial '[INFO] Config ok. Config size: '

  # What the final butane run was given.
  run jq -r '.ignition.config.merge[0].inline' "${TEST_DIR}/merged.json"
  assert_output "${ENTRY_JSON}"
  run jq -r '.ignition.config.merge[0].verification.hash' "${TEST_DIR}/merged.json"
  assert_output "sha512-$(printf '%s' "${ENTRY_JSON}" | sha512sum | cut -d ' ' -f 1)"

  unstub podman
}

@test "gen_config_merge_inlines: a file that doesn't exist" {
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
ignition::gen_config_merge_inlines deploy/main.bu result
CASE
  assert_failure 1
  # assert_stderr_line '[ERROR] file not found: deploy/main.bu'
  assert_stderr_line --index 0 \
    '[ERROR] ignition::gen_config_merge_inlines() - Exception: butane config file not found: deploy/main.bu'
}

@test "gen_config_merge_inlines: yq can't read the file" {
  stub podman "run : echo 'Error: bad file' >&2; exit 1"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
: > deploy/main.bu
ignition::gen_config_merge_inlines deploy/main.bu result
CASE
  assert_failure 1
  assert_stderr_line --partial --index 0 "[SENSITIVE] 'podman' 'run'"
  assert_stderr_line --index 1 'Error: bad file'

  unstub podman
}

@test "gen_config_merge_inlines: an entry that fails to compile" {
  stub podman \
    "run : echo '{\"ignition\":{\"config\":{\"merge\":[{\"inline\":\"deploy/sub.bu\"}]}}}'" \
    "run : exit 1"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/merge
os::logger_init
mkdir deploy
: > deploy/main.bu
ignition::gen_config_merge_inlines deploy/main.bu result
CASE
  assert_failure 1
  assert_stderr_line --regexp \
    "^\[SENSITIVE\] 'podman' 'run' .* 'quay\.io/coreos/butane:release' '--strict' '--files-dir=files' '--raw' 'sub\.bu'\$"

  unstub podman
}
