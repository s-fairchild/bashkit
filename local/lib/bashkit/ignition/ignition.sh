# shellcheck shell=bash
#
# Umbrella loader for bashkit/local/lib/bashkit/ignition library files.
#
# Add new ignition library files to this file as they are created.

# shellcheck source=ignition/butane.sh
. /dev/null
import ignition/butane.sh

# shellcheck source=ignition/merge.sh
. /dev/null
import ignition/merge.sh

# shellcheck source=ignition/ignition-validate.sh
. /dev/null
import ignition/ignition-validate.sh

# shellcheck source=ignition/serve.sh
. /dev/null
import ignition/serve.sh
