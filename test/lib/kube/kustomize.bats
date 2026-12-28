#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/kube/kustomize.sh. kustomize and kubectl are
# mocked with bats-mock.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports kube/kustomize
  mkdir -p "${TEST_DIR}/overlay"
}

teardown() {
  common_teardown
}

@test "kustomize_build: prints the manifests, and keeps kustomize's warnings on stderr" {
  stub kustomize "build ${TEST_DIR}/overlay : echo 'kind: ConfigMap'; echo 'Warning: deprecated field' >&2"

  bashkit_run kube::kustomize_build "${TEST_DIR}/overlay"
  assert_success
  assert_output 'kind: ConfigMap'
  # assert_stderr_line --index 0 "[INFO] kustomize build ${TEST_DIR}/overlay"
  assert_stderr_line --index 0 "[INFO] 'kustomize' 'build' '${TEST_DIR}/overlay'"
  assert_stderr_line --index 1 'Warning: deprecated field'

  unstub kustomize
}

@test "kustomize_build: passes on kustomize's status" {
  stub kustomize "build ${TEST_DIR}/overlay : exit 1"
  bashkit_run kube::kustomize_build "${TEST_DIR}/overlay"
  assert_failure 1
  unstub kustomize
}

@test "kustomize_build: a directory that doesn't exist" {
  bashkit_run kube::kustomize_build "${TEST_DIR}/missing"
  assert_failure 1
  assert_stderr_line --partial "directory not found: ${TEST_DIR}/missing"
}

@test "kustomize_build: the directory is required" {
  bashkit_run kube::kustomize_build
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'
}

@test "kustomize_build_apply: applies what kustomize builds" {
  stub kustomize "build ${TEST_DIR}/overlay : echo 'kind: ConfigMap'"
  stub kubectl "apply -f - : cat > '${TEST_DIR}/applied.yaml'; echo 'configmap/app created'"

  bashkit_run kube::kustomize_build_apply "${TEST_DIR}/overlay"
  assert_success
  assert_file_contains "${TEST_DIR}/applied.yaml" '^kind: ConfigMap$'
  assert_stderr_line '[INFO] configmap/app created'

  unstub kubectl
  unstub kustomize
}

@test "kustomize_build_apply: a failed build is reported to a caller that checks" {
  stub kustomize "build ${TEST_DIR}/overlay : exit 1"
  stub kubectl "apply -f - : cat > /dev/null"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import kube/kustomize
os::logger_init
kube::kustomize_build_apply "${TEST_DIR}/overlay" || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --partial 'PIPESTATUS[0] exited 1'

  unstub kubectl
  unstub kustomize
}
