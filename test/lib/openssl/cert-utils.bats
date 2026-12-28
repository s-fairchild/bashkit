#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/openssl/cert-utils.sh, against the real
# openssl.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports core/contract-utils openssl/cert-utils
  openssl ecparam -name prime256v1 -genkey -noout -out "${TEST_DIR}/key.pem" \
    2> /dev/null
}

teardown() {
  common_teardown
}

@test "private_key_gen: a prime256v1 EC private key" {
  bashkit_run openssl::private_key_gen
  assert_success
  assert_output --partial 'BEGIN EC PRIVATE KEY'

  printf '%s\n' "${output}" > "${TEST_DIR}/new.pem"
  run openssl ec -in "${TEST_DIR}/new.pem" -noout -text
  assert_success
  assert_output --partial 'prime256v1'
}

@test "self_signed_cert_gen: the subject, and SANs from -n and -a" {
  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen \
    -c US -s Ohio -l Columbus -o Lab -n r10.example.lan -a IP:10.0.0.2
  assert_success
  assert_output --partial 'BEGIN CERTIFICATE'
  assert_stderr_line '[INFO] Generating x509 self signed certificate.'

  printf '%s\n' "${output}" > "${TEST_DIR}/cert.pem"
  run openssl x509 -in "${TEST_DIR}/cert.pem" -noout -subject -ext subjectAltName
  assert_success
  assert_output --partial 'C=US, ST=Ohio, L=Columbus, O=Lab, CN=r10.example.lan'
  # The -a names come first.
  assert_output --partial 'IP Address:10.0.0.2, DNS:r10.example.lan, DNS:*.r10.example.lan'
}

@test "self_signed_cert_gen: signed with the key from stdin" {
  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen \
    -n example.lan
  assert_success
  printf '%s\n' "${output}" > "${TEST_DIR}/cert.pem"

  local cert_key key
  cert_key="$(openssl x509 -in "${TEST_DIR}/cert.pem" -noout -pubkey)"
  key="$(openssl ec -in "${TEST_DIR}/key.pem" -pubout 2> /dev/null)"
  assert_equal "${cert_key}" "${key}"
}

@test "self_signed_cert_gen: without -n, only the -a names" {
  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen \
    -a DNS:localhost -a IP:127.0.0.1
  assert_success
  printf '%s\n' "${output}" > "${TEST_DIR}/cert.pem"

  run openssl x509 -in "${TEST_DIR}/cert.pem" -noout -ext subjectAltName
  assert_success
  assert_output --partial 'DNS:localhost, IP Address:127.0.0.1'
  refute_output --partial 'DNS:,'
}

@test "self_signed_cert_gen: -d sets how many days it is valid" {
  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen \
    -d 30 -n example.lan
  assert_success
  printf '%s\n' "${output}" > "${TEST_DIR}/cert.pem"

  # Valid in 29 days, expired in 31.
  run openssl x509 -in "${TEST_DIR}/cert.pem" -noout -checkend $(( 29 * 86400 ))
  assert_success
  run openssl x509 -in "${TEST_DIR}/cert.pem" -noout -checkend $(( 31 * 86400 ))
  assert_failure
}

@test "self_signed_cert_gen: no key on stdin is an error" {
  bashkit_run openssl::self_signed_cert_gen -n example.lan
  assert_failure 1
  assert_stderr_line --partial 'Private key must be provided via stdin.'
}

@test "self_signed_cert_gen: an unknown option, and an option without its operand" {
  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen -z
  assert_failure 1
  assert_stderr_line --partial 'Usage: openssl::self_signed_cert_gen'
  assert_stderr_line --partial '(-z) option is unknown.'

  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen -n
  assert_failure 1
  assert_stderr_line --partial '(-n) operand is required.'
}

@test "self_signed_cert_gen: -h prints the usage" {
  bashkit_run -i "$(cat "${TEST_DIR}/key.pem")" openssl::self_signed_cert_gen -h
  assert_success
  assert_output ''
  assert_stderr_line --partial 'Usage: openssl::self_signed_cert_gen'
}

@test "self_signed_cert_gen: -h doesn't need a key on stdin" {
  skip "known bug: stdin is read and checked before the options, so -h fails without a key"
  bashkit_run openssl::self_signed_cert_gen -h
  assert_success
  assert_stderr_line --partial 'Usage: openssl::self_signed_cert_gen'
}

@test "self_signed_cert_gen: a second call in the same shell reads its own options" {
  skip "known bug: OPTIND isn't local, so a second call starts where the first stopped"
  case_run <<CASE
. "\${TEST_BOOTSTRAP}"
import core/contract-utils openssl/cert-utils
os::logger_init
openssl::self_signed_cert_gen -n first.lan < '${TEST_DIR}/key.pem' > /dev/null
openssl::self_signed_cert_gen -n second.lan < '${TEST_DIR}/key.pem' \
  | openssl x509 -noout -subject
CASE
  assert_success
  assert_output --partial 'CN=second.lan'
}
