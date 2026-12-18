# shellcheck shell=bash
#
# Umbrella loader for bashkit/local/lib/bashkit/virsh library files.
#
# Add new core library files to this file as they are created.

# shellcheck source=virsh/virsh-domain.sh
. /dev/null
import virsh/virsh-domain.sh

# shellcheck source=virsh/virsh-network.sh
. /dev/null
import virsh/virsh-network.sh

# shellcheck source=virsh/virsh-pool.sh
. /dev/null
import virsh/virsh-pool.sh
