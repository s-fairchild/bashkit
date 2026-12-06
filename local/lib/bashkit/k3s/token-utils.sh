# shellcheck shell=bash
#
# k3s cluster token generation. k3s::token_gen prints a token made by the
# first generator that works: k3s::token_gen_openssl, then
# k3s::token_gen_tr, then k3s::token_gen_shasum. A generator that is
# missing its command, or that fails, falls through to the next one. Each
# generator stores its token in a variable the caller names, and checks it
# is 64 lowercase hex characters.
#
# Tokens are secrets, so every function here turns xtrace off while it
# handles one, and turns it back on when it returns, failure or not, with a
# RETURN trap. The trap clears itself: bash only saves the caller's RETURN
# trap if it has one, so otherwise it would fire again when the caller
# returns, where the function's xtrace state variable is gone.

# shellcheck source=../core/contract-utils.sh
. /dev/null
import core/contract-utils.sh
# shellcheck source=../os/logger.sh
. /dev/null
import os/logger.sh

# k3s::_token_verify(token)
#
# Checks that <token> looks like a token the generators in this file make:
# 64 lowercase hex characters. Private to this file. The caller must turn
# xtrace off before calling it, because the call itself expands <token>.
#
# Globals:
#   None.
# Arguments:
#   $1   The token to check.
# Outputs:
#   An error and stack trace if the check fails. Never the token.
# Returns:
#   0 if <token> is 64 lowercase hex characters; 1 otherwise.
k3s::_token_verify() {
  log_debug "Starting ${FUNCNAME[0]}()"

  # shellcheck disable=SC2034 # set and read through core::with_xtrace_suppressed's nameref
  local __k3s_xtrace_state
  core::with_xtrace_suppressed "save" __k3s_xtrace_state
  # Restores xtrace on every return from here on; see the file header.
  trap 'trap - RETURN; core::with_xtrace_suppressed "restore" __k3s_xtrace_state' RETURN

  # Not core::require_operands, which logs its operands at DEBUG: a missing
  # $1 is reported as an empty token instead.
  local -r token="${1:-}"

  if [[ -z "${token}" ]]; then
    os::throw "token cannot be empty." || return
  fi

  if [[ ! "${token}" =~ ^[0-9a-f]{64}$ ]]; then
    os::throw "token is not 64 lowercase hex characters (it has ${#token} characters)." \
      || return
  fi
}

# k3s::_token_gen_tr_raw()
#
# Prints the hex characters of 4096 random bytes, about 256 of them, for
# k3s::token_gen_tr to trim to a token. Private to this file. The pipeline
# is a function of its own, and not a multi-line "$(...)" in
# k3s::token_gen_tr, because kcov 43 stops reading a file at one and
# reports nothing after it.
#
# Globals:
#   None.
# Arguments:
#   None.
# Outputs:
#   The hex characters on stdout. An error and stack trace if a pipeline
#   stage fails.
# Returns:
#   0 if every pipeline stage succeeded; 1 otherwise.
k3s::_token_gen_tr_raw() {
  log_debug "Starting ${FUNCNAME[0]}()" 1>&2

  # shellcheck disable=SC2312 # PIPESTATUS is checked by core::require_pipestatus below
  head -c 4096 /dev/urandom | tr -dc 'a-f0-9'
  core::require_pipestatus "${PIPESTATUS[@]}"
}

# k3s::_token_gen_shasum_raw()
#
# Prints sha256sum's line for 32 random bytes, "<hash>  -", for
# k3s::token_gen_shasum to take the hash from. Private to this file. The
# bytes go straight from the pipe into sha256sum: bash can't hold NUL bytes
# in a variable. See k3s::_token_gen_tr_raw for why this is a function of
# its own.
#
# Globals:
#   None.
# Arguments:
#   None.
# Outputs:
#   sha256sum's line on stdout. An error and stack trace if a pipeline
#   stage fails.
# Returns:
#   0 if every pipeline stage succeeded; 1 otherwise.
k3s::_token_gen_shasum_raw() {
  log_debug "Starting ${FUNCNAME[0]}()" 1>&2

  # shellcheck disable=SC2312 # PIPESTATUS is checked by core::require_pipestatus below
  head -c 32 /dev/urandom | sha256sum
  core::require_pipestatus "${PIPESTATUS[@]}"
}

# k3s::token_gen_openssl(token_var)
#
# Generates a k3s token with `openssl rand -hex 32` and stores it in the
# caller's variable <token_var>. Use <token_var> only when this returns 0:
# after a failure it may hold a partial or invalid token. It doesn't make
# <token_var> readonly, so that k3s::token_gen can try the next generator
# with the same variable; a caller that wants it readonly marks it after
# this returns.
#
# Globals:
#   None.
# Arguments:
#   $1   The name of the caller's variable to store the token in (bound with
#        `local -n`). It must be a declared scalar, such as `local token`,
#        and can't be named __k3s_token or __k3s_xtrace_state.
# Outputs:
#   An error and stack trace if <token_var> isn't a declared scalar, openssl
#   fails, or the token is invalid. Never the token.
# Returns:
#   0 if <token_var> holds a valid token; 1 otherwise.
k3s::token_gen_openssl() {
  log_debug "Starting ${FUNCNAME[0]}($(IFS=' '; echo "$*"))"

  core::require_operands 1 "$@" || return
  core::require_nameref "$1" - || return
  local -n __k3s_token="$1"

  # shellcheck disable=SC2034 # set and read through core::with_xtrace_suppressed's nameref
  local __k3s_xtrace_state
  core::with_xtrace_suppressed "save" __k3s_xtrace_state
  # Restores xtrace on every return from here on; see the file header.
  trap 'trap - RETURN; core::with_xtrace_suppressed "restore" __k3s_xtrace_state' RETURN

  if ! __k3s_token="$(openssl rand -hex 32)"; then
    os::throw "openssl rand failed." || return
  fi

  k3s::_token_verify "${__k3s_token}"
}

# k3s::token_gen_tr(token_var)
#
# Generates a k3s token with `tr`, for when openssl is unavailable, and
# stores it in the caller's variable <token_var>. It keeps the hex
# characters of 4096 random bytes (about 256 of them) and takes the first
# 64. Reading a fixed number of bytes lets every stage of the pipeline run to
# the end, so none of them is killed by SIGPIPE. Use <token_var> only when
# this returns 0, and see k3s::token_gen_openssl for why it isn't readonly.
#
# Globals:
#   None.
# Arguments:
#   $1   The name of the caller's variable to store the token in (bound with
#        `local -n`). It must be a declared scalar, such as `local token`,
#        and can't be named __k3s_token or __k3s_xtrace_state.
# Outputs:
#   An error and stack trace if <token_var> isn't a declared scalar, a
#   pipeline stage fails, or the token is invalid. Never the token.
# Returns:
#   0 if <token_var> holds a valid token; 1 otherwise.
k3s::token_gen_tr() {
  log_debug "Starting ${FUNCNAME[0]}($(IFS=' '; echo "$*"))"

  core::require_operands 1 "$@" || return
  core::require_nameref "$1" - || return
  local -n __k3s_token="$1"

  # shellcheck disable=SC2034 # set and read through core::with_xtrace_suppressed's nameref
  local __k3s_xtrace_state
  core::with_xtrace_suppressed "save" __k3s_xtrace_state
  # Restores xtrace on every return from here on; see the file header.
  trap 'trap - RETURN; core::with_xtrace_suppressed "restore" __k3s_xtrace_state' RETURN

  __k3s_token="$(k3s::_token_gen_tr_raw)" || return
  __k3s_token="${__k3s_token:0:64}"

  k3s::_token_verify "${__k3s_token}"
}

# k3s::token_gen_shasum(token_var)
#
# Generates a k3s token by hashing 32 random bytes with sha256sum, for when
# neither openssl nor tr is available, and stores it in the caller's
# variable <token_var>. The bytes go straight from the pipe into sha256sum:
# bash can't hold NUL bytes in a variable. Use <token_var> only when this
# returns 0, and see k3s::token_gen_openssl for why it isn't readonly.
#
# Globals:
#   None.
# Arguments:
#   $1   The name of the caller's variable to store the token in (bound with
#        `local -n`). It must be a declared scalar, such as `local token`,
#        and can't be named __k3s_token or __k3s_xtrace_state.
# Outputs:
#   An error and stack trace if <token_var> isn't a declared scalar, a
#   pipeline stage fails, or the token is invalid. Never the token.
# Returns:
#   0 if <token_var> holds a valid token; 1 otherwise.
k3s::token_gen_shasum() {
  log_debug "Starting ${FUNCNAME[0]}($(IFS=' '; echo "$*"))"

  core::require_operands 1 "$@" || return
  core::require_nameref "$1" - || return
  local -n __k3s_token="$1"

  # shellcheck disable=SC2034 # set and read through core::with_xtrace_suppressed's nameref
  local __k3s_xtrace_state
  core::with_xtrace_suppressed "save" __k3s_xtrace_state
  # Restores xtrace on every return from here on; see the file header.
  trap 'trap - RETURN; core::with_xtrace_suppressed "restore" __k3s_xtrace_state' RETURN

  __k3s_token="$(k3s::_token_gen_shasum_raw)" || return
  # sha256sum prints "<hash>  -"; keep the hash.
  __k3s_token="${__k3s_token%% *}"

  k3s::_token_verify "${__k3s_token}"
}

# k3s::token_gen()
#
# Generates a 64-character lowercase hex token for use as a k3s cluster
# token. Tries k3s::token_gen_openssl first, then k3s::token_gen_tr, then
# k3s::token_gen_shasum, and falls through to the next generator when one's
# command is missing or it fails.
#
# Reference: https://github.com/alexellis/k3sup#create-a-multi-master-ha-setup-with-external-sql
#
# Globals:
#   None.
# Arguments:
#   None.
# Outputs:
#   The token on stdout, with no trailing newline. A warning for each
#   missing command and an error for each failed generator on stderr.
# Returns:
#   0 if a generator made a token; 1 if none did.
k3s::token_gen() {
  log_debug "Starting ${FUNCNAME[0]}()" 1>&2

  # shellcheck disable=SC2034 # set and read through core::with_xtrace_suppressed's nameref
  local __k3s_xtrace_state
  core::with_xtrace_suppressed "save" __k3s_xtrace_state
  # Restores xtrace on every return from here on; see the file header.
  trap 'trap - RETURN; core::with_xtrace_suppressed "restore" __k3s_xtrace_state' RETURN

  local token
  if command -v openssl > /dev/null 2>&1; then
    if k3s::token_gen_openssl token; then
      printf '%s' "${token}"
      return 0
    fi

    log_error "openssl failed. Falling back to tr."
  else
    log_warn "Command openssl not found. Falling back to tr."
  fi

  if command -v tr > /dev/null 2>&1; then
    if k3s::token_gen_tr token; then
      printf '%s' "${token}"
      return 0
    fi

    log_error "tr failed. Falling back to k3s::token_gen_shasum."
  else
    log_warn "command tr not found. Falling back to k3s::token_gen_shasum."
  fi

  if command -v sha256sum > /dev/null 2>&1; then
    if k3s::token_gen_shasum token; then
      printf '%s' "${token}"
      return 0
    fi

    log_error "k3s::token_gen_shasum failed."
  else
    log_warn "command sha256sum not found. All fallback options exhausted."
  fi

  os::throw "no generator produced a token." || return
}
