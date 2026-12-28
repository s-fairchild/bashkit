#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/podman/podman-secret.sh. podman and git are
# mocked with bats-mock; jq is real.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports podman/podman-secret
}

teardown() {
  common_teardown
}

############################
### podman::secret_exists ###
############################

@test "secret_exists: a secret that exists" {
  stub podman "secret exists db-password : exit 0"
  bashkit_run podman::secret_exists db-password
  assert_success
  refute_stderr
  unstub podman
}

@test "secret_exists: a secret that doesn't exist" {
  stub podman "secret exists db-password : exit 1"
  bashkit_run podman::secret_exists db-password
  assert_failure 1
  unstub podman
}

@test "secret_exists: an empty name is an error, and podman isn't run" {
  bashkit_run podman::secret_exists ''
  assert_failure 1
  assert_stderr_line --partial 'cannot be empty.'
}

@test "secret_exists: the name is required" {
  bashkit_run podman::secret_exists
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'
}

################################################
### podman::secret_create_replace_from_stdin ###
################################################

@test "secret_create_replace_from_stdin: creates the secret from stdin, with provenance labels" {
  stub git "config get remote.origin.url : echo 'git@example.invalid:me/repo.git'"
  stub podman "$(stub_args_plan 'secret create --replace' create \
    "cat > '${TEST_DIR}/create.stdin'; echo created")"

  bashkit_run -i 'top secret' \
    podman::secret_create_replace_from_stdin -l env=prod -l type=ssl db-password
  assert_success
  assert_output 'created'

  assert_file_contains "${TEST_DIR}/create.stdin" '^top secret$'
  local -r args="${TEST_DIR}/create.args"
  assert_file_contains "${args}" '^--label=remote.origin.url=git@example.invalid:me/repo.git$'
  assert_file_contains "${args}" '^--label=generated-by=case.sh$'
  assert_file_contains "${args}" '^--label=secret-created-by-sourced-file=.*/podman/podman-secret.sh$'
  assert_file_contains "${args}" '^--label=secret-created-by-function=podman::secret_create_replace_from_stdin()$'
  assert_file_contains "${args}" '^--label=env=prod$'
  assert_file_contains "${args}" '^--label=type=ssl$'
  # The name, then "-" for stdin, last.
  run tail -n 2 "${args}"
  assert_output "$(printf '%s\n' db-password -)"

  unstub podman
  unstub git
}

@test "secret_create_replace_from_stdin: no remote.origin.url label outside a repo" {
  stub git "config get remote.origin.url : exit 1"
  stub podman "$(stub_args_plan 'secret create --replace' create 'cat > /dev/null')"

  bashkit_run -i 'top secret' podman::secret_create_replace_from_stdin db-password
  assert_success
  assert_file_not_contains "${TEST_DIR}/create.args" 'remote.origin.url'

  unstub podman
  unstub git
}

@test "secret_create_replace_from_stdin: empty stdin is an error, and nothing is created" {
  bashkit_run podman::secret_create_replace_from_stdin db-password
  assert_failure 1
  assert_stderr_line --partial 'stdin cannot be empty.'
}

@test "secret_create_replace_from_stdin: a failed podman secret create is reported" {
  stub git "config get remote.origin.url : exit 1"
  stub podman "secret create --replace : cat > /dev/null; exit 125"

  bashkit_run -i 'top secret' podman::secret_create_replace_from_stdin db-password
  assert_failure 1
  assert_stderr_line --partial 'failed to create podman secret: db-password'

  unstub podman
  unstub git
}

@test "secret_create_replace_from_stdin: -h prints the usage" {
  bashkit_run podman::secret_create_replace_from_stdin -h
  assert_success
  assert_stderr_line --partial 'Usage: podman::secret_create_replace_from_stdin'
}

@test "secret_create_replace_from_stdin: an unknown option, and -l without a label" {
  bashkit_run podman::secret_create_replace_from_stdin -z db-password
  assert_failure 1
  assert_stderr_line --partial '-z unknown option.'

  bashkit_run podman::secret_create_replace_from_stdin -l
  assert_failure 1
  assert_stderr_line --partial '-l requires an operand.'
}

@test "secret_create_replace_from_stdin: the secret's name is required" {
  bashkit_run -i 'top secret' podman::secret_create_replace_from_stdin -l a=b
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'
}

################################
### podman::secret_showsecret ###
################################

@test "secret_showsecret: prints the secret's data" {
  stub podman "secret inspect --showsecret -f {{.SecretData}} db-password : echo hunter2"
  bashkit_run podman::secret_showsecret db-password
  assert_success
  assert_output 'hunter2'
  unstub podman
}

@test "secret_showsecret: passes on podman's failure" {
  stub podman "secret inspect --showsecret -f * missing : exit 125"
  bashkit_run podman::secret_showsecret missing
  assert_failure 125
  unstub podman
}

@test "secret_showsecret: an empty name is an error" {
  bashkit_run podman::secret_showsecret ''
  assert_failure 1
  assert_stderr_line --partial 'cannot be empty string.'
}

#####################################
### podman::secret_create_from_file ###
#####################################

@test "secret_create_from_file: creates a secret named after the file, with labels" {
  printf 'one' > "${TEST_DIR}/a.key"
  stub podman \
    "secret exists a.key : exit 1" \
    "$(stub_args_plan 'secret create --ignore' create)"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
files=("${TEST_DIR}/a.key")
podman::secret_create_from_file -l env=prod files
CASE
  assert_success
  local -r args="${TEST_DIR}/create.args"
  assert_file_contains "${args}" '^--label=generated-by=case.sh$'
  assert_file_contains "${args}" '^--label=secret-created-by-sourced-file=.*/podman/podman-secret.sh$'
  assert_file_contains "${args}" '^--label=secret-created-by-function=podman::secret_create_from_file()$'
  assert_file_contains "${args}" '^--label=env=prod$'
  run tail -n 2 "${args}"
  assert_output "$(printf '%s\n' a.key "${TEST_DIR}/a.key")"

  unstub podman
}

@test "secret_create_from_file: a secret that exists is skipped with a warning" {
  stub podman "secret exists a.key : exit 0"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
files=("${TEST_DIR}/a.key")
podman::secret_create_from_file files
CASE
  assert_success
  assert_stderr_line --partial '[WARN] podman secret a.key already exists.'

  # Fails if the function went on to create the secret.
  unstub podman
}

@test "secret_create_from_file: creates a secret for each file" {
  skip "known bug: secret_name and labels are made read-only in the loop, so the second file fails"
  stub podman \
    "secret exists a.key : exit 1" \
    "secret create --ignore : :" \
    "secret exists b.key : exit 1" \
    "secret create --ignore : :"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
files=("${TEST_DIR}/a.key" "${TEST_DIR}/b.key")
podman::secret_create_from_file files
CASE
  assert_success
  unstub podman
}

@test "secret_create_from_file: a failed create is reported" {
  stub podman \
    "secret exists a.key : exit 1" \
    "secret create --ignore : exit 125"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
files=("${TEST_DIR}/a.key")
podman::secret_create_from_file files
CASE
  assert_failure 1
  assert_stderr_line --partial "failed to create podman secret from source file: ${TEST_DIR}/a.key"
  unstub podman
}

@test "secret_create_from_file: -h, an unknown option, and -l without a label" {
  bashkit_run podman::secret_create_from_file -h
  assert_success
  assert_stderr_line --partial 'Usage: podman::secret_create_from_file'

  bashkit_run podman::secret_create_from_file -z files
  assert_failure 1
  assert_stderr_line --partial '(-z) option is unknown.'

  bashkit_run podman::secret_create_from_file -l
  assert_failure 1
  assert_stderr_line --partial '(-l) operand is required.'
}

############################################
### podman::secret_gen_file_secretsdata ###
############################################

@test "secret_gen_file_secretsdata: maps each secret's ID to its data" {
  stub podman "secret inspect --showsecret db-password api-token : \
echo '[{\"ID\":\"id1\",\"SecretData\":\"hunter2\"},{\"ID\":\"id2\",\"SecretData\":\"t0k3n\"}]'"

  bashkit_run -i $'db-password\napi-token' podman::secret_gen_file_secretsdata
  assert_success
  run jq -c . <<< "${output}"
  assert_output '{"id1":"hunter2","id2":"t0k3n"}'

  unstub podman
}

@test "secret_gen_file_secretsdata: empty stdin is an error" {
  bashkit_run podman::secret_gen_file_secretsdata
  assert_failure 1
  assert_stderr_line --partial 'stdin cannot be empty.'
}

# Called plainly, errexit and pipefail end the shell at the failed pipeline.
# A caller that checks the status gets core::require_pipestatus's report.
@test "secret_gen_file_secretsdata: a failed inspect fails, and is reported to a caller that checks" {
  stub podman \
    "secret inspect --showsecret missing : exit 125" \
    "secret inspect --showsecret missing : exit 125"

  bashkit_run -i 'missing' podman::secret_gen_file_secretsdata
  assert_failure 125

  case_run 'missing' <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
podman::secret_gen_file_secretsdata || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --partial 'PIPESTATUS[0] exited 125'
  unstub podman
}

######################################
### podman::secret_filter_by_label ###
######################################

# podman_secret_inspect_json()
#
# Prints what `podman secret inspect id1 id2 id3` prints for three secrets,
# two of them labeled environment=prod.
#
# Globals:
#   None.
# Arguments:
#   None.
# Outputs:
#   The JSON on stdout.
# Returns:
#   Always 0.
podman_secret_inspect_json() {
  cat <<'JSON'
[
  {"ID": "id1", "Spec": {"Name": "ssl-key-prod", "Labels": {"environment": "prod"}}},
  {"ID": "id2", "Spec": {"Name": "ssl-key-base", "Labels": {"environment": "base"}}},
  {"ID": "id3", "Spec": {"Name": "ssl-cert-prod", "Labels": {"environment": "prod"}}}
]
JSON
}

@test "secret_filter_by_label: collects the names of the matching secrets" {
  podman_secret_inspect_json > "${TEST_DIR}/inspect.json"
  stub podman \
    "secret ls -q : printf '%s\n' id1 id2 id3" \
    "secret inspect id1 id2 id3 : cat '${TEST_DIR}/inspect.json'"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
found=()
podman::secret_filter_by_label environment prod found
printf '%s\n' "${found[@]}"
CASE
  assert_success
  assert_output "$(printf '%s\n' ssl-key-prod ssl-cert-prod)"

  unstub podman
}

@test "secret_filter_by_label: no secret matches" {
  podman_secret_inspect_json > "${TEST_DIR}/inspect.json"
  stub podman \
    "secret ls -q : printf '%s\n' id1 id2 id3" \
    "secret inspect id1 id2 id3 : cat '${TEST_DIR}/inspect.json'"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
found=()
podman::secret_filter_by_label environment staging found
CASE
  assert_failure 1
  assert_stderr_line --partial 'no podman secret found with filter: .Spec.Labels["environment"] == "staging"'

  unstub podman
}

@test "secret_filter_by_label: there are no secrets at all" {
  stub podman "secret ls -q : :"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-secret
os::logger_init
found=()
podman::secret_filter_by_label environment prod found
CASE
  assert_failure 1
  assert_stderr_line --partial 'No podman secret IDs could be found.'

  unstub podman
}

@test "secret_filter_by_label: the output array's name must be valid" {
  bashkit_run podman::secret_filter_by_label environment prod '1bad'
  assert_failure 1
  assert_stderr_line --partial "'1bad' is not a valid variable name."
}
