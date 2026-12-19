#!/usr/bin/env bash
# Tests what shellcheck does not: that every script has the one shape
# AGENTS.md describes, so that any of them can be read the same way. A header
# with Usage, strict mode with inherit_errexit, `main` last, and none of the
# constructs that hide a failure. A file that is sourced defines and does
# nothing else.
# The single-quoted texts below are patterns and script text, written out on purpose.
# shellcheck disable=SC2016
set -euo pipefail
shopt -s inherit_errexit nullglob

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Scripts that handle every failure themselves and say so in their header:
# they must not end on a status nobody looked at.
readonly WITHOUT_ERREXIT=" system/usr/libexec/mybox/preinit system/usr/libexec/mybox/apply-etc-reset system/usr/libexec/mybox/etc-diff system/usr/libexec/mybox/health-check system/usr/libexec/mybox/status host/box-status "
# Written before the shape was agreed, and not changed since: steps at the top level.
readonly WITHOUT_MAIN=" build/trim-root build/check-libraries system/usr/libexec/mybox/link-gui-sockets "

# Not a bash script: it exports three variables and becomes the program.
readonly PLAIN_WRAPPERS=" system/usr/local/bin/prime-run "

fail() { echo "FAIL: $*" >&2; exit 1; }

find_executables() {
    find host build system/usr/libexec/mybox system/usr/lib/mybox system/usr/local/bin variants tests \
        -type f -executable ! -name '*.txt' | sort
}

find_libraries() {
    find host system/usr/libexec/mybox -type f -name '*.sh' ! -executable | sort
}

# Prints what is wrong with an executable, one finding per line.
find_problems_of_executable() {
    local file=$1
    if [[ $PLAIN_WRAPPERS == *" $file "* ]]; then
        grep -qE '^# +Usage:' "$file" || echo "$file: the header has no Usage:"
        return
    fi
    [ "$(head -n 1 "$file")" = '#!/usr/bin/env bash' ] || echo "$file: the first line is not #!/usr/bin/env bash"
    [[ $file == tests/*.test.sh ]] || grep -qE '^# +Usage:' "$file" || echo "$file: the header has no Usage:"
    if [[ $WITHOUT_ERREXIT == *" $file "* ]]; then
        grep -qx 'set -uo pipefail' "$file" || echo "$file: is listed as handling its own failures and does not set -uo pipefail"
    else
        grep -qx 'set -euo pipefail' "$file" || echo "$file: does not set -euo pipefail"
        grep -qE '^shopt -s .*inherit_errexit' "$file" || echo "$file: sets -e without inherit_errexit, so a failure in \$(...) is lost"
    fi
    if [[ $file != tests/*.test.sh && $WITHOUT_MAIN != *" $file "* ]]; then
        [ "$(grep -v '^$' "$file" | tail -n 1)" = 'main "$@"' ] || echo "$file: does not end with main \"\$@\""
    fi
    find_hidden_failures "$file"
}

# `local value=$(command)` and `readonly value=$(command)` return the status
# of the declaration, not of the command.
find_hidden_failures() {
    grep -nE '^\s*(local|readonly|export|declare)\s+[A-Za-z_]+=("?)\$\(' "$1" | grep -v '\$((' | sed "s|^|$1: declare and assign apart, the status of the command is lost: |" || true
}

find_problems_of_library() {
    local file=$1
    [ "$(head -n 1 "$file")" = '# shellcheck shell=bash' ] || echo "$file: a sourced file starts with # shellcheck shell=bash"
    grep -qE '^# Sourced' "$file" || echo "$file: the header does not say that the file is sourced"
    grep -nE '^(set|shopt|cd|trap|umask|exit) ' "$file" | sed "s|^|$file: a sourced file only defines: |" || true
    find_hidden_failures "$file"
}

problems=$(
    while IFS= read -r file; do find_problems_of_executable "$file"; done < <(find_executables)
    while IFS= read -r file; do find_problems_of_library "$file"; done < <(find_libraries)
)
[ -z "$problems" ] || fail "scripts that do not have the shape of AGENTS.md:
$problems"

for file in $WITHOUT_ERREXIT $WITHOUT_MAIN $PLAIN_WRAPPERS; do
    [ -x "$file" ] || fail "$file is named as an exception and is no script any more"
done
[ -n "$(find_libraries)" ] || fail "no sourced file was found, so none was checked"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/host"
printf '#!/bin/bash\nset -e\nmain() {\n    local now=$(date)\n}\nmain "$@"\necho done\n' > "$WORK/host/bad"
printf 'set -e\ncd /\n' > "$WORK/host/bad.sh"
problems=$(cd "$WORK" && find_problems_of_executable host/bad && find_problems_of_library host/bad.sh)
for expected in "first line" "no Usage" "does not set -euo pipefail" "does not end with main" "declare and assign apart" "starts with # shellcheck shell=bash" "does not say that the file is sourced" "only defines: 1:set -e" "only defines: 2:cd /"; do
    [[ $problems == *"$expected"* ]] || fail "the check does not see: $expected
$problems"
done

echo "script-shape: ok"
