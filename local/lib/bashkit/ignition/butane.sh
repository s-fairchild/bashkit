# Runs the butane CLI in a container: compiles a butane (.bu) config to Ignition JSON.
#
# shellcheck shell=bash

# shellcheck source=../core/contract-utils.sh
. /dev/null
import core/contract-utils.sh
# shellcheck source=../os/logger.sh
. /dev/null
import os/logger.sh

# TODO update name to __BASHKIT_LIB_IGNITION_BUTANE_CONTAINER_WORKDIR
[[ -v __BASHKIT_LIB_BUTANE_CONTAINER_WORKDIR ]] \
  || readonly __BASHKIT_LIB_BUTANE_CONTAINER_WORKDIR="/data"

# TODO update name to __BASHKIT_LIB_IGNITION_BUTANE_CONTAINER_IMAGE
[[ -v __BASHKIT_LIB_BUTANE_CONTAINER_IMAGE ]] \
  || readonly __BASHKIT_LIB_BUTANE_CONTAINER_IMAGE="quay.io/coreos/butane:release"

# Referenced by multiple scripts in forge.
[[ -v __BASHKIT_LIB_BUTANE_IGNITION_PAYLOAD_SECRET_NAME_PREFIX ]] \
  || readonly __BASHKIT_LIB_BUTANE_IGNITION_PAYLOAD_SECRET_NAME_PREFIX="ignition-payload-"

ignition::usage_butane() {
  cat <<USAGE >&2
Usage: butane [-s secret]... [-m dir] [-h] [butane_arg...]

Runs butane in a container with image quay.io/coreos/butane:release.

Options:
  -s secret  podman secret spec passed verbatim to \`podman run --secret\`
             (e.g. "my-key,type=mount,target=/data/files/secrets/my-key").
             May be specified multiple times.
  -m dir     Host directory bind-mounted read-only at the container workdir.
  -h         Print this usage message and exit.

Remaining arguments are passed through to the butane container.

Environment:
  BASHKIT_PODMAN_LOG_LEVEL  podman run log level. (default: warn)
USAGE
}

# butane()
#
# Runs butane in a container with image quay.io/coreos/butane:release.
#
# Globals:
#   BASHKIT_PODMAN_LOG_LEVEL  Optional. podman run log level. (default: warn)
# Arguments:
#   -s secret  podman secret spec passed verbatim to `podman run --secret`
#              (e.g. "my-key,type=mount,target=/data/files/secrets/my-key"). Repeatable.
#   -m dir     host directory bind-mounted read-only at the container workdir.
#   -h         Print usage and return 0.
#   arg...     Passed through to the butane container.
# Outputs:
#   butane's compiled ignition JSON on stdout; usage/errors on stderr.
# Returns:
#   butane's exit status; 1 on option-parsing failure or a duplicate -m.
ignition::butane() {
  # 1>&2 on every log call in this function: stdout is butane()'s return channel (its callers,
  # e.g. ignition_gen(), pass it straight through as their own compiled-JSON output), so any
  # console-level log write on stdout here would corrupt that output.
  log_debug "Starting ${FUNCNAME[0]}($(IFS=' '; echo "$*"))" 1>&2

  local -a podman_run_options=()
  local opt workdir_mount_src
  local -i OPTIND=1
  while getopts ':s:m:h' opt; do
    case "${opt}" in
      s) podman_run_options+=("--secret=${OPTARG}"); ;;
      m)
        core::is_option_arg_dup "${opt}" "${workdir_mount_src:-}" \
          || { ignition::usage_butane; return 1; }
        readonly workdir_mount_src="${OPTARG}"
        ;;
      h) ignition::usage_butane; return 0; ;;
      :)
        ignition::usage_butane
        os::throw "$(basename "${0}") -${OPTARG} operand is required." || return
        ;;
      ?)
        ignition::usage_butane
        os::throw "$(basename "${0}") -${OPTARG} option is unknown." || return
        ;;
    esac
  done
  shift $((OPTIND - 1))

  if [[ -n "${BASHKIT_PODMAN_LOG_LEVEL:-}" ]]; then
    podman_run_options+=("--log-level=${BASHKIT_PODMAN_LOG_LEVEL}")
  fi

  if [[ -n "${workdir_mount_src:-}" ]]; then
    if [[ ! -d "${workdir_mount_src}" ]]; then
      os::throw "directory not found: ${workdir_mount_src}" || return
    fi

    local mount_options
    mount_options="type=bind,src=${workdir_mount_src}"
    mount_options+=",target=${__BASHKIT_LIB_BUTANE_CONTAINER_WORKDIR}"
    mount_options+=",bind-propagation=rslave,no-dereference,ro=true"

    # workdir does not exist without a mounted directory.
    # Therefore we only include it with a mount.
    podman_run_options+=(
      "--mount=${mount_options}"
      "--workdir=${__BASHKIT_LIB_BUTANE_CONTAINER_WORKDIR}"
      "--security-opt=label=disable"
    )
  fi

  podman_run_options+=(
    "-i"
    "--rm"
    "--env='BU_*'"
    "--env='BUTANE_*'"
    "--network=none"
  )

  # TODO create a local/bin/butane script that runs butane the same as others (i. e. yq)
  # Pass this extra information to local/bin/butane.
  local -ar _cmd=(
    "podman"
    "run"
    "${podman_run_options[@]}"
    "${__BASHKIT_LIB_BUTANE_CONTAINER_IMAGE}"
    "$@"
  )

  log_sensitive "${_cmd[*]@Q}"
  "${_cmd[@]}"
}
