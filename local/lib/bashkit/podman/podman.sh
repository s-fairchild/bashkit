# shellcheck shell=bash
#
# Umbrella loader for bashkit/local/lib/bashkit/podman library files.

# shellcheck source=podman/podman-container.sh
. /dev/null
import podman/podman-container.sh

# shellcheck source=podman/podman-secret.sh
. /dev/null
import podman/podman-secret.sh

# shellcheck source=podman/podman-volume.sh
. /dev/null
import podman/podman-volume.sh
