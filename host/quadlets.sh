# shellcheck shell=bash
# Sourced. Where the boxes of this account are installed and where their
# template comes from: what install-box, sync-boxes and box-status agree on.
#
# Environment: MYBOX_QUADLET_DIR (default $XDG_CONFIG_HOME/containers/systemd, else ~/.config/...)

readonly QUADLETS=${MYBOX_QUADLET_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd}
CHECKOUT=$(dirname "$(dirname "$(realpath "${BASH_SOURCE[0]}")")")
readonly CHECKOUT

die() {
    echo "mybox: $*" >&2
    exit 1
}

# Every box is a link to the one template, which is a link to this checkout.
link_template() {
    mkdir -p "$QUADLETS"
    ln -sfn "$CHECKOUT/mybox@.container" "$QUADLETS/mybox@.container"
}
