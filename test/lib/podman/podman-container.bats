#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/podman/podman-container.sh. podman is mocked
# with bats-mock.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports podman/podman-container
}

teardown() {
  common_teardown
}

@test "container: runs podman in a container that shares the host's storage" {
  stub podman "$(stub_args_plan 'run' run 'echo nested')"
  bashkit_run podman::container secret ls --format '{{.Name}}'
  assert_success
  assert_output 'nested'

  assert_stub_args run run --rm -i --user=podman \
    --security-opt=label=disable \
    --volume=graphroot-user-podman:/home/podman/.local/share/containers/storage:Z \
    registry.redhat.io/ubi10/podman:latest \
    podman secret ls --format '{{.Name}}'
  unstub podman
}

@test "container: passes on the nested podman's status" {
  stub podman "run : exit 3"
  bashkit_run podman::container ps
  assert_failure 3
  unstub podman
}
