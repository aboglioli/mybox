#!/usr/bin/env bash
# Tests that health-check reports every check, fails when one does, says why,
# and runs the checks that the image and the box add.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly HEALTH=$PWD/system/usr/libexec/mybox/health-check

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/lower/etc" "$WORK/image.d" "$WORK/box.d"
export PATH=$WORK/bin:$PATH MYBOX_LOWER=$WORK/lower MYBOX_HEALTH_DIRS=$WORK/image.d:$WORK/box.d:$WORK/missing.d

fail() { echo "FAIL: $*" >&2; exit 1; }

# The box these tools describe is in the files below; each test changes one.
cat > "$WORK/bin/findmnt" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    *FSTYPE*) cat "$WORK/etc-fstype" ;;
    *OPTIONS*) cat "$WORK/usr-options" ;;
esac
STUB
cat > "$WORK/bin/mountpoint" <<'STUB'
#!/usr/bin/env bash
grep -qx -- "${@: -1}" "$WORK/mounted"
STUB
cat > "$WORK/bin/getent" <<'STUB'
#!/usr/bin/env bash
grep "^[^:]*:x:$2:" "$WORK/passwd"
STUB
cat > "$WORK/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    is-system-running) cat "$WORK/system-state"; [ "$(cat "$WORK/system-state")" = running ] ;;
    --failed*) echo "broken.service loaded failed failed Something" ;;
esac
STUB
chmod +x "$WORK"/bin/*
export WORK

healthy_box() {
    echo overlay > "$WORK/etc-fstype"
    echo ro,relatime > "$WORK/usr-options"
    printf '%s\n' /var /opt > "$WORK/mounted"
    echo "alan:x:1000:1000::/home/alan:/usr/bin/fish" > "$WORK/passwd"
    echo running > "$WORK/system-state"
}

# expect_failure <what the report must say>: the check fails and names the cause.
expect_failure() {
    local report
    if report=$("$HEALTH" 2>&1); then fail "the box counts as healthy, expected: $1"; fi
    [[ $report == *"FAIL  $1"* ]] || fail "the report does not say '$1': $report"
    [ "$(grep -c '^FAIL' <<< "$report")" -eq 1 ] || fail "more than one check failed: $report"
    healthy_box
}

healthy_box
report=$("$HEALTH" 2>&1) || fail "a healthy box fails: $report"
[ "$(grep -c '^ok' <<< "$report")" -eq 5 ] || fail "a healthy box reports: $report"

echo ext4 > "$WORK/etc-fstype";            expect_failure "/etc is the overlay over the image's: /etc is not an overlay"
rmdir "$WORK/lower/etc";                   expect_failure "/etc is the overlay over the image's: $WORK/lower/etc is missing"
mkdir "$WORK/lower/etc"
echo rw,relatime > "$WORK/usr-options";    expect_failure "/usr is read-only: /usr is mounted rw,relatime"
echo /var > "$WORK/mounted";               expect_failure "/var and /opt are the state's: /opt is not mounted"
: > "$WORK/passwd";                        expect_failure "the login user exists: no account has uid 1000"
echo degraded > "$WORK/system-state";      expect_failure "every unit started: the system is degraded: broken.service"

printf '#!/bin/sh\nexit 0\n' > "$WORK/image.d/20-from-the-image"
printf '#!/bin/sh\necho the service does not answer\nexit 1\n' > "$WORK/box.d/50-from-the-box"
printf '#!/bin/sh\nexit 1\n' > "$WORK/box.d/60-not-executable"
chmod +x "$WORK/image.d/20-from-the-image" "$WORK/box.d/50-from-the-box"
if report=$("$HEALTH" 2>&1); then fail "a failing check of the box does not fail the report"; fi
[[ $report == *"ok    from-the-image"* ]] || fail "a check of the image did not run: $report"
[[ $report == *"FAIL  from-the-box: the service does not answer"* ]] || fail "a check of the box did not report: $report"
[[ $report != *not-executable* ]] || fail "a file that is not executable ran: $report"
[[ $report == *"mybox: 1 of the checks failed"* ]] || fail "the report does not count the failures: $report"

echo "health-check: ok"
