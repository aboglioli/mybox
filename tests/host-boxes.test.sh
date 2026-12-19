#!/usr/bin/env bash
# Tests install-box, sync-boxes and box-status against a temporary quadlet
# directory and stubs of systemctl and podman: which links they create, keep
# and remove, and that a real file of the user is never touched.
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly REPOSITORY=$PWD

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export MYBOX_QUADLET_DIR=$WORK/quadlets LOG=$WORK/log
readonly QUADLETS=$MYBOX_QUADLET_DIR
unset MYBOX_DROPINS

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$WORK/bin"
cat > "$WORK/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "systemctl $*" >> "$LOG"
if [ "$2" = is-active ]; then
    case $3 in
        mybox@dev.service) echo active ;;
        *) echo inactive; exit 3 ;;
    esac
fi
STUB
cat > "$WORK/bin/podman" <<'STUB'
#!/usr/bin/env bash
[[ $* == *'name=^dev$'* ]] && echo "Up 2 hours  localhost/image:tag"
exit 0
STUB
chmod +x "$WORK"/bin/*
export PATH=$WORK/bin:$PATH

install_box() { : > "$LOG"; host/install-box "$@" > "$WORK/out" 2>&1; }
drop_ins_of() { (cd "$QUADLETS/mybox@$1.container.d" && echo *.conf); }
target_of() { readlink "$QUADLETS/mybox@$1.container.d/$2.conf"; }

install_box dev || fail "the first install failed: $(cat "$WORK/out")"
[ "$(readlink "$QUADLETS/mybox@.container")" = "$REPOSITORY/mybox@.container" ] || fail "the template does not point at the repository"
[ "$(readlink "$QUADLETS/mybox@dev.container")" = mybox@.container ] || fail "the box is not a link to the template"
[ "$(drop_ins_of dev)" = "01-boot.conf 05-user.conf 20-gpu.conf 30-nvidia.conf 85-ports.conf" ] || fail "wrong default set: $(drop_ins_of dev)"
[ "$(target_of dev 20-gpu)" = "$REPOSITORY/container/20-gpu.conf" ] || fail "a drop-in does not point at the repository"
grep -qx "systemctl --user daemon-reload" "$LOG" || fail "the user manager was not reloaded"

install_box dev +10-gui +50-ssh-keys || fail "adding to the default set failed: $(cat "$WORK/out")"
[ "$(drop_ins_of dev)" = "01-boot.conf 05-user.conf 10-gui.conf 20-gpu.conf 30-nvidia.conf 50-ssh-keys.conf 85-ports.conf" ] || fail "+name did not add to the default set: $(drop_ins_of dev)"

install_box dev 01-boot 20-gpu || fail "an exact set failed: $(cat "$WORK/out")"
[ "$(drop_ins_of dev)" = "01-boot.conf 20-gpu.conf" ] || fail "links outside the set were not removed: $(drop_ins_of dev)"

rm "$QUADLETS/mybox@dev.container.d/20-gpu.conf"
echo "# mine" > "$QUADLETS/mybox@dev.container.d/20-gpu.conf"
echo "# mine too" > "$QUADLETS/mybox@dev.container.d/99-local.conf"
ln -s "$WORK/gone.conf" "$QUADLETS/mybox@dev.container.d/70-gone.conf"
install_box dev 01-boot 20-gpu || fail "an install over local files failed: $(cat "$WORK/out")"
[ ! -L "$QUADLETS/mybox@dev.container.d/20-gpu.conf" ] && [ "$(cat "$QUADLETS/mybox@dev.container.d/20-gpu.conf")" = "# mine" ] || fail "a real file under a shipped name was replaced"
install_box dev 01-boot || fail "an install without the local file's name failed"
[ "$(cat "$QUADLETS/mybox@dev.container.d/20-gpu.conf")" = "# mine" ] && [ -f "$QUADLETS/mybox@dev.container.d/99-local.conf" ] || fail "a real file outside the set was removed"
[ ! -L "$QUADLETS/mybox@dev.container.d/70-gone.conf" ] || fail "a dangling link was left"

MYBOX_DROPINS="05-user" install_box other || fail "an install with another default set failed"
[ "$(drop_ins_of other)" = 05-user.conf ] || fail "MYBOX_DROPINS is not the default set"
[ "$(drop_ins_of dev)" = "01-boot.conf 20-gpu.conf 99-local.conf" ] || fail "installing one box changed another"

for bad in Dev -dev dev- a_b 'x"; touch '"$WORK"'/injected; "' ''; do
    if install_box "$bad"; then fail "'$bad' was accepted as a name"; fi
done
[ ! -e "$WORK/injected" ] || fail "a name ran as a command"
if install_box fresh 01-boot no-such-drop-in; then fail "a drop-in that does not exist was accepted"; fi
[ ! -e "$QUADLETS/mybox@fresh.container" ] || fail "a refused install left a box behind"
if install_box; then fail "an install without a name succeeded"; fi

# A box installed from a checkout that has since moved.
ln -sfn /old/checkout/mybox@.container "$QUADLETS/mybox@.container"
ln -sfn /old/checkout/container/01-boot.conf "$QUADLETS/mybox@dev.container.d/01-boot.conf"
ln -sfn /old/checkout/container/00-removed.conf "$QUADLETS/mybox@dev.container.d/00-removed.conf"
: > "$LOG"
host/sync-boxes > "$WORK/out" 2>&1 || fail "sync failed: $(cat "$WORK/out")"
[ "$(readlink "$QUADLETS/mybox@.container")" = "$REPOSITORY/mybox@.container" ] || fail "sync did not point the template at this checkout"
[ "$(target_of dev 01-boot)" = "$REPOSITORY/container/01-boot.conf" ] || fail "sync did not point a drop-in at this checkout"
[ ! -L "$QUADLETS/mybox@dev.container.d/00-removed.conf" ] || fail "sync left a link to a drop-in that is gone"
[ "$(cat "$QUADLETS/mybox@dev.container.d/20-gpu.conf")" = "# mine" ] || fail "sync touched a real file"
[ "$(drop_ins_of other)" = 05-user.conf ] || fail "sync changed which drop-ins a box selects"
grep -qx "systemctl --user daemon-reload" "$LOG" || fail "sync did not reload the user manager"

status=$(host/box-status) || fail "box-status failed"
grep -qE '^dev +active +Up 2 hours  localhost/image:tag$' <<< "$status" || fail "a running box is not shown: $status"
grep -qE '^other +inactive +-$' <<< "$status" || fail "a stopped box is not shown: $status"
[ "$(wc -l <<< "$status")" -eq 3 ] || fail "the template or something else is listed as a box: $status"

mkdir "$WORK/empty"
if MYBOX_QUADLET_DIR=$WORK/empty host/sync-boxes > /dev/null 2>&1; then fail "sync succeeded without an installation"; fi
[ -z "$(ls -A "$WORK/empty")" ] || fail "a refused sync installed the template"

echo "host-boxes: ok"
