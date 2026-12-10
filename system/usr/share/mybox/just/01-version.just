# Which mybox build this box runs, from /etc/os-release.
[group('system')]
version:
    #!/usr/bin/env bash
    set -euo pipefail
    . /etc/os-release
    echo "mybox ${IMAGE_VERSION:-unknown} (${MYBOX_REVISION:-unknown})"
    echo "arch snapshot ${VERSION_ID:-unknown}"
