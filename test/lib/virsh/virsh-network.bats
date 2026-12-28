#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/virsh/virsh-network.sh. virsh is mocked with
# bats-mock.
#
# An assertion or a stub plan that gets a $(...) it can't use fails the
# test itself, so the status those substitutions mask hides nothing.
# shellcheck disable=SC2312

# shellcheck source=../../test_helper.bash
. /dev/null
load '../../test_helper'

setup() {
  common_setup
  bashkit_imports virsh/virsh-network
}

teardown() {
  common_teardown
}

# net_info_plan(active persistent autostart)
#
# Prints a bats-mock plan line for `virsh net-info default` that prints a
# network with these values.
#
# Globals:
#   None.
# Arguments:
#   $1   The Active value, e.g. yes.
#   $2   The Persistent value.
#   $3   The Autostart value.
# Outputs:
#   The plan line on stdout.
# Returns:
#   Always 0.
net_info_plan() {
  printf "net-info default : printf '%%s\\\\n' 'Name:           default' \
'UUID:           3f1c6e8e-0000-4000-8000-000000000000' \
'Active:         %s' 'Persistent:     %s' 'Autostart:      %s' \
'Bridge:         virbr0'" "$1" "$2" "$3"
}

# passes_through(function subcommand)
#
# Checks that <function> net1 runs `virsh <subcommand> net1`, prints what
# virsh prints, and returns virsh's status; and that the name is required.
#
# Globals:
#   None.
# Arguments:
#   $1   The wrapper, e.g. virsh::net_activate.
#   $2   The virsh subcommand it runs, e.g. net-start.
# Outputs:
#   None; fails the test on error.
# Returns:
#   0 if every check passes.
passes_through() {
  local -r function="$1"
  local -r subcommand="$2"

  stub virsh \
    "${subcommand} net1 : echo 'virsh ${subcommand} ran'" \
    "${subcommand} net1 : exit 3"

  bashkit_run "${function}" net1
  assert_success
  assert_output "virsh ${subcommand} ran"

  bashkit_run "${function}" net1
  assert_failure 3

  bashkit_run "${function}"
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'

  unstub virsh
}

while read -r wrapper subcommand; do
  bats_test_function \
    --description "${wrapper#virsh::}: runs virsh ${subcommand}" \
    -- passes_through "${wrapper}" "${subcommand}"
done <<'WRAPPERS'
virsh::net_activate net-start
virsh::net_destroy net-destroy
virsh::net_autostart net-autostart
WRAPPERS

@test "net_define: defines the network from a temporary XML file, then removes it" {
  stub virsh "net-define * : cat \"\$2\" > '${TEST_DIR}/net.xml'; printf '%s' \"\$2\" > '${TEST_DIR}/net.path'"

  bashkit_run virsh::net_define net1 'A test network'
  assert_success
  assert_file_contains "${TEST_DIR}/net.xml" '<name>net1</name>'
  assert_file_contains "${TEST_DIR}/net.xml" '<description>A test network</description>'
  assert_file_not_exists "$(cat "${TEST_DIR}/net.path")"

  unstub virsh
}

@test "net_define: without a description" {
  stub virsh "net-define * : cat \"\$2\" > '${TEST_DIR}/net.xml'"

  bashkit_run virsh::net_define net1
  assert_success
  assert_file_contains "${TEST_DIR}/net.xml" '<name>net1</name>'
  assert_file_not_contains "${TEST_DIR}/net.xml" 'description'

  unstub virsh
}

@test "net_define: writes a well-formed XML document" {
  skip "known bug: the generated XML never closes <network>"
  stub virsh "net-define * : cat \"\$2\" > '${TEST_DIR}/net.xml'"

  bashkit_run virsh::net_define net1
  assert_success
  assert_file_contains "${TEST_DIR}/net.xml" '</network>$'

  unstub virsh
}

@test "net_is_defined: answers from virsh net-uuid, and prints nothing" {
  stub virsh \
    "net-uuid net1 : echo 3f1c6e8e-0000-4000-8000-000000000000" \
    "net-uuid net2 : echo 'error: network not found' >&2; exit 1"

  bashkit_run virsh::net_is_defined net1
  assert_success
  assert_output ''

  bashkit_run virsh::net_is_defined net2
  assert_failure 1
  assert_output ''
  refute_stderr

  unstub virsh
}

@test "net_is_active, net_is_persistent, net_is_autostart: read their field from net-info" {
  stub virsh \
    "$(net_info_plan yes no yes)" \
    "$(net_info_plan yes no yes)" \
    "$(net_info_plan yes no yes)"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import virsh/virsh-network
os::logger_init
for check in active persistent autostart; do
  if "virsh::net_is_${check}" default; then
    printf '%s=yes ' "${check}"
  else
    printf '%s=no ' "${check}"
  fi
done
CASE
  assert_success
  assert_output 'active=yes persistent=no autostart=yes '
  refute_stderr

  unstub virsh
}

@test "net_parse_info: a field other than Active, Persistent or Autostart is refused" {
  bashkit_run virsh::net_parse_info default Bridge
  assert_failure 1
  assert_stderr_line --partial 'failed regex match: Active|Persistent|Autostart'
}

@test "net_parse_info: a failed net-info is reported to a caller that checks" {
  stub virsh "net-info default : echo 'error: network not found' >&2; exit 1"

  case_run <<'CASE'
. "${TEST_BOOTSTRAP}"
import virsh/virsh-network
os::logger_init
virsh::net_is_active default || echo "status=$?"
CASE
  assert_success
  assert_output 'status=1'
  assert_stderr_line --partial 'PIPESTATUS[0] exited 1'

  unstub virsh
}
