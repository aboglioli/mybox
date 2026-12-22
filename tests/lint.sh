#!/usr/bin/env bash
# Lints every shell script of the repository and the workflows, with tools
# from pinned images, so that every machine and CI report the same findings.
# The scripts are found, not listed: a new one cannot be left out.
#
# The shell linter runs at style level, where every finding fails, with the
# optional checks that .shellcheckrc turns on.
#
# Usage: lint.sh <shellcheck-image> <actionlint-image>
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/.."

# Prints every file that is a shell script: by its first line, whatever its
# name or mode. A sourced file says so with a shellcheck directive.
find_shell_scripts() {
    local file first_line
    while IFS= read -r file; do
        IFS= read -r first_line < "$file" || true
        case $first_line in
            '#!/usr/bin/env bash' | '#!/bin/sh' | '#!/bin/bash' | '# shellcheck shell='*) echo "$file" ;;
            *) ;;
        esac
    done < <(find . -path ./.git -prune -o -path ./.worktrees -prune -o -type f -size +0 -print | sed 's|^\./||' | sort)
}

run_in() {
    local image=$1
    shift
    podman run --rm --security-opt label=disable --volume "$PWD:/repo:ro" --workdir /repo "$image" "$@"
}

main() {
    [ $# -eq 2 ] || { echo "usage: lint.sh <shellcheck-image> <actionlint-image>" >&2; exit 2; }
    local shellcheck_image=$1 actionlint_image=$2
    local -a scripts
    mapfile -t scripts < <(find_shell_scripts)
    [ "${#scripts[@]}" -gt 0 ] || { echo "lint: no shell script was found" >&2; exit 1; }
    run_in "$shellcheck_image" --severity=style "${scripts[@]}"
    run_in "$actionlint_image"
    echo "lint: ok (${#scripts[@]} scripts, the workflows)"
}

main "$@"
