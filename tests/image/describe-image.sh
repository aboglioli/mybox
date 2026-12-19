#!/usr/bin/env bash
# Prints what a built image contains, as Markdown: its size as pushed and
# every package with its version. CI puts it in the summary of each run, so
# two builds can be compared without pulling either.
#
# Usage: describe-image.sh <image>
set -euo pipefail
shopt -s inherit_errexit

main() {
    [ $# -eq 1 ] || { echo "usage: describe-image.sh <image>" >&2; exit 2; }
    local image=$1 bytes packages version
    # What `podman images` shows can count a layer twice; the saved image cannot.
    bytes=$(podman save "$image" | wc --bytes)
    packages=$(podman run --rm --entrypoint pacman "$image" -Q)
    version=$(podman run --rm --entrypoint /usr/libexec/mybox/version "$image")

    printf '### %s\n\n' "${version%%$'\n'*}"
    printf -- '- %s\n' "${version#*$'\n'}"
    printf -- '- %d MB uncompressed\n' "$((bytes / 1000000))"
    printf -- '- %d packages\n\n' "$(wc --lines <<< "$packages")"
    # shellcheck disable=SC2016  # the backticks are Markdown
    printf '<details><summary>Packages</summary>\n\n```\n%s\n```\n\n</details>\n' "$packages"
}

main "$@"
