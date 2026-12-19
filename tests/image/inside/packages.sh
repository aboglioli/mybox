#!/usr/bin/env bash
# Runs in a container of the image: checks that an image built FROM this one
# can install more with pacman. Signatures are verified without the private
# key of the keyring, and what the trim removed comes back complete when a
# package needs it: autoconf needs perl, and gdb loads Guile.
#
# Usage: packages.sh
set -euo pipefail
shopt -s inherit_errexit

fail() {
    echo "packages: FAIL $*" >&2
    exit 1
}

# pacman's own words are the only account of a failed download or signature.
install_on_top() {
    local output
    output=$(pacman -Sy --noconfirm --needed "$@" 2>&1) || {
        echo "$output" >&2
        fail "pacman cannot install on top of the image"
    }
}

main() {
    [ ! -e /etc/pacman.d/gnupg/private-keys-v1.d ] || fail "the keyring holds a private key"
    install_on_top autoconf gdb
    autoconf --version > /dev/null || fail "autoconf does not run"
    gdb --version > /dev/null || fail "gdb does not run"
    echo "packages: ok"
}

main "$@"
