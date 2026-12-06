# shellcheck shell=bash
#
# ECC private-key and self-signed-certificate generation helpers built on
# openssl: openssl::private_key_gen, openssl::self_signed_cert_gen.

# shellcheck source=../core/contract-utils.sh
. /dev/null
import core/contract-utils.sh

# shellcheck source=../os/logger.sh
. /dev/null
import os/logger.sh

# openssl::private_key_gen()
#
# Generates an ECC (prime256v1) private key with openssl.
#
# Globals:
#   None.
# Arguments:
#   None.
# Outputs:
#   The generated private key (PEM) on stdout.
# Returns:
#   The exit status of `openssl ecparam`.
openssl::private_key_gen() {
  log_debug "Starting ${FUNCNAME[0]}()"

  openssl ecparam \
    -name prime256v1 \
    -genkey
}

# openssl::usage_self_signed_cert_gen()
#
# Prints usage to stderr.
openssl::usage_self_signed_cert_gen() {
  cat <<USAGE >&2
Usage: openssl::self_signed_cert_gen [-d days] [-c country] [-s state_or_province] [-l locality] [-o organization] [-n common_name] [-a san_value]... [-h] < private_key

Generates a self-signed certificate for the ECC private key read from stdin.
With -n, the Subject Alternative Names include "DNS:<common_name>" and
"DNS:*.<common_name>"; -a appends additional SAN values to that list.

Options:
  -d days               Certificate expiration, in days. (default: 1825)
  -c country            Subject "C" (country) field. (default: "")
  -s state_or_province  Subject "ST" (state/province) field. (default: "")
  -l locality           Subject "L" (locality) field. (default: "")
  -o organization       Subject "O" (organization) field. (default: "")
  -n common_name        Subject "CN" (common name) field; also seeds the SAN
                         list (see above). (default: "")
  -a san_value          Additional Subject Alternative Name value to append
                         (e.g. "DNS:example.local"). May be specified
                         multiple times.
  -h                    Print this usage message and exit.
USAGE
}

# openssl::self_signed_cert_gen()
#
# Generates a self-signed certificate for the ECC private key read from
# stdin. The certificate subject is assembled from -c/-s/-l/-o/-n. The
# Subject Alternative Names include "DNS:<common_name>" and
# "DNS:*.<common_name>" when -n is given; -a appends additional SAN values to
# that list.
#
# Globals:
#   None.
# Arguments:
#   -d days               Certificate expiration, in days. (default: 1825)
#   -c country            Subject "C" field. (default: "")
#   -s state_or_province  Subject "ST" field. (default: "")
#   -l locality           Subject "L" field. (default: "")
#   -o organization       Subject "O" field. (default: "")
#   -n common_name        Subject "CN" field; also seeds the SAN list.
#                         (default: "")
#   -a san_value          Additional Subject Alternative Name value to
#                         append. Repeatable.
#   -h                    Print usage and return 0.
# Outputs:
#   The generated certificate (PEM) on stdout.
# Returns:
#   1 if stdin is empty or option-parsing fails.
openssl::self_signed_cert_gen() {
  log_debug "Starting ${FUNCNAME[0]}($(IFS=' '; echo "$*"))"

  # shellcheck disable=SC2034 # set and read through core::with_xtrace_suppressed's nameref
  local xtrace_state_saved
  core::with_xtrace_suppressed "save" xtrace_state_saved

  local input
  input="$(cat)"
  readonly input
  if [[ -z "${input:-}" ]]; then
    core::with_xtrace_suppressed "restore" xtrace_state_saved
    os::throw "Private key must be provided via stdin." || return
  fi

  # xtrace doesn't print redirections, so the here-string that feeds the key
  # to openssl below stays out of the trace.
  core::with_xtrace_suppressed "restore" xtrace_state_saved

  local -i days=1825
  local -a san_values
  local country="" state_or_province="" locality="" organization="" common_name="" opt
  while getopts ':d:c:s:l:o:n:a:h' opt; do
    case "${opt}" in
      d)
        days="${OPTARG}"
        log_debug "Updating Expiration Days to: ${days}"
        ;;
      c)
        country="${OPTARG}"
        log_debug "$(declare -p country)"
        ;;
      s)
        state_or_province="${OPTARG}"
        log_debug "$(declare -p state_or_province)"
        ;;
      l)
        locality="${OPTARG}"
        log_debug "$(declare -p locality)"
        ;;
      o)
        organization="${OPTARG}"
        log_debug "$(declare -p organization)"
        ;;
      n)
        common_name="${OPTARG}"
        log_debug "$(declare -p common_name)"
        ;;
      a)
        san_values+=("${OPTARG}")
        log_sensitive "$(declare -p san_values)"
        ;;
      h) openssl::usage_self_signed_cert_gen; return 0; ;;
      :)
        openssl::usage_self_signed_cert_gen
        os::throw "${FUNCNAME[0]}(-${OPTARG}) operand is required." \
          || return
        ;;
      ?)
        openssl::usage_self_signed_cert_gen
        os::throw "${FUNCNAME[0]}(-${OPTARG}) option is unknown." || return
        ;;
    esac
  done
  shift $((OPTIND - 1))
  # Before the readonly below, which would make this append fail. Without -n
  # there is no name to add: "DNS:" alone is an invalid SAN and openssl rejects it.
  if [[ -n "${common_name}" ]]; then
    san_values+=("DNS:${common_name}" "DNS:*.${common_name}")
  fi
  readonly days country state_or_province locality organization common_name \
    san_values

  local -r subject="/C=${country}/ST=${state_or_province}/L=${locality}/O=${organization}/CN=${common_name}"
  local -r addext="subjectAltName=$(IFS=','; printf '%s' "${san_values[*]}")"

  log_info "Generating x509 self signed certificate."
  openssl req \
    -x509 \
    -nodes \
    -key /dev/stdin \
    -days "${days}" \
    -subj "${subject}" \
    -addext "${addext}" \
    -out /dev/stdout \
    <<< "${input}"
}
