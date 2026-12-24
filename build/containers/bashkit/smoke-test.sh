# shellcheck shell=bash
#
# Smoke test for the container image. `make image-test` feeds it to bash on
# stdin in a container, with BASHKIT_ENV=ci. It checks that the bootstrap,
# `import` and the logger work from the installed paths, that the shipped
# config and the C.UTF-8 locale are there, and that a few library functions
# run. It stops at the first failure, with a non-zero status.

# The installed copy, which isn't in this checkout's layout.
# shellcheck source=/dev/null
. /usr/local/lib/bashkit/os/bk-bootstrap.sh

import array core/boolean-utils k3s

# Fails unless it finds logging-ci.conf in /usr/local/etc/bashkit.
os::logger_init

log_info "bash ${BASH_VERSION}, bash-logger ${BASH_LOGGER_VERSION}"

array::contains "b" "a" "b" "c" \
  || os::throw "array::contains didn't find an item" || exit

core::bool_is_true "yes" \
  || os::throw "core::bool_is_true rejected yes" || exit

token="$(k3s::token_gen)"
(( ${#token} == 64 )) \
  || os::throw "k3s::token_gen made a token of ${#token} characters" || exit

# Two bytes, one character when the locale is there.
char="é"
(( ${#char} == 1 )) \
  || os::throw "LANG=${LANG:-} counts é as ${#char} characters" || exit

wrapper=""
for wrapper in bw coreos-installer envsubst yq; do
  command -v "${wrapper}" > /dev/null \
    || os::throw "wrapper not on PATH: ${wrapper}" || exit
done

log_info "image smoke test passed"
