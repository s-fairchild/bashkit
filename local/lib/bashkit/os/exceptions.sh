# shellcheck shell=bash
#
# Error reporting that works with or without bash-logger loaded: os::throw,
# which reports a failure and returns non-zero, and os::print_stack_trace,
# which it writes the report with. os::_logger_entry_resolve picks the
# command a message is written with: bash-logger's log_<level> once it is
# loaded, and a stderr fallback before that.
#
# os/bk-bootstrap.sh sources this file before anything else can be imported,
# and os/logger.sh and core/boolean-utils.sh run before the logger is
# loaded, so this file imports nothing and doesn't call the logging API
# directly.

# os::_echo_stderr(message...)
#
# Private. The command os::_logger_entry_resolve returns while bash-logger
# isn't loaded, for every level but `sensitive`.
#
# Globals:
#   None.
# Arguments:
#   $@   The message; the operands are joined with spaces.
# Outputs:
#   The message to stderr.
# Returns:
#   The status of `echo`.
os::_echo_stderr() {
  echo "$*" 1>&2
}

# os::_sensitive_noop(message...)
#
# Private. The command os::_logger_entry_resolve returns for the `sensitive`
# level while bash-logger isn't loaded. Sensitive values must never reach
# the console through the stderr fallback, so it discards the message.
#
# Globals:
#   None.
# Arguments:
#   $@   The message, which is discarded.
# Outputs:
#   None.
# Returns:
#   Always 0.
os::_sensitive_noop() { return 0; }

# os::_logger_entry_resolve([level])
#
# Prints the command to log a message at <level>: `log_<level>` if
# bash-logger has defined it, otherwise os::_echo_stderr, or
# os::_sensitive_noop for the `sensitive` level, so that a sensitive value
# isn't printed while the logger isn't loaded. Pass the command a single
# message string, since bash-logger's log_* functions print only their first
# operand. Either way the line goes to stderr: the fallback writes there
# itself, and os::logger_init sets `--stderr-level DEBUG`:
#
#   local logger
#   logger="$(os::_logger_entry_resolve error)"
#   "${logger}" "message"
#
# Globals:
#   None.
# Arguments:
#   $1   Optional. The bash-logger level, e.g. debug, info, warn, error,
#        sensitive. Defaults to info.
# Outputs:
#   The command name on stdout.
# Returns:
#   Always 0.
os::_logger_entry_resolve() {
  local -r level="${1:-info}"

  local logger_out
  if declare -f "log_${level}" >/dev/null 2>&1; then
    logger_out="log_${level}"
  elif [[ "${level}" == "sensitive" ]]; then
    logger_out="os::_sensitive_noop"
  else
    logger_out="os::_echo_stderr"
  fi
  readonly logger_out

  printf "%s" "${logger_out}"
}

# os::print_stack_trace([message])
#
# Writes <message>, if given, and then the current bash call stack to
# stderr, deepest frame first, starting at this function's caller. Each
# frame reads "at FUNCNAME (BASH_SOURCE:line)", where "line" is the line in
# that frame where it called into the next-deeper frame.
#
# The lines go through bash-logger's log_error once it is loaded, and
# straight to stderr before that. They are collected first and written in a
# single write(2), so the report stays in one piece when other processes
# write to the same stderr. Pass the error as <message> instead of printing
# it separately, so it can't be separated from its trace.
#
# Globals:
#   FUNCNAME, BASH_SOURCE, BASH_LINENO
# Arguments:
#   $@   Optional. The error message; the operands are joined with spaces.
# Outputs:
#   The message and the call stack to stderr, one frame per line.
# Returns:
#   Always 0.
os::print_stack_trace() {
  local logger
  logger="$(os::_logger_entry_resolve error)"
  readonly logger

  # Only stderr is captured; fd 3 keeps stdout as it was, because
  # bash-logger's `color = auto` tests whether stdout is a terminal.
  local -i i
  local report
  {
    report="$(
      {
        if (( $# > 0 )); then
          "${logger}" "$*"
        fi
        "${logger}" "Stack trace (most recent call first):"
        for (( i = 1; i < ${#FUNCNAME[@]}; i++ )); do
          "${logger}" \
            "  at ${FUNCNAME[${i}]} (${BASH_SOURCE[${i}]:-}:${BASH_LINENO[$((i - 1))]:-})"
        done
      } 2>&1 1>&3
    )"
  } 3>&1
  readonly report

  # Not printf/echo: bash's builtins flush at every newline, which would be
  # one write per line again. `cat` copies the here-string in one write.
  # The length, not [[ -n ]]: xtrace prints a [[ ]] test's operands without
  # quoting, so every line of the report after the first would reach the
  # trace as a line of its own, which kcov prints as output.
  if (( ${#report} > 0 )); then
    cat >&2 <<<"${report}"
  fi

  return 0
}

# os::throw(message...)
#
# Reports a failure and returns non-zero. It writes
# "<caller>() - Exception: <message>" and the call stack to stderr as one
# block (os::print_stack_trace). Follow it with `|| return`, so that the
# calling function passes the status on:
#
#   [[ -f "${file}" ]] || { os::throw "file not found: ${file}" || return; }
#
# The status is 1. Set ${r} for the call to return another one:
#
#   r=2 os::throw "Unable to load ${file}" || return
#
# Globals:
#   r   Read only. The status to return. A value that isn't a whole number
#       from 1 to 255 is ignored: ${r} may just as well be an unrelated
#       variable of the calling script, and a failure must never return 0.
# Arguments:
#   $@   The message; the operands are joined with spaces.
# Outputs:
#   The message and a stack trace to stderr.
# Returns:
#   ${r} when it is a whole number from 1 to 255; 1 otherwise.
os::throw() {
  os::print_stack_trace "${FUNCNAME[1]:-main}() - Exception: $*"

  if [[ "${r:-}" =~ ^[1-9][0-9]{0,2}$ ]] && (( r <= 255 )); then
    return "${r}"
  fi
  return 1
}
