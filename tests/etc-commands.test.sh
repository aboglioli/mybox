#!/usr/bin/env bash
# Tests that list, reset and prune read the upper layer of /etc correctly,
# symbolic links and deletions included, that reset and prune only queue, and
# that what applies the queue never leaves the layer.
set -euo pipefail
shopt -s inherit_errexit

# A deletion is a character device 0:0, which only root may create. A user
# namespace is enough.
[ "$(id -u)" -eq 0 ] || exec unshare --user --map-root-user -- "$0" "$@"

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly COMMANDS=$PWD/system/usr/libexec/mybox

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export MYBOX_STATE=$WORK/state MYBOX_LOWER=$WORK/lower
readonly UPPER=$MYBOX_STATE/etc/diff LOWER=$MYBOX_LOWER/etc QUEUE=$MYBOX_STATE/etc/reset.queue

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
# What a daemon leaves in /etc is no file, and is listed all the same.
mkfifo "$UPPER/ssh/agent.socket"
echo image > "$LOWER/ssh/moduli";        mkfifo "$UPPER/ssh/moduli"
echo precious > "$WORK/outside/file"

expected="deleted  gone-from-image
changed  hosts
deleted  locale.conf
changed  localtime
local    my file.conf
same     os-release
local    ssh/agent.socket
changed  ssh/moduli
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
ln -s "$WORK/outside" "$UPPER/escape"
! "$COMMANDS/etc-reset" escape/file > /dev/null 2>&1 || fail "etc-reset queued a path through a symbolic link"
[ ! -e "$QUEUE" ] || fail "a refused path was queued: $(cat "$QUEUE")"

"$COMMANDS/etc-reset" /etc/hosts "my file.conf" etc/localtime escape > /dev/null
[ "$("$COMMANDS/etc-reset" --list)" = "hosts
my file.conf
localtime
escape" ] || fail "the queue holds: $("$COMMANDS/etc-reset" --list)"
{ [ -e "$UPPER/hosts" ] && [ -L "$UPPER/localtime" ]; } || fail "etc-reset changed the layer while it is mounted"
[[ $("$COMMANDS/etc-reset" hosts) == *"already queued"* ]] || fail "a path was queued twice"
[[ $("$COMMANDS/etc-reset" /etc/passwd) == *"already comes from the image"* ]] || fail "an unchanged path was queued"

"$COMMANDS/etc-reset" --cancel > /dev/null
[ -z "$("$COMMANDS/etc-reset" --list)" ] || fail "the queue survived a cancel"
"$COMMANDS/apply-etc-reset"
[ -e "$UPPER/hosts" ] || fail "a cancelled reset was applied"

# What the queue holds when the box starts is not trusted: it is checked again.
"$COMMANDS/etc-reset" /etc/hosts "my file.conf" etc/localtime escape > /dev/null
mkdir "$UPPER/replaced"; echo box > "$UPPER/replaced/file"; echo precious > "$WORK/outside/replaced-file"
printf '%s\n' ../outside/file /etc/hosts replaced/file >> "$QUEUE"
mv "$UPPER/replaced" "$UPPER/replaced.real"; ln -s "$WORK/outside" "$UPPER/replaced"
report=$("$COMMANDS/apply-etc-reset") || fail "apply-etc-reset failed"
for gone in hosts "my file.conf" localtime escape; do
    { [ ! -e "$UPPER/$gone" ] && [ ! -L "$UPPER/$gone" ]; } || fail "$gone was not reset"
done
[ -f "$WORK/outside/file" ] || fail "a queued path left the layer"
[ -f "$WORK/outside/replaced-file" ] || fail "a queued path followed a symbolic link out of the layer"
[ "$(grep -c "skipped the unsafe path" <<< "$report")" -eq 3 ] || fail "unsafe paths were not reported: $report"
[ ! -e "$QUEUE" ] || fail "the queue was not emptied"
rm "$UPPER/replaced"; rm -r "$UPPER/replaced.real"
"$COMMANDS/apply-etc-reset" || fail "apply-etc-reset fails without a queue"
! "$COMMANDS/etc-reset" > /dev/null 2>&1 || fail "etc-reset without a path succeeded"

report=$("$COMMANDS/etc-prune")
grep -q "identical to image   ssh/sshd_config" <<< "$report" || fail "prune missed an identical copy"
grep -q "identical to image   os-release" <<< "$report" || fail "prune missed an identical link"
grep -q "hides nothing        gone-from-image" <<< "$report" || fail "prune missed a deletion that hides nothing"
! grep -q locale.conf <<< "$report" || fail "prune offered a deletion that still hides a file"
! "$COMMANDS/etc-prune" everything > /dev/null 2>&1 || fail "etc-prune accepted an unknown argument"
[ ! -e "$QUEUE" ] || fail "etc-prune queued something without 'apply'"

"$COMMANDS/etc-prune" apply > /dev/null
[ -e "$UPPER/ssh/sshd_config" ] || fail "prune apply changed the layer while it is mounted"
report=$("$COMMANDS/etc-prune")
[[ $report == *"nothing to prune"* ]] || fail "prune offers again what is already queued: $report"
"$COMMANDS/apply-etc-reset" > /dev/null
{ [ ! -e "$UPPER/ssh/sshd_config" ] && [ ! -L "$UPPER/os-release" ] && [ ! -e "$UPPER/gone-from-image" ]; } || fail "prune apply left a dead entry"
{ [ -c "$UPPER/locale.conf" ] && [ -L "$UPPER/systemd/system/a.service" ]; } || fail "prune apply removed a live override"

rm -rf "$UPPER"
! "$COMMANDS/etc-list" > /dev/null 2>&1 || fail "etc-list succeeded without an upper layer"

echo "etc-commands: ok"
