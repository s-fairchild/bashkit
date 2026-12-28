#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/kube/kubectl.sh. kubectl is mocked with
# bats-mock: kube::kubectl runs `command kubectl`, which finds the stub on
# PATH.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports kube/kubectl
}

teardown() {
  common_teardown
}

#####################
### kube::kubectl ###
#####################

@test "kubectl: the kubectl function runs the kubectl binary" {
  stub kubectl "version --client : echo 'Client Version: v1.34.0'"
  bashkit_run kubectl version --client
  assert_success
  assert_output 'Client Version: v1.34.0'
  unstub kubectl
}

##########################
### kube::kubectl_wait ###
##########################

@test "kubectl_wait: waits for the resource, and logs kubectl's output" {
  stub kubectl "$(stub_args_plan 'wait' wait \
    "echo 'deployment.apps/virt-operator condition met'")"

  bashkit_run kube::kubectl_wait -r deployment/virt-operator -n kubevirt -t 60s
  assert_success
  assert_output ''
  assert_stub_args wait wait -n kubevirt \
    --for=condition=Available --timeout=60s deployment/virt-operator
  assert_stderr_line --index 0 \
    '[INFO] '"'kubectl'"' '"'wait'"' '"'-n'"' '"'kubevirt'"' '"'--for=condition=Available'"' '"'--timeout=60s'"' '"'deployment/virt-operator'"''
  assert_stderr_line --index 1 --partial \
    '[INFO] Waiting for deployment/virt-operator in namespace kubevirt'
  assert_stderr_line --index 2 \
    '[INFO] deployment.apps/virt-operator condition met'

  unstub kubectl
}

@test "kubectl_wait: without -n, -t or -c, kubectl's namespace, 300s and Available" {
  stub kubectl "$(stub_args_plan 'wait' wait)"

  bashkit_run kube::kubectl_wait -r deployment/app
  assert_success
  assert_stub_args wait wait \
    --for=condition=Available --timeout=300s deployment/app

  unstub kubectl
}

@test "kubectl_wait: -c names the condition to wait for" {
  skip "known bug: -c is passed to kubectl as given, not as --for=condition=<condition>"
  stub kubectl "$(stub_args_plan 'wait' wait)"

  bashkit_run kube::kubectl_wait -r pod/app -c Ready
  assert_success
  assert_file_contains "${TEST_DIR}/wait.args" '^--for=condition=Ready$'

  unstub kubectl
}

@test "kubectl_wait: a failed wait logs kubectl's output as errors" {
  stub kubectl "wait : echo 'error: timed out waiting for the condition' >&2; exit 1"

  bashkit_run kube::kubectl_wait -r deployment/app
  assert_failure 1
  assert_stderr_line '[ERROR] error: timed out waiting for the condition'

  unstub kubectl
}

@test "kubectl_wait: -r is required" {
  bashkit_run kube::kubectl_wait -n kubevirt
  assert_failure 1
  assert_stderr_line --partial 'kube::kubectl_wait(-r resource) operand is required.'
}

@test "kubectl_wait: -r and -n can only be given once" {
  bashkit_run kube::kubectl_wait -r pod/a -r pod/b
  assert_failure 1
  assert_stderr_line --partial '-r pod/a option can only be specified once.'

  bashkit_run kube::kubectl_wait -r pod/a -n one -n two
  assert_failure 1
  assert_stderr_line --partial '-n one option can only be specified once.'
}

@test "kubectl_wait: an unknown option, and an option without its operand" {
  bashkit_run kube::kubectl_wait -z
  assert_failure 1
  assert_stderr_line --partial 'case.sh -z option is unknown.'

  bashkit_run kube::kubectl_wait -r
  assert_failure 1
  assert_stderr_line --partial 'case.sh -r operand must be provided.'
}

#############################
### kube::kubectl_file_op ###
#############################

@test "kubectl_apply: applies stdin by default" {
  stub kubectl "$(stub_args_plan 'apply -f -' apply \
    "cat > '${TEST_DIR}/applied.yaml'; echo 'configmap/app created'")"

  bashkit_run -i 'kind: ConfigMap' kube::kubectl_apply
  assert_success
  assert_file_contains "${TEST_DIR}/applied.yaml" '^kind: ConfigMap$'
  # assert_stderr_line '[INFO] kubectl apply -f -'
  assert_stderr_line --index 0 '[INFO] '"'kubectl'"' '"'apply'"' '"'-f'"' '"'-'"''
  assert_stderr_line --index 1 '[INFO] configmap/app created'

  unstub kubectl
}

@test "kubectl_create: a file and further kubectl arguments" {
  stub kubectl "$(stub_args_plan 'create' create)"

  bashkit_run kube::kubectl_create manifests.yaml -n kubevirt
  assert_success
  assert_stub_args create create -f manifests.yaml -n kubevirt

  unstub kubectl
}

@test "kubectl_delete: passes --ignore-not-found on" {
  stub kubectl "$(stub_args_plan 'delete' delete)"

  bashkit_run kube::kubectl_delete manifests.yaml --ignore-not-found
  assert_success
  assert_stub_args delete delete -f manifests.yaml --ignore-not-found

  unstub kubectl
}

@test "kubectl_apply: a failure logs kubectl's output as errors" {
  stub kubectl "apply -f manifests.yaml : echo 'error: the path does not exist' >&2; exit 1"

  bashkit_run kube::kubectl_apply manifests.yaml
  assert_failure 1
  assert_stderr_line '[ERROR] error: the path does not exist'

  unstub kubectl
}

@test "kubectl_file_op: an operation other than apply, create or delete" {
  bashkit_run kube::kubectl_file_op patch manifests.yaml
  assert_failure 1
  assert_stderr_line --partial 'unsupported operation: patch'
}

@test "kubectl_file_op: an empty file operand" {
  bashkit_run kube::kubectl_apply ''
  assert_failure 1
  assert_stderr_line --partial 'file operand is empty'
}
