# shellcheck shell=bash
#
# Umbrella loader for bashkit/local/lib/bashkit/core library files.
#
# Add new core library files to this file as they are created.

# shellcheck source=core/bin-utils.sh
. /dev/null
import core/bin-utils.sh

# shellcheck source=core/boolean-utils.sh
. /dev/null
import core/boolean-utils.sh

# shellcheck source=core/contract-utils.sh
. /dev/null
import core/contract-utils.sh

# shellcheck source=core/file-utils.sh
. /dev/null
import core/file-utils.sh

# shellcheck source=core/sha512sum-utils.sh
. /dev/null
import core/sha512sum-utils.sh

# shellcheck source=core/yq-utils.sh
. /dev/null
import core/yq-utils.sh
