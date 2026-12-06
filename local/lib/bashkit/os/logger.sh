# shellcheck shell=bash
#
# Locates, sources, and initializes the external bash-logger library
# (bash-logger/logging.sh) for bashkit libraries and wrappers through
# os::logger_init, using the private helpers os::_logger_source,
# os::_logger_config_path, and os::_logger_log_file_path.
#
# Everything here runs before the logger exists, so nothing here calls the
# logging API or logs an entry line. Errors are reported with os::throw
# (os/exceptions.sh), which writes to stderr until bash-logger is loaded.
# The only other dependency is core/boolean-utils.sh (os::logger_init reads
# BASHKIT_VERBOSE and BASHKIT_QUIET with it), which follows the same rule.
# Don't add others, since core/contract-utils.sh imports this file.

# shellcheck source=exceptions.sh
. /dev/null
import os/exceptions.sh
# shellcheck source=../core/boolean-utils.sh
. /dev/null
import core/boolean-utils.sh

# os::_logger_source()
#
# Private; os::logger_init calls it. Sources bash-logger's logging.sh from
# the first location that has a readable copy, in priority order:
#
#   1. bashkit's vendored submodule: <bashkit>/vendor/bash-logger/logging.sh
#   2. A copy vendored beside bashkit: <bashkit>/../bash-logger/logging.sh
#   3. The user install:    ~/.local/lib/bash-logger/logging.sh
#   4. The local install:   /usr/local/lib/bash-logger/logging.sh
#   5. The system install:  /usr/lib/bash-logger/logging.sh
#
# Does nothing if the logger is already loaded (`init_logger` is defined), so
# a consumer that loaded its own copy keeps it. Only sources the file; call
# os::logger_init (or `init_logger`) afterwards to initialize it.
#
# Globals:
#   HOME   Optional. Read for the user install path.
# Arguments:
#   None.
# Outputs:
#   An error and stack trace to stderr, listing every searched path, if none
#   has the logger.
# Returns:
#   0 if the logger is loaded or was sourced; 1 if no copy was found;
#   otherwise the status of sourcing logging.sh.
os::_logger_source() {
  declare -f init_logger >/dev/null 2>&1 && return 0

  # In the order listed above. The first two are relative to this file
  # (<bashkit>/local/lib/bashkit/os/); inside a function, BASH_SOURCE[0]
  # is the file the function was defined in.
  local -ra lib_paths=(
    # bashkit's own submodule: <bashkit>/vendor/bash-logger/
    "${BASH_SOURCE[0]%/*}/../../../../vendor/bash-logger/logging.sh"
    # A copy vendored beside bashkit: <bashkit>/../bash-logger/ (e.g. forge's
    # hack/vendor/bash-logger/ next to hack/vendor/bashkit/)
    "${BASH_SOURCE[0]%/*}/../../../../../bash-logger/logging.sh"
    "${HOME:-}/.local/lib/bash-logger/logging.sh"
    "/usr/local/lib/bash-logger/logging.sh"
    "/usr/lib/bash-logger/logging.sh"
  )

  local candidate
  for candidate in "${lib_paths[@]}"; do
    if [[ -f "${candidate}" && -r "${candidate}" ]]; then
      # logging.sh assigns its globals without `declare`, so sourcing it
      # from inside this function still defines them globally.
      #
      # Which copy is found depends on where bash-logger is installed, so
      # ShellCheck can't be pointed at one.
      #
      # shellcheck source=/dev/null
      . "${candidate}"
      return
    fi
  done

  # One message, so that the paths and the stack trace are written as one
  # block. The logger isn't loaded, so os::throw writes it to stderr.
  local msg
  printf -v msg '%s\n' \
    "bash-logger/logging.sh not found. Searched:" \
    "${lib_paths[@]/#/  }" \
    "For the vendored copy, run: git submodule update --init --recursive"
  readonly msg
  os::throw "${msg%$'\n'}" || return
}

# os::_logger_env_is_valid(name)
#
# Private. Tests whether <name> can be used as an environment name
# (BASHKIT_ENV). The name becomes part of a file name (logging-<name>.conf,
# <name>.log), so `/` and `..` are rejected: it must not be able to point
# outside the directory that file belongs in.
#
# Globals:
#   None.
# Arguments:
#   $1   The environment name.
# Outputs:
#   None.
# Returns:
#   0 if <name> is letters, digits, `.`, `_`, and `-` only, doesn't start
#   with `.` or `-`, and holds no `..`; 1 otherwise.
os::_logger_env_is_valid() {
  local -r name="${1:-}"
  local -r regex='^[A-Za-z0-9_][A-Za-z0-9._-]*$'

  [[ "${name}" =~ ${regex} && "${name}" != *..* ]]
}

# os::_logger_config_path()
#
# Private; os::logger_init calls it. Chooses a bash-logger config file
# (`init_logger --config`) from the environment and prints its path. The
# first match wins:
#
#   1. BASHKIT_LOG_CONFIG is set: that file. It must exist.
#   2. BASHKIT_ENV is set (e.g. dev, test, ci, staging, prod):
#      logging-${BASHKIT_ENV}.conf from the config directories below. One
#      of them must have it.
#   3. Neither is set: logging.conf from the config directories below, if
#      one has it.
#
# The config directories are searched in this order, so a file in an
# earlier one overrides the same file in a later one:
#
#   1. BASHKIT_LOG_CONFIG_DIR, if set (e.g. a consumer repo's own configs)
#   2. <bashkit>/.bashkit, the configs in this bashkit checkout
#   3. <bashkit>/../../etc/bashkit (e.g. forge's hack/etc/bashkit)
#   4. ${XDG_CONFIG_HOME:-~/.config}/bashkit (user; `make install` copies
#      .bashkit/ here)
#   5. /usr/local/etc/bashkit (local system)
#   6. /etc/bashkit (system)
#
# Prints nothing and succeeds when no config applies, so the caller falls
# back to bash-logger's defaults.
#
# Globals:
#   BASHKIT_LOG_CONFIG       Optional. Explicit path to a config file.
#   BASHKIT_ENV              Optional. Environment name; letters, digits,
#                            `.`, `_`, and `-` only.
#   BASHKIT_LOG_CONFIG_DIR   Optional. A directory searched before the
#                            defaults.
# Arguments:
#   None.
# Outputs:
#   The config file's path on stdout, if one applies. An error and stack
#   trace to stderr if BASHKIT_LOG_CONFIG or BASHKIT_ENV names a config that
#   can't be used.
# Returns:
#   1 if BASHKIT_LOG_CONFIG or BASHKIT_ENV names a config that can't be
#   used; 0 otherwise.
os::_logger_config_path() {
  local -r explicit_config="${BASHKIT_LOG_CONFIG:-}"

  if [[ -n "${explicit_config}" ]]; then
    if [[ -r "${explicit_config}" ]]; then
      printf '%s\n' "${explicit_config}"
      return 0
    fi

    os::throw "BASHKIT_LOG_CONFIG is not a readable file: ${explicit_config}" \
      || return
  fi

  # In the order listed above. The two after BASHKIT_LOG_CONFIG_DIR are
  # relative to this file (<bashkit>/local/lib/bashkit/os/), so a checkout
  # or vendored copy uses its own configs. Installed copies have neither and
  # fall through to the user and system directories.
  local -a config_dirs=()
  if [[ -n "${BASHKIT_LOG_CONFIG_DIR:-}" ]]; then
    config_dirs+=("${BASHKIT_LOG_CONFIG_DIR}")
  fi
  config_dirs+=(
    # bashkit's own configs: <bashkit>/.bashkit/
    "${BASH_SOURCE[0]%/*}/../../../../.bashkit"
    # A consumer's configs two levels above bashkit: <bashkit>/../../etc/bashkit/
    # (e.g. forge's hack/etc/bashkit/ for hack/vendor/bashkit/)
    "${BASH_SOURCE[0]%/*}/../../../../../../etc/bashkit"
    "${XDG_CONFIG_HOME:-${HOME:-}/.config}/bashkit"
    "/usr/local/etc/bashkit"
    "/etc/bashkit"
  )
  readonly config_dirs

  local -r _env="${BASHKIT_ENV:-}"
  local conf="logging.conf"
  if [[ -n "${_env}" ]]; then
    # So that BASHKIT_ENV can't point outside the config dirs.
    if ! os::_logger_env_is_valid "${_env}"; then
      os::throw "BASHKIT_ENV is not a valid environment name: ${_env}" \
        || return
    fi
    conf="logging-${_env}.conf"
  fi
  readonly conf

  local dir conf_file=""
  for dir in "${config_dirs[@]}"; do
    conf_file="${dir}/${conf}"
    if [[ -r "${conf_file}" ]]; then
      printf '%s\n' "${conf_file}"
      return 0
    fi
  done

  if [[ -n "${_env}" ]]; then
    # One message, so that the directories and the stack trace are written
    # as one block.
    local msg
    printf -v msg '%s\n' \
      "BASHKIT_ENV=${_env}: ${conf} not found. Searched:" \
      "${config_dirs[@]/#/  }"
    readonly msg
    os::throw "${msg%$'\n'}" || return
  fi
}

# os::_logger_log_file_path()
#
# Private; os::logger_init calls it. Chooses the file that log lines are
# also written to (`init_logger --log`) from the environment and prints its
# path. The first match wins:
#
#   1. BASHKIT_LOG_FILE is set: that file.
#   2. BASHKIT_LOG_DIR is set: ${BASHKIT_ENV}.log in that directory, or
#      bashkit.log when BASHKIT_ENV isn't set.
#
# The file name is put together here, each time a script starts, and not
# where BASHKIT_LOG_DIR is exported. An .envrc is evaluated once, when
# direnv loads it, so a file name built there would still be the old one
# under `BASHKIT_ENV=test ./script`.
#
# Prints nothing and succeeds when neither variable is set, so that nothing
# is logged to a file.
#
# Globals:
#   BASHKIT_LOG_FILE   Optional. Explicit path to the log file.
#   BASHKIT_LOG_DIR    Optional. The directory of the per-environment log
#                      files.
#   BASHKIT_ENV        Optional. Environment name; see
#                      os::_logger_env_is_valid.
# Arguments:
#   None.
# Outputs:
#   The log file's path on stdout, if one applies. An error and stack trace
#   to stderr if BASHKIT_ENV can't be used in a file name.
# Returns:
#   1 if BASHKIT_LOG_DIR is used and BASHKIT_ENV isn't a valid environment
#   name; 0 otherwise.
os::_logger_log_file_path() {
  if [[ -n "${BASHKIT_LOG_FILE:-}" ]]; then
    printf '%s\n' "${BASHKIT_LOG_FILE}"
    return 0
  fi

  local -r dir="${BASHKIT_LOG_DIR:-}"
  [[ -n "${dir}" ]] || return 0

  local -r _env="${BASHKIT_ENV:-}"
  if [[ -n "${_env}" ]] && ! os::_logger_env_is_valid "${_env}"; then
    os::throw "BASHKIT_ENV is not a valid environment name: ${_env}" \
      || return
  fi

  printf '%s\n' "${dir%/}/${_env:-bashkit}.log"
}

# os::logger_init([init_logger options...])
#
# Loads and initializes bash-logger for a bashkit file, unless the logger is
# already loaded; a consumer that loaded it keeps its own setup. Checks the
# environment first, so a bad value fails before anything is sourced and a
# later call can try again. Then sources the logger with
# os::_logger_source and calls `init_logger` with, in this order:
#
#   - `--verbose`, when BASHKIT_VERBOSE is true (see core::bool_is_true);
#   - `--quiet`, when BASHKIT_QUIET is true;
#   - `--level "${BASHKIT_LEVEL}"`, when BASHKIT_LEVEL is set. `--verbose`
#     also sets the level (to DEBUG), so BASHKIT_LEVEL wins over it;
#   - `--config <file>`, when os::_logger_config_path picks one;
#   - `--log <file>`, when os::_logger_log_file_path picks one:
#     BASHKIT_LOG_FILE, or ${BASHKIT_ENV}.log in BASHKIT_LOG_DIR. A config
#     file's `log_file` must be an absolute path, so a per-checkout path
#     (like the directory bashkit's .envrc sets) has to come from the
#     environment;
#   - `--name <file>`, the basename of the file that called this function;
#   - `--stderr-level DEBUG`, so log lines never end up in a caller's
#     `$(...)` capture;
#   - the operands, passed through (e.g. `--name "$(basename "$0")"`).
#
# bash-logger reads the config file first and then applies the other options
# in order, so each option overrides the config file and any earlier option.
# The config can't change anything set here, and an operand overrides all of
# it.
#
# Globals:
#   BASHKIT_VERBOSE    Optional. A boolean (true/false, yes/no, on/off, 1/0,
#                      any case); true logs at DEBUG. Defaults to false.
#   BASHKIT_QUIET      Optional. A boolean; true turns off console output.
#                      Defaults to false.
#   BASHKIT_LEVEL      Optional. A bash-logger level name or number (e.g.
#                      DEBUG, INFO, WARN). bash-logger uses INFO for a value
#                      it doesn't recognize.
#   BASHKIT_LOG_FILE   Optional. File to also write log lines to;
#                      bash-logger creates its directory if needed.
#   BASHKIT_LOG_DIR    Optional. Without BASHKIT_LOG_FILE, the directory to
#                      write ${BASHKIT_ENV}.log in.
#   See also os::_logger_source, os::_logger_config_path, and
#   os::_logger_log_file_path.
# Arguments:
#   $@   Optional. Extra options for `init_logger`.
# Outputs:
#   An error and stack trace to stderr if BASHKIT_VERBOSE or BASHKIT_QUIET
#   isn't a boolean, if BASHKIT_ENV isn't a valid environment name, or if
#   the logger or a requested config can't be found.
#   Whatever `init_logger` writes.
# Returns:
#   0 if the logger was already loaded; 1 if BASHKIT_VERBOSE or BASHKIT_QUIET
#   isn't a boolean; otherwise the first non-zero status of
#   os::_logger_config_path, os::_logger_log_file_path,
#   os::_logger_source, or `init_logger`.
os::logger_init() {
  # A logger that is already loaded keeps its own setup, so the first call
  # configures it and every later call does nothing.
  if declare -f init_logger >/dev/null 2>&1; then
    return 0
  fi

  unset LOG_FILE USE_COLORS LOG_FORMAT \
    CURRENT_LOG_LEVEL LOG_STDERR_LEVEL \
    SCRIPT_NAME USE_JOURNAL

  local -r verbose="${BASHKIT_VERBOSE:-${__BASHKIT_CORE_BOOLEAN_FALSE}}"
  local -r quiet="${BASHKIT_QUIET:-${__BASHKIT_CORE_BOOLEAN_FALSE}}"
  local -r level="${BASHKIT_LEVEL:-}"
  # BASH_SOURCE[1] is unset when this is called from an interactive shell.
  local -r caller="${BASH_SOURCE[1]:-${0}}"

  local invalid=""
  core::bool_is_valid "${verbose}" || invalid+=" BASHKIT_VERBOSE=${verbose}"
  core::bool_is_valid "${quiet}" || invalid+=" BASHKIT_QUIET=${quiet}"
  readonly invalid
  if [[ -n "${invalid}" ]]; then
    os::throw "expected true/false, yes/no, on/off, or 1/0: ${invalid# }" \
      || return
  fi

  # Reports its own errors, with a stack trace.
  local config
  config="$(os::_logger_config_path)" || return
  readonly config

  local log_file
  log_file="$(os::_logger_log_file_path)" || return
  readonly log_file

  os::_logger_source || return

  local -a options=()
  # Both values were checked above, so these can't return the invalid status.
  if core::bool_is_true "${verbose}"; then
    options+=("--verbose")
  fi
  if core::bool_is_true "${quiet}"; then
    options+=("--quiet")
  fi
  # After --verbose, so BASHKIT_LEVEL wins over the DEBUG level it sets.
  [[ -n "${level}" ]] && options+=("--level" "${level}")
  [[ -n "${config}" ]] && options+=("--config" "${config}")
  [[ -n "${log_file}" ]] && options+=("--log" "${log_file}")
  options+=(
    "--name" "${caller##*/}"
    "--stderr-level" "DEBUG"
    "$@"
  )
  readonly options

  init_logger "${options[@]}" || return
  log_debug "${FUNCNAME[0]}(): init_logger(${options[*]})" 1>&2
}
