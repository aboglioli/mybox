# shellcheck shell=bash
# Sourced, after box-paths.sh. How every `mybox` command ends in failure and
# how it asks for root, so that all of them say it the same way.

# shellcheck disable=SC2154  # BOX_STATE is box-paths.sh's

die() {
    echo "mybox: $*" >&2
    exit 1
}

# require_root <the command to run again>: root is whoever may write the
# state of the box.
require_root() {
    [ -w "$BOX_STATE/etc" ] || die "run as root: sudo mybox $*"
}
