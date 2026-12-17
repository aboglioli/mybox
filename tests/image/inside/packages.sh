#!/usr/bin/env bash
# Runs in a container of the image: checks that an image built FROM this one
# can install more with pacman. Signatures are verified without the private
# key of the keyring, and what the trim removed comes back complete when a
# package needs it: autoconf needs perl, and gdb loads Guile.
#
# Usage: packages.sh
set -euo pipefail

fail() {
    echo "packages: FAIL $*" >&2
    exit 1
}

main() {
    [ ! -e /etc/pacman.d/gnupg/private-keys-v1.d ] || fail "the keyring holds a private key"
    pacman -Sy --noconfirm --needed autoconf gdb > /dev/null || fail "pacman cannot install on top of the image"
    autoconf --version > /dev/null || fail "autoconf does not run"
    gdb --version > /dev/null || fail "gdb does not run"
    echo "packages: ok"
}

main "$@"
