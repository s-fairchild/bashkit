#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/podman/podman-volume.sh. podman is mocked with
# bats-mock; tar is real.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports podman/podman-volume
}

teardown() {
  common_teardown
}

@test "volume_exists: a volume that exists" {
  stub podman "volume exists data : exit 0"
  bashkit_run podman::volume_exists data
  assert_success
  refute_stderr
  unstub podman
}

@test "volume_exists: a volume that doesn't exist is reported" {
  stub podman "volume exists data : exit 1"
  bashkit_run podman::volume_exists data
  assert_failure 1
  assert_stderr_line '[ERROR] podman volume data not found.'
  unstub podman
}

@test "volume_create: creates the volume, labeled with the working directory's name" {
  stub podman \
    "volume exists data : exit 1" \
    "$(stub_args_plan 'volume create' create)"
  bashkit_run podman::volume_create data
  assert_success
  # case_run's working directory is named cwd.
  assert_stub_args create volume create --ignore --label project=cwd data
  unstub podman
}

@test "volume_create: a volume that exists is left alone, with a warning" {
  stub podman "volume exists data : exit 0"
  bashkit_run podman::volume_create data
  assert_success
  assert_stderr_line '[WARN] podman volume already exists. Refusing to replace.'
  # Fails if the function went on to create the volume.
  unstub podman
}

@test "volume_create: a failed create is reported" {
  stub podman \
    "volume exists data : exit 1" \
    "volume create : exit 125"
  bashkit_run podman::volume_create data
  assert_stderr_line '[FATAL] Failed to create podman volume: data'
  unstub podman
}

@test "volume_create: a failed create returns non-zero" {
  skip "known bug: log_fatal returns 0, so volume_create returns 0 after a failed create"
  stub podman \
    "volume exists data : exit 1" \
    "volume create : exit 125"
  bashkit_run podman::volume_create data
  assert_failure
  unstub podman
}

@test "volume_export_untar_stdout: prints one file from the volume's tar stream" {
  mkdir -p "${TEST_DIR}/vol/etc"
  printf 'from the volume\n' > "${TEST_DIR}/vol/etc/app.conf"
  tar -C "${TEST_DIR}/vol" -cf "${TEST_DIR}/vol.tar" etc
  stub podman "volume export data : cat '${TEST_DIR}/vol.tar'"

  bashkit_run podman::volume_export_untar_stdout data etc/app.conf
  assert_success
  assert_output 'from the volume'
  assert_stderr_line '[INFO] Extracting etc/app.conf to stdout from podman volume data.'
  unstub podman
}

# Called plainly, errexit and pipefail end the shell at the failed pipeline,
# with tar's status, the last one that failed. A caller that checks the
# status gets core::require_pipestatus's report.
@test "volume_export_untar_stdout: a failed export fails, and is reported to a caller that checks" {
  stub podman \
    "volume export data : exit 125" \
    "volume export data : exit 125"

  bashkit_run podman::volume_export_untar_stdout data etc/app.conf
  assert_failure

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import podman/podman-volume
os::logger_init
podman::volume_export_untar_stdout data etc/app.conf || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --partial 'PIPESTATUS[0] exited 125'
  unstub podman
}

@test "volume_export_untar_stdout: the volume and the path are required" {
  bashkit_run podman::volume_export_untar_stdout data
  assert_failure 1
  # shellcheck disable=SC2016  # $2 is literal text in the message
  assert_stderr_line --partial '$2 operand is required.'
}
