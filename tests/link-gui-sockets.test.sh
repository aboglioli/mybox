#!/usr/bin/env bash
# Tests that link-gui-sockets links the host's sockets into the runtime
# directory, keeps pulse/ a private directory of its own, and repairs one that
# was a symbolic link.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly LINK=$PWD/system/usr/libexec/mybox/link-gui-sockets

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export XDG_RUNTIME_DIR=$WORK/run MYBOX_GUI_DIR=$WORK/host

fail() { echo "FAIL: $*" >&2; exit 1; }

check_links() {
    local socket
    for socket in wayland-1 pipewire-0 pulse/native; do
        [ "$(readlink "$XDG_RUNTIME_DIR/$socket")" = "$MYBOX_GUI_DIR/$socket" ] || fail "$socket is not linked to the host's"
    done
    { [ -d "$XDG_RUNTIME_DIR/pulse" ] && [ ! -L "$XDG_RUNTIME_DIR/pulse" ]; } || fail "pulse/ is not a real directory"
    [ "$(stat -c %a "$XDG_RUNTIME_DIR/pulse")" = 700 ] || fail "pulse/ is not private"
    { [ ! -e "$XDG_RUNTIME_DIR/bus" ] && [ ! -L "$XDG_RUNTIME_DIR/bus" ]; } || fail "a session bus was linked"
}

mkdir -p "$MYBOX_GUI_DIR/pulse"
touch "$MYBOX_GUI_DIR"/{wayland-1,pipewire-0,bus,pulse/native}

"$LINK"
check_links
"$LINK"
check_links

rm -rf "$XDG_RUNTIME_DIR/pulse"
ln -s "$MYBOX_GUI_DIR/pulse" "$XDG_RUNTIME_DIR/pulse"
"$LINK"
check_links
[ ! -L "$MYBOX_GUI_DIR/pulse/native" ] || fail "the link was written into the host's directory"

echo "link-gui-sockets: ok"
