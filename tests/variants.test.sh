#!/usr/bin/env bash
# Tests the layout of every variant without building it: a variant is a
# directory of plain files that the one variants/Containerfile understands,
# and its units are turned on before the base turns everything else off.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly BASE_PRESET=system/usr/lib/systemd/system-preset/50-mybox.preset

fail() { echo "FAIL: $*" >&2; exit 1; }

# Prints what is wrong with a variant directory, one finding per line.
find_problems() {
    local variant=$1 name entry preset number
    name=$(basename "$variant")
    [[ $name =~ ^[a-z][a-z0-9]*(-[a-z0-9]+)*$ ]] || echo "$name: a name is lowercase words joined by hyphens"
    for entry in "$variant"/*; do
        [ -e "$entry" ] || continue
        case $(basename "$entry") in
            packages.txt) { grep -vE '^(#.*|[a-z0-9@._+-]+)?$' "$entry" || true; } | sed "s|^|$name: packages.txt has a line that is no package name: |" ;;
            rootfs) [ -d "$entry" ] || echo "$name: rootfs is not a directory" ;;
            *) echo "$name: $(basename "$entry") is not a file a variant has: packages.txt and rootfs/ are" ;;
        esac
    done
    { [ -s "$variant/packages.txt" ] || [ -d "$variant/rootfs" ]; } || echo "$name: adds nothing: neither packages.txt nor rootfs/"
    for preset in "$variant"/rootfs/usr/lib/systemd/system-preset/*.preset; do
        [ -e "$preset" ] || continue
        number=$(basename "$preset" | grep -oE '^[0-9]+' || true)
        { [ -n "$number" ] && [ "$number" -lt 50 ]; } || echo "$name: $(basename "$preset") must start with a number below 50, or the base's 'disable *' is read first"
    done
    [ ! -d "$variant/rootfs" ] || find "$variant/rootfs" -path '*/health.d/*' -type f ! -executable -printf "$name: %f is a health check and not executable\n"
}

[ "$(tail -n 1 "$BASE_PRESET")" = 'disable *' ] || fail "the base preset no longer ends with 'disable *', which the numbering of the variants' presets relies on"
[ -f variants/Containerfile ] || fail "variants/Containerfile is missing"

for variant in variants/*/; do
    problems=$(find_problems "${variant%/}")
    [ -z "$problems" ] || fail "$problems"
done

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/Bad_Name/rootfs/usr/lib/systemd/system-preset" "$WORK/Bad_Name/rootfs/usr/lib/mybox/health.d" "$WORK/empty"
printf 'libvirt\nrm -rf /;\n' > "$WORK/Bad_Name/packages.txt"
touch "$WORK/Bad_Name/Containerfile" "$WORK/Bad_Name/rootfs/usr/lib/systemd/system-preset/60-late.preset" "$WORK/Bad_Name/rootfs/usr/lib/mybox/health.d/40-check"
problems=$(find_problems "$WORK/Bad_Name"; find_problems "$WORK/empty")
for expected in "a name is lowercase" "no package name: rm -rf /;" "Containerfile is not a file a variant has" "60-late.preset must start" "40-check is a health check and not executable" "empty: adds nothing"; do
    [[ $problems == *"$expected"* ]] || fail "the check does not see: $expected
$problems"
done
[ "$(wc -l <<< "$problems")" -eq 6 ] || fail "the check reports more than is wrong:
$problems"

echo "variants: ok"
