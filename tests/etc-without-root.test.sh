#!/usr/bin/env bash
# Tests what list, prune and diff do for a user who may not read all of /etc:
# they answer for the rest, name what they left out, and never call a file
# they could not read changed.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly COMMANDS=$PWD/system/usr/libexec/mybox

if [ "$(id -u)" -eq 0 ]; then
    echo "etc-without-root: skip, root reads every file"
    exit 0
fi

WORK=$(mktemp -d)
trap 'chmod -R u+rwx "$WORK"; rm -rf "$WORK"' EXIT
export MYBOX_STATE=$WORK/state MYBOX_LOWER=$WORK/lower MYBOX_ETC=$WORK/etc
readonly UPPER=$MYBOX_STATE/etc/diff LOWER=$MYBOX_LOWER/etc ETC=$MYBOX_ETC

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$UPPER/private" "$LOWER/private" "$ETC/private"
echo image > "$LOWER/hosts";         echo box > "$UPPER/hosts";          echo box > "$ETC/hosts"
echo image > "$LOWER/sudoers";       echo image > "$UPPER/sudoers";      echo image > "$ETC/sudoers"
echo image > "$LOWER/shadow";        echo boxed > "$UPPER/shadow";       echo boxed > "$ETC/shadow"
echo image > "$LOWER/private/key";   echo box > "$UPPER/private/key";    echo box > "$ETC/private/key"
echo box > "$UPPER/added";           echo box > "$ETC/added"
echo image > "$LOWER/issue";         echo image > "$UPPER/issue";        echo image > "$ETC/issue"

listing=$("$COMMANDS/etc-list" 2>&1)
[[ $listing != *denied* && $listing != *mybox:* ]] || fail "readable files are reported as denied: $listing"

chmod 000 "$UPPER/sudoers" "$LOWER/sudoers" "$ETC/sudoers" "$LOWER/shadow" "$UPPER/private" "$LOWER/private" "$ETC/private"

expected="local    added
changed  hosts
same     issue
denied   private/
denied   shadow
denied   sudoers"
listing=$("$COMMANDS/etc-list" 2> "$WORK/note") || fail "etc-list fails when a file cannot be read"
[ "$listing" = "$expected" ] || fail "etc-list printed:
$listing"
grep -q sudo "$WORK/note" || fail "etc-list does not say that root would see more"

pruning=$("$COMMANDS/etc-prune" 2> "$WORK/note") || fail "etc-prune fails when a file cannot be read"
[[ $pruning != *sudoers* ]] || fail "etc-prune judged a file it could not read: $pruning"
grep -q sudo "$WORK/note" || fail "etc-prune does not say that root would see more"

output=$("$COMMANDS/etc-diff" 2> "$WORK/note") || fail "etc-diff fails when a file cannot be read"
expected="Only in $ETC: added
Files $LOWER/hosts and $ETC/hosts differ
Not compared: /etc/private
Not compared: /etc/sudoers
Not compared: /etc/shadow"
[ "$(sort <<< "$output")" = "$(sort <<< "$expected")" ] || fail "etc-diff printed:
$output"
[ "$(cat "$WORK/note")" = "mybox: what was not compared needs root to be read: sudo mybox diff" ] || fail "etc-diff said: $(cat "$WORK/note")"

if output=$("$COMMANDS/etc-diff" /etc/sudoers 2>&1); then fail "a file that cannot be read compares"; fi
[ "$output" = "mybox: /etc/sudoers needs root to be read: sudo mybox diff /etc/sudoers" ] || fail "etc-diff said: $output"
if output=$("$COMMANDS/etc-diff" private/key 2>&1); then fail "a file in a closed directory compares"; fi
[[ $output == *"needs root"* ]] || fail "etc-diff said: $output"

output=$("$COMMANDS/etc-diff" added) || fail "a file that only the box has does not compare"
[[ $output == *"+box"* ]] || fail "a file that only the box has is not shown: $output"

chmod 555 "$MYBOX_STATE/etc"
# refused <what to run again> <command> [argument]: the command ends without
# root and names the command to run with sudo.
refused() {
    local hint=$1 command=$2 output
    shift 2
    if output=$("$COMMANDS/$command" "$@" 2>&1); then fail "$command $* worked without root"; fi
    [[ $output == *"mybox: run as root: sudo mybox $hint" ]] || fail "$command $* said: $output"
}
refused "reset ..." etc-reset hosts
refused "reset-cancel" etc-reset --cancel
refused "prune apply" etc-prune apply
[ ! -e "$MYBOX_STATE/etc/reset.queue" ] || fail "a refused command queued something"
"$COMMANDS/etc-reset" --list > /dev/null || fail "the queue cannot be read without root"

echo "etc-without-root: ok"
