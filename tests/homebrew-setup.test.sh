#!/usr/bin/env bash
# Tests homebrew-setup against stubs of getent, runuser, chown, git and brew
# in a temporary directory: what it runs and in which order, that a second
# run does nothing, and that a failed bundle is retried without a new clone.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly SETUP=$PWD/system/usr/libexec/mybox/homebrew-setup

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$WORK/bin"
cat > "$WORK/bin/getent" <<STUB
#!/usr/bin/env bash
case "\$2" in
    1000) echo "alice:x:1000:1000::$WORK/home/alice:/bin/bash" ;;
    1234) echo "carol:x:1234:1234::$WORK/home/carol:/bin/bash" ;;
    *) exit 2 ;;
esac
STUB
cat > "$WORK/bin/runuser" <<'STUB'
#!/usr/bin/env bash
echo "as $2" >> "$LOG"
shift 3
exec "$@"
STUB
cat > "$WORK/bin/chown" <<'STUB'
#!/usr/bin/env bash
echo "chown $*" >> "$LOG"
STUB
cat > "$WORK/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "git $*" >> "$LOG"
destination=${!#}
mkdir -p "$destination/bin"
cat > "$destination/bin/brew" <<'BREW'
#!/usr/bin/env bash
echo "brew $*" >> "$LOG"
case "$1" in
    --version) printf 'Homebrew 9.9.9\nHomebrew/homebrew-core (no Git repository)\n' ;;
    bundle) [ -z "${FAIL_BUNDLE:-}" ] || exit 1 ;;
esac
BREW
chmod +x "$destination/bin/brew"
STUB
chmod +x "$WORK"/bin/*

export PATH=$WORK/bin:$PATH
export LOG=$WORK/log
export HOMEBREW_PARENT=$WORK/linuxbrew
export BREWFILE=$WORK/Brewfile
export MYBOX_MARKS=$WORK/state
readonly BUNDLE_MARKER=$MYBOX_MARKS/homebrew-bundle.done
export MYBOX_INIT_ENVIRON=$WORK/environ
readonly PREFIX=$HOMEBREW_PARENT/.linuxbrew
: > "$BREWFILE"
: > "$MYBOX_INIT_ENVIRON"

run() { : > "$LOG"; "$SETUP" > "$WORK/out" 2>&1; }
position() { grep -n -m1 "$1" "$LOG" | cut -d: -f1; }
last_position() { grep -n "$1" "$LOG" | tail -n 1 | cut -d: -f1; }

run || fail "the first run failed: $(cat "$WORK/out")"
[ -x "$PREFIX/bin/brew" ] || fail "bin/brew was not linked"
[ -e "$BUNDLE_MARKER" ] || fail "the bundle marker was not written"
grep -q "^chown 1000:1000 $HOMEBREW_PARENT $PREFIX$" "$LOG" || fail "the prefix was not given to the user: $(cat "$LOG")"
grep -q "^git clone --quiet https://github.com/Homebrew/brew $PREFIX/Homebrew$" "$LOG" || fail "brew was not cloned from its repository"
grep -q "^brew bundle install --file $BREWFILE$" "$LOG" || fail "the bundle did not run on the Brewfile"
[ "$(grep '^as ' "$LOG" | sort -u)" = "as alice" ] || fail "something ran as another user than the owner of the uid"
[ "$(position '^git clone')" -lt "$(position 'brew update --force')" ] || fail "update ran before the clone"
[ "$(position 'brew update --force')" -lt "$(position 'brew bundle')" ] || fail "the bundle ran before the update"
[ "$(position 'brew bundle')" -lt "$(last_position 'cleanup --prune=all --scrub')" ] || fail "downloads were not dropped after the bundle"
[ "$(grep -c 'cleanup --prune=all --scrub' "$LOG")" -eq 2 ] || fail "expected a cleanup after the install and after the bundle"
grep -q "^brew autoremove" "$LOG" || fail "orphaned dependencies were not removed"
grep -q "^homebrew-setup: Homebrew 9.9.9 installed for alice$" "$WORK/out" || fail "the installed version was not reported: $(cat "$WORK/out")"

run || fail "the second run failed: $(cat "$WORK/out")"
[ ! -s "$LOG" ] || fail "a second run did something: $(cat "$LOG")"

rm "$BUNDLE_MARKER"
run || fail "running the bundle again failed: $(cat "$WORK/out")"
grep -q '^brew bundle' "$LOG" || fail "the bundle did not run again without its marker"
grep -q '^git clone' "$LOG" && fail "an installed Homebrew was cloned again"

rm -rf "$HOMEBREW_PARENT" "$BUNDLE_MARKER"
FAIL_BUNDLE=1 run && fail "a failing bundle was reported as success"
[ ! -e "$BUNDLE_MARKER" ] || fail "a failed bundle left its marker"
run || fail "the retry after a failed bundle failed: $(cat "$WORK/out")"
grep -q '^git clone' "$LOG" && fail "the retry cloned Homebrew again"
[ -e "$BUNDLE_MARKER" ] || fail "the retry did not write the marker"

mkdir -p "$PREFIX/Homebrew/leftover"
rm -f "$PREFIX/bin/brew" "$BUNDLE_MARKER"
run || fail "the run after an interrupted install failed: $(cat "$WORK/out")"
[ ! -e "$PREFIX/Homebrew/leftover" ] || fail "an interrupted install was not started over"

rm -rf "$HOMEBREW_PARENT" "$BUNDLE_MARKER"
printf 'MYBOX_UID=1234\0' > "$MYBOX_INIT_ENVIRON"
run || fail "the run for the uid of the container failed: $(cat "$WORK/out")"
grep -q "^chown 1234:1234 " "$LOG" || fail "the uid of the container's environment was not used"
MYBOX_UID=1000 run || fail "the run for the uid of the unit failed"
printf 'MYBOX_UID=4321\0' > "$MYBOX_INIT_ENVIRON"
run && fail "a uid without an account was accepted"
grep -q "no account with uid 4321" "$WORK/out" || fail "the missing account was not named: $(cat "$WORK/out")"

echo "homebrew-setup: ok"
