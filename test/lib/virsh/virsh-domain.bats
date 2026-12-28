#!/usr/bin/env bats
#
# Tests for local/lib/bashkit/virsh/virsh-domain.sh. virsh is mocked with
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
  bashkit_imports virsh/virsh-domain
}

teardown() {
  common_teardown
}

# passes_through(function subcommand operand)
#
# Checks that <function> <operand> runs `virsh <subcommand> <operand>`, prints
# what virsh prints, and returns virsh's status; and that the operand is
# required.
#
# Globals:
#   None.
# Arguments:
#   $1   The wrapper, e.g. virsh::domain_start.
#   $2   The virsh subcommand it runs, e.g. start.
#   $3   The operand to pass, e.g. a domain name.
# Outputs:
#   None; fails the test on error.
# Returns:
#   0 if every check passes.
passes_through() {
  local -r function="$1"
  local -r subcommand="$2"
  local -r operand="$3"

  stub virsh \
    "${subcommand} ${operand} : echo 'virsh ${subcommand} ran'" \
    "${subcommand} ${operand} : exit 3"

  bashkit_run "${function}" "${operand}"
  assert_success
  assert_output "virsh ${subcommand} ran"

  bashkit_run "${function}" "${operand}"
  assert_failure 3

  bashkit_run "${function}"
  assert_failure 1
  # shellcheck disable=SC2016  # $1 is literal text in the message
  assert_stderr_line --partial '$1 operand is required.'

  unstub virsh
}

while read -r wrapper subcommand operand; do
  bats_test_function \
    --description "${wrapper#virsh::}: runs virsh ${subcommand}" \
    -- passes_through "${wrapper}" "${subcommand}" "${operand}"
done <<'WRAPPERS'
virsh::domain_define define domain.xml
virsh::domain_undefine undefine vm1
virsh::domain_create create /dev/stdin
virsh::domain_start start vm1
virsh::domain_destroy destroy vm1
virsh::domain_autostart autostart vm1
WRAPPERS

@test "domain_is_defined: answers from virsh dominfo, and prints nothing" {
  stub virsh \
    "dominfo vm1 : echo 'Name: vm1'" \
    "dominfo vm2 : echo 'error: failed to get domain' >&2; exit 1"

  bashkit_run virsh::domain_is_defined vm1
  assert_success
  assert_output ''
  refute_stderr

  bashkit_run virsh::domain_is_defined vm2
  assert_failure 1
  assert_output ''
  refute_stderr

  unstub virsh
}

@test "domain_is_active: true only when the state is running" {
  stub virsh \
    "domstate vm1 : echo running" \
    "domstate vm1 : echo 'shut off'" \
    "domstate vm1 : echo 'error: failed to get domain' >&2; exit 1"

  bashkit_run virsh::domain_is_active vm1
  assert_success
  refute_stderr

  bashkit_run virsh::domain_is_active vm1
  assert_failure 1

  bashkit_run virsh::domain_is_active vm1
  assert_failure
  refute_stderr

  unstub virsh
}
