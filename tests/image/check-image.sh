#!/usr/bin/env bash
# Checks a built image without booting it: each check is a script of inside/
# that runs in a throwaway container of the image. check-boot.sh is the check
# that starts a box.
#
# Usage: check-image.sh <image> [contents | packages | quadlet]...   (default: all)
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.."

readonly USAGE='usage: check-image.sh <image> [contents | packages | quadlet]...'

run_inside() {
    local image=$1 check=$2
    podman run --rm --security-opt label=disable --volume "$PWD:/src:ro" --entrypoint /src/tests/image/inside/"$check".sh "$image"
}

main() {
    local image check
    [ $# -ge 1 ] || { echo "$USAGE" >&2; exit 2; }
    image=$1
    shift
    [ $# -gt 0 ] || set -- contents packages quadlet
    for check in "$@"; do
        case $check in
            contents | packages | quadlet) run_inside "$image" "$check" ;;
            *) echo "$USAGE" >&2; exit 2 ;;
        esac
    done
}

main "$@"
