#!/usr/bin/env bash
# Tests that status describes the box from what it finds, and says what it
# could not find out instead of guessing.
# The single-quoted texts below are the text of stubs.
# shellcheck disable=SC2016
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly COMMANDS=$PWD/system/usr/libexec/mybox

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/state/etc/diff/ssh" "$WORK/marks" "$WORK/dev/dri"
export PATH=$WORK/bin:$PATH WORK
export MYBOX_STATE=$WORK/state MYBOX_MARKS=$WORK/marks MYBOX_DEV=$WORK/dev MYBOX_OS_RELEASE=$WORK/os-release

fail() { echo "FAIL: $*" >&2; exit 1; }

cat > "$WORK/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    is-system-running) echo running ;;
    show*) echo "Sat 2026-12-19 10:00:00 UTC" ;;
    *) exit 1 ;;
esac
STUB
printf '#!/bin/sh\necho devbox\n' > "$WORK/bin/uname"
printf '#!/bin/sh\ngrep "^[^:]*:x:$2:" "$WORK/passwd"\n' > "$WORK/bin/getent"
printf '#!/bin/sh\necho alan wheel video\n' > "$WORK/bin/id"
chmod +x "$WORK"/bin/*

# expect_line <label> <text>: status prints exactly this line.
expect_line() {
    local report
    report=$("$COMMANDS/status") || fail "status failed"
    grep -qxF "$(printf '%-9s %s' "$1" "$2")" <<< "$report" || fail "no line '$1  $2' in:
$report"
}

: > "$WORK/os-release"; : > "$WORK/passwd"
expect_line image "mybox unknown (unknown), arch snapshot unknown"
expect_line box "devbox, running since Sat 2026-12-19 10:00:00 UTC"
expect_line user "no account has uid 1000 yet"
expect_line etc "0 paths differ from the image's, 0 queued for reset"
expect_line gpu "none: install the box with 20-gpu"
expect_line homebrew "not installed yet: journalctl -u mybox-homebrew"

printf 'NAME="Arch Linux"\nVERSION_ID=20261206.0.635019\nIMAGE_VERSION="2026.12.19.01"\nMYBOX_REVISION=abc123\n' > "$WORK/os-release"
echo "alan:x:1000:1000::/home/alan:/usr/bin/fish" > "$WORK/passwd"
echo box > "$WORK/state/etc/diff/hosts"; ln -s /x "$WORK/state/etc/diff/ssh/link"; mkfifo "$WORK/state/etc/diff/ssh/socket"
printf 'hosts\nssh/link\n' > "$WORK/state/etc/reset.queue"
touch "$WORK/dev/dri/renderD128" "$WORK/dev/dri/card1" "$WORK/marks/homebrew-bundle.done"
expect_line image "mybox 2026.12.19.01 (abc123), arch snapshot 20261206.0.635019"
expect_line user "alan (uid 1000), in alan wheel video"
expect_line etc "3 paths differ from the image's, 2 queued for reset"
expect_line gpu "renderD128"
expect_line homebrew "installed, with the Brewfile"

touch "$WORK/dev/nvidiactl"
expect_line gpu "renderD128, with NVIDIA's driver"
rm -r "$WORK/state/etc/diff"
expect_line etc "not an overlay"

[ "$("$COMMANDS/version")" = "mybox 2026.12.19.01 (abc123)
arch snapshot 20261206.0.635019" ] || fail "version printed: $("$COMMANDS/version")"

echo "status: ok"
