#!/usr/bin/env bash
# Tests that list, reset and prune read the upper layer of /etc correctly,
# symbolic links and deletions included, and never leave it.
set -euo pipefail

# A deletion is a character device 0:0, which only root may create. A user
# namespace is enough.
[ "$(id -u)" -eq 0 ] || exec unshare --user --map-root-user -- "$0" "$@"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly COMMANDS=$PWD/system/usr/libexec/mybox

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export MYBOX_STATE=$WORK/state MYBOX_LOWER=$WORK/lower
readonly UPPER=$MYBOX_STATE/etc/diff LOWER=$MYBOX_LOWER/etc

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$UPPER/systemd/system" "$UPPER/ssh" "$LOWER/systemd/system" "$LOWER/ssh" "$WORK/outside"
echo image > "$LOWER/hosts";             echo box > "$UPPER/hosts"
echo image > "$LOWER/ssh/sshd_config";   echo image > "$UPPER/ssh/sshd_config"
echo image > "$LOWER/locale.conf";       mknod "$UPPER/locale.conf" c 0 0
echo box > "$UPPER/my file.conf"
ln -s /usr/share/zoneinfo/UTC "$LOWER/localtime"
ln -s /usr/share/zoneinfo/Europe/Madrid "$UPPER/localtime"
ln -s /usr/lib/systemd/system/a.service "$UPPER/systemd/system/a.service"
ln -s ../os-release "$LOWER/os-release"; ln -s ../os-release "$UPPER/os-release"
mknod "$UPPER/gone-from-image" c 0 0
echo precious > "$WORK/outside/file"

expected="deleted  gone-from-image
changed  hosts
deleted  locale.conf
changed  localtime
local    my file.conf
same     os-release
same     ssh/sshd_config
local    systemd/system/a.service"
listing=$("$COMMANDS/etc-list")
[ "$listing" = "$expected" ] || fail "etc-list printed:
$listing"

for bad in '' / /etc etc ../outside/file /etc/../outside/file ssh/../../outside/file ./hosts; do
    ! "$COMMANDS/etc-reset" "$bad" > /dev/null 2>&1 || fail "etc-reset accepted '$bad'"
done
"$COMMANDS/etc-reset" 'x"; touch '"$WORK"'/injected; "' > /dev/null
[ ! -e "$WORK/injected" ] || fail "an argument ran as a command"
[ -f "$WORK/outside/file" ] || fail "etc-reset removed a file outside the upper layer"

ln -s "$WORK/outside" "$UPPER/escape"
! "$COMMANDS/etc-reset" escape/file > /dev/null 2>&1 || fail "etc-reset followed a symbolic link out of the layer"
[ -f "$WORK/outside/file" ] || fail "a path through a symbolic link removed a file outside"
"$COMMANDS/etc-reset" escape > /dev/null
[ ! -L "$UPPER/escape" ] || fail "the link itself was not reset"
[ -f "$WORK/outside/file" ] || fail "resetting a link removed its target"

"$COMMANDS/etc-reset" /etc/hosts "my file.conf" etc/localtime > /dev/null
for gone in hosts "my file.conf" localtime; do
    { [ ! -e "$UPPER/$gone" ] && [ ! -L "$UPPER/$gone" ]; } || fail "$gone was not reset"
done
report=$("$COMMANDS/etc-reset" /etc/hosts)
[[ $report == *"already comes from the image"* ]] || fail "a second reset did not say the path is unchanged"
! "$COMMANDS/etc-reset" > /dev/null 2>&1 || fail "etc-reset without a path succeeded"

report=$("$COMMANDS/etc-prune")
[ -e "$UPPER/ssh/sshd_config" ] || fail "etc-prune removed something without 'apply'"
grep -q "identical to image   ssh/sshd_config" <<< "$report" || fail "prune missed an identical copy"
grep -q "identical to image   os-release" <<< "$report" || fail "prune missed an identical link"
grep -q "hides nothing        gone-from-image" <<< "$report" || fail "prune missed a deletion that hides nothing"
! grep -q locale.conf <<< "$report" || fail "prune offered a deletion that still hides a file"
! "$COMMANDS/etc-prune" everything > /dev/null 2>&1 || fail "etc-prune accepted an unknown argument"

"$COMMANDS/etc-prune" apply > /dev/null
{ [ ! -e "$UPPER/ssh/sshd_config" ] && [ ! -L "$UPPER/os-release" ] && [ ! -e "$UPPER/gone-from-image" ]; } || fail "prune apply left a dead entry"
{ [ -c "$UPPER/locale.conf" ] && [ -L "$UPPER/systemd/system/a.service" ]; } || fail "prune apply removed a live override"
report=$("$COMMANDS/etc-prune")
[[ $report == *"nothing to prune"* ]] || fail "a second prune found something"

rm -rf "$UPPER"
! "$COMMANDS/etc-list" > /dev/null 2>&1 || fail "etc-list succeeded without an upper layer"

echo "etc-commands: ok"
