#!/usr/bin/env bash
# Tests that etc-diff treats a difference as an answer, not as a failure, and
# fails only when the comparison cannot be made.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly DIFF=$PWD/system/usr/libexec/mybox/etc-diff

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export MYBOX_LOWER=$WORK/lower MYBOX_ETC=$WORK/etc

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$MYBOX_LOWER/etc/ssh" "$MYBOX_ETC/ssh"
echo image > "$MYBOX_LOWER/etc/same";         echo image > "$MYBOX_ETC/same"
echo image > "$MYBOX_LOWER/etc/ssh/changed";  echo box > "$MYBOX_ETC/ssh/changed"
echo box > "$MYBOX_ETC/added"
ln -s /run/nowhere "$MYBOX_LOWER/etc/runtime-link"; ln -s /run/nowhere "$MYBOX_ETC/runtime-link"
echo secret > "$MYBOX_LOWER/outside"; echo other secret > "$WORK/outside-of-etc"

output=$("$DIFF" ssh/changed) || fail "a changed file is reported as a failure"
[[ $output == *"-image"*"+box"* ]] || fail "the change is not shown: $output"
for spelling in /etc/ssh/changed etc/ssh/changed /ssh/changed; do
    output=$("$DIFF" "$spelling") || fail "'$spelling' is not accepted"
    [[ $output == *"+box"* ]] || fail "'$spelling' selects another file"
done
[ -z "$("$DIFF" same)" ] || fail "an unchanged file shows a difference"

output=$("$DIFF") || fail "differences in the tree are reported as a failure"
[[ $output == *ssh/changed* && $output == *added* && $output != *same* ]] || fail "the tree comparison is wrong: $output"
[[ $output != *runtime-link* ]] || fail "a link to a runtime path was followed: $output"

if output=$("$DIFF" missing 2>&1); then fail "a file that is in neither tree compares"; fi
[[ $output == *"No such file"* && $output != *root* ]] || fail "a missing file is explained wrongly: $output"
if "$DIFF" one two > /dev/null 2>&1; then fail "two paths were accepted"; fi
ln -s "$WORK/outside-of-etc" "$WORK/outside"
if output=$("$DIFF" ../outside 2>&1); then fail "a path outside /etc was compared"; fi
[[ $output != *secret* ]] || fail "a file outside /etc was shown"
if MYBOX_LOWER=$WORK/none "$DIFF" > /dev/null 2>&1; then fail "a comparison without the image's /etc succeeded"; fi

echo "etc-diff: ok"
