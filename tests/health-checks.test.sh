#!/usr/bin/env bash
# Tests the checks that the image adds to `mybox health`, against a stub of
# systemctl: each is well once its first-boot step left its marker or its
# owner masked the unit, and says where to look otherwise.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly CHECKS=$PWD/system/usr/lib/mybox/health.d

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/marks"
export PATH=$WORK/bin:$PATH MYBOX_MARKS=$WORK/marks LOAD_STATE=loaded IS_ACTIVE=no

fail() { echo "FAIL: $*" >&2; exit 1; }

cat > "$WORK/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
case $1 in
    show) echo "$LOAD_STATE" ;;
    is-active) [ "$IS_ACTIVE" = yes ] ;;
    *) exit 2 ;;
esac
STUB
chmod +x "$WORK/bin/systemctl"

# check_says <check> <text>: the check fails with exactly one line, this one.
check_says() {
    local output
    if output=$("$CHECKS/$1" 2>&1); then fail "$1 passed, expected: $2"; fi
    [ "$output" = "$2" ] || fail "$1 said: $output"
}

for check in 20-flathub:flatpak-setup.done 20-homebrew:homebrew-bundle.done; do
    marker=$WORK/marks/${check#*:}
    check=${check%:*}
    LOAD_STATE=masked "$CHECKS/$check" || fail "$check failed on a unit its owner masked"
    : > "$marker"
    "$CHECKS/$check" || fail "$check failed with its marker written"
    rm "$marker"
done

check_says 20-flathub "Flathub is not added yet, it needs network: journalctl -u flatpak-setup.service"
check_says 20-homebrew "the Brewfile is not installed: journalctl -u mybox-homebrew.service"
IS_ACTIVE=yes check_says 20-homebrew "still installing: journalctl -fu mybox-homebrew.service"

echo "health-checks: ok"
