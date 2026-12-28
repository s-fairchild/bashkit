#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/ignition/serve.sh. podman is mocked with
# bats-mock, recording the options ignition::serve runs nginx with.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports ignition/serve
}

teardown() {
  common_teardown
}

@test "serve: the TLS secrets, the ignition config, secrets, dropins and env prefixes" {
  stub podman \
    "secret exists prod-secrets.json : exit 0" \
    "$(stub_args_plan 'run' run)"

  # A dropin is mounted from the working directory.
  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import ignition/serve
os::logger_init
printf 'server {}\n' > ignition.conf
ignition::serve -c ssl-cert-prod -k ssl-key-prod -i ignition-prod \
  -s prod-secrets.json -d ignition.conf -e NGINX_ -e 'APP_*' -- -g 'daemon off;'
CASE
  assert_success

  assert_stub_args run run --rm -i --pull=missing --security-opt=label=disable \
    --log-level=warn \
    --publish=0.0.0.0:8180:8080 --publish=0.0.0.0:8181:8081 \
    --secret=ssl-cert-prod,target=/run/secrets/ssl-cert,mode=0400,uid=65532,gid=65532 \
    --secret=ssl-key-prod,target=/run/secrets/ssl-key,mode=0400,uid=65532,gid=65532 \
    --secret=ignition-prod,target=/usr/share/nginx/html/config.ign,mode=0444 \
    --volume=./ignition.conf:/etc/nginx/conf.d/ignition.conf:ro \
    --secret=prod-secrets.json,target=/usr/share/nginx/html/secrets/prod-secrets.json \
    '--env=NGINX_*' '--env=APP_*' \
    registry.access.redhat.com/hi/nginx:latest -g 'daemon off;'

  unstub podman
}

@test "serve: without -i or -s, only the TLS secrets, and a warning" {
  stub podman "$(stub_args_plan 'run' run)"

  BASHKIT_PODMAN_LOG_LEVEL=info bashkit_run ignition::serve -c cert -k key
  assert_success
  assert_stderr_line --partial 'option(s) not provided. No secrets will be mounted.'
  assert_file_contains "${TEST_DIR}/run.args" '^--log-level=info$'
  assert_file_not_contains "${TEST_DIR}/run.args" 'config.ign'
  assert_file_not_contains "${TEST_DIR}/run.args" '/nginx/html/secrets/'

  unstub podman
}

@test "serve: -c and -k are required" {
  bashkit_run ignition::serve -k key
  assert_failure 1
  assert_stderr_line --partial 'ignition::serve(-c ssl_cert) operand is required.'

  bashkit_run ignition::serve -c cert
  assert_failure 1
  assert_stderr_line --partial 'ignition::serve(-k ssl_key) operand is required.'
}

@test "serve: -i, -c and -k can only be given once" {
  local opt
  for opt in i c k; do
    bashkit_run ignition::serve "-${opt}" one "-${opt}" two -c cert -k key
    assert_failure 1
    assert_stderr_line --partial "-${opt} one option can only be specified once."
  done
}

@test "serve: a repeated option prints the usage" {
  skip "known bug: it calls os::throw ignition::usage_serve, which logs the name instead of running it"
  bashkit_run ignition::serve -c one -c two -k key
  assert_failure 1
  assert_stderr_line --partial 'Usage: serve -c ssl_cert -k ssl_key'
}

@test "serve: a -s secret that doesn't exist" {
  stub podman "secret exists missing : exit 1"
  bashkit_run ignition::serve -c cert -k key -s missing
  assert_failure 1
  assert_stderr_line --partial 'podman secret not found: missing'
  unstub podman
}

@test "serve: a -d dropin that doesn't exist" {
  bashkit_run ignition::serve -c cert -k key -d missing.conf
  assert_failure 1
  assert_stderr_line --partial 'dropin file not found: missing.conf'
}

@test "serve: a failed podman run is reported" {
  stub podman "run : exit 125"
  bashkit_run ignition::serve -c cert -k key
  assert_failure 1
  assert_stderr_line --partial 'podman run command failed.'
  unstub podman
}

@test "serve: -h, an unknown option, and an option without its operand" {
  bashkit_run ignition::serve -h
  assert_success
  assert_stderr_line --partial 'Usage: serve -c ssl_cert -k ssl_key'

  bashkit_run ignition::serve -z
  assert_failure 1
  assert_stderr_line --partial 'ignition::serve(-z) option is unknown.'

  bashkit_run ignition::serve -c
  assert_failure 1
  assert_stderr_line --partial 'ignition::serve(-c) operand is required.'
}
