#!/usr/bin/env bash
# Tests user-setup against stubs of the account tools that work on a passwd
# and a group file in a temporary directory: which account it settles on, what
# it writes for that account, and that a second boot changes nothing.
# The single-quoted texts below are stubs and account lines, written out on purpose.
# shellcheck disable=SC2016
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly SETUP=$PWD/system/usr/libexec/mybox/user-setup

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export DB=$WORK/db LOG=$WORK/log
export MYBOX_ROOT=$WORK/root MYBOX_INIT_ENVIRON=$WORK/environ
readonly ROOT=$MYBOX_ROOT

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$WORK/bin"
cat > "$WORK/bin/getent" <<'STUB'
#!/usr/bin/env bash
line=$(awk -F: -v key="$2" '$1 == key || $3 == key' "$DB/$1" | head -n 1)
[ -n "$line" ] || exit 2
echo "$line"
STUB
cat > "$WORK/bin/useradd" <<'STUB'
#!/usr/bin/env bash
echo "useradd $*" >> "$LOG"
while [ $# -gt 1 ]; do
    case $1 in
        -u) uid=$2; shift ;;
        -g) gid=$2; shift ;;
        -s) shell=$2; shift ;;
    esac
    shift
done
echo "$1:x:$uid:$gid::/home/$1:$shell" >> "$DB/passwd"
STUB
cat > "$WORK/bin/groupadd" <<'STUB'
#!/usr/bin/env bash
echo "groupadd $*" >> "$LOG"
gid=900
[ "$1" != -g ] || gid=$2
echo "${!#}:x:$gid:" >> "$DB/group"
STUB
cat > "$WORK/bin/gpasswd" <<'STUB'
#!/usr/bin/env bash
echo "gpasswd $*" >> "$LOG"
case $1 in
    -a) sed -i "s/^\($3:.*\)\$/\1$2,/" "$DB/group" ;;
    -d) sed -i "/^$3:/s/\(:\|,\)$2,/\1/" "$DB/group" ;;
    *) exit 2 ;;
esac
STUB
cat > "$WORK/bin/id" <<'STUB'
#!/usr/bin/env bash
grep -q "^$2:" "$DB/passwd" || exit 1
awk -F: -v user="$2" '$4 ~ "(^|,)" user "(,|$)" { printf "%s ", $1 }' "$DB/group"
echo
STUB
cat > "$WORK/bin/install" <<'STUB'
#!/usr/bin/env bash
arguments=()
while [ $# -gt 0 ]; do
    case $1 in
        -o | -g) echo "owner $1 $2 ${!#}" >> "$LOG"; shift ;;
        *) arguments+=("$1") ;;
    esac
    shift
done
exec /usr/bin/install "${arguments[@]}"
STUB
for tool in passwd loginctl; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "$LOG"\n' "$tool" > "$WORK/bin/$tool"
done
chmod +x "$WORK"/bin/*
export PATH=$WORK/bin:$PATH

# new_box [VARIABLE=value]...: an image without a login user, and the
# environment podman gives the container.
new_box() {
    rm -rf "$ROOT" "$DB"
    mkdir -p "$ROOT/etc" "$ROOT/usr/share/mybox/user-groups.d" "$DB"
    printf '%s\n' 'root:x:0:0::/root:/bin/bash' 'git:x:970:970::/:/usr/bin/git-shell' > "$DB/passwd"
    printf '%s\n' 'root:x:0:' 'wheel:x:998:' 'video:x:985:' 'render:x:989:' 'input:x:994:' 'kvm:x:992:' 'audio:x:996:' 'docker:x:950:' > "$DB/group"
    : > "$MYBOX_INIT_ENVIRON"
    [ $# -eq 0 ] || printf '%s\0' "$@" > "$MYBOX_INIT_ENVIRON"
}

boot() { : > "$LOG"; "$SETUP" > "$WORK/out" 2>&1 || fail "user-setup failed: $(cat "$WORK/out")"; }
account_of_uid_1000() { awk -F: '$3 == 1000 { print $1 }' "$DB/passwd"; }
groups_of() { "$WORK/bin/id" -nG "$1"; }

new_box MYBOX_HOST_USER=alan OTHER=ignored
boot
[ "$(account_of_uid_1000)" = alan ] || fail "the account was not named after the host user"
grep -q '^alan:x:1000:1000::/home/alan:/usr/bin/fish$' "$DB/passwd" || fail "wrong account: $(cat "$DB/passwd")"
grep -q '^passwd -d alan$' "$LOG" || fail "the password was not emptied"
[ "$(cat "$ROOT/etc/sudoers.d/alan")" = "alan ALL=(ALL) NOPASSWD: ALL" ] || fail "wrong sudo rule"
[ "$(stat -c %a "$ROOT/etc/sudoers.d/alan")" = 440 ] || fail "sudo ignores a rule file that is not 0440"
{ [ "$(cat "$ROOT/etc/subuid")" = alan:100000:65536 ] && [ "$(cat "$ROOT/etc/subgid")" = alan:100000:65536 ]; } || fail "no subordinate ids"
[ "$(groups_of alan)" = "wheel video render input kvm audio " ] || fail "wrong groups: $(groups_of alan)"
grep -q '^gpasswd -a alan docker$' "$LOG" && fail "the user joined a group nobody asked for"
[ -e "$ROOT/var/lib/systemd/linger/alan" ] || fail "no linger file"
grep -q '^loginctl enable-linger alan$' "$LOG" || fail "a running logind was not told about linger"
[ -d "$ROOT/srv/users/1000" ] || fail "no service directory"
grep -q "^owner -o 1000 $ROOT/srv/users/1000$" "$LOG" || fail "the service directory was not given to the user"
[ ! -e "$ROOT/etc/ssh/authorized_keys.d" ] || fail "an authorized_keys file was written without keys"

boot
grep -qE '^(useradd|groupadd|gpasswd|passwd) ' "$LOG" && fail "a second boot changed accounts: $(cat "$LOG")"
[ "$(wc -l < "$ROOT/etc/subuid")" -eq 1 ] || fail "a second boot repeated the subordinate ids"

echo "extra:x:940:" >> "$DB/group"
printf '%s\n' '# groups of a variant' 'extra   # with a comment' 'not-in-this-image' > "$ROOT/usr/share/mybox/user-groups.d/variant.conf"
boot
[ "$(grep '^gpasswd ' "$LOG")" = "gpasswd -a alan extra" ] || fail "a later boot did not join exactly the new group: $(cat "$LOG")"

echo "local:x:941:" >> "$DB/group"
mkdir -p "$ROOT/etc/mybox/user-groups.d"
echo local > "$ROOT/etc/mybox/user-groups.d/50-local.conf"
boot
grep -qx "gpasswd -a alan local" "$LOG" || fail "a group the box declares in /etc was not joined: $(cat "$LOG")"

# A group that is no longer listed is left; one the owner joined by hand, and
# so was never listed, is kept.
"$WORK/bin/gpasswd" -a alan docker
rm "$ROOT/usr/share/mybox/user-groups.d/variant.conf"
boot
[ "$(grep '^gpasswd ' "$LOG")" = "gpasswd -d alan extra" ] || fail "the user did not leave exactly the group that is no longer listed: $(cat "$LOG")"
[ "$(groups_of alan)" = "wheel video render input kvm audio docker local " ] || fail "wrong groups after a list went: $(groups_of alan)"
boot
grep -q '^gpasswd ' "$LOG" && fail "a boot with nothing to change touched the groups: $(cat "$LOG")"

# A box from before the record has none: nothing is removed on a guess.
"$WORK/bin/gpasswd" -a alan extra
rm "$ROOT/var/lib/mybox/user-groups"
boot
grep -q '^gpasswd ' "$LOG" && fail "a group was removed without a record that it was ever listed: $(cat "$LOG")"
[ "$(sort "$ROOT/var/lib/mybox/user-groups" | tr '\n' ' ')" = "audio input kvm local render video wheel " ] || fail "wrong record: $(cat "$ROOT/var/lib/mybox/user-groups")"

for unusable in John.Doe 9lives git "a b" "$(printf 'x%.0s' {1..33})"; do
    new_box "MYBOX_HOST_USER=$unusable"
    boot
    [ "$(account_of_uid_1000)" = user ] || fail "host user '$unusable' did not fall back to 'user'"
done

new_box
printf '%s\n' root:0:65536 user:100000:65536 > "$ROOT/etc/subuid"
boot
[ "$(account_of_uid_1000)" = user ] || fail "without any name the account is not 'user'"
[ "$(cat "$ROOT/etc/subuid")" = $'root:0:65536\nuser:100000:65536' ] || fail "ranges that were already there were not kept as they are: $(cat "$ROOT/etc/subuid")"
[ "$(cat "$ROOT/etc/subgid")" = user:100000:65536 ] || fail "no subordinate group ids"

new_box MYBOX_HOST_USER=alan MYBOX_USER=dev MYBOX_SHELL=/usr/bin/bash
boot
grep -q '^dev:x:1000:1000::/home/dev:/usr/bin/bash$' "$DB/passwd" || fail "MYBOX_USER and MYBOX_SHELL were not used"

new_box MYBOX_USER=fromcontainer
MYBOX_USER=fromunit "$SETUP" > /dev/null 2>&1
[ "$(account_of_uid_1000)" = fromunit ] || fail "a variable of the unit did not win over the container's"

new_box MYBOX_HOST_USER=alan "MYBOX_AUTHORIZED_KEYS=ssh-ed25519 AAAA one,ssh-ed25519 BBBB two"
boot
new_box MYBOX_USER=renamed "MYBOX_AUTHORIZED_KEYS=ssh-ed25519 AAAA one,ssh-ed25519 BBBB two"
echo 'alan:x:1000:1000::/home/alan:/usr/bin/fish' >> "$DB/passwd"
boot
grep -q '^useradd ' "$LOG" && fail "an account was created although the uid has an owner"
grep -q "uid 1000 already owned by 'alan'" "$WORK/out" || fail "keeping the owner of the uid was not reported"
[ "$(groups_of alan)" = "wheel video render input kvm audio " ] || fail "the owner of the uid did not get the groups"
[ "$(cat "$ROOT/etc/ssh/authorized_keys.d/alan")" = $'ssh-ed25519 AAAA one\nssh-ed25519 BBBB two' ] || fail "the keys were not written for the account that logs in"
[ ! -e "$ROOT/etc/ssh/authorized_keys.d/renamed" ] || fail "keys were written for a name without an account"
[ -e "$ROOT/var/lib/systemd/linger/alan" ] || fail "linger was not enabled for the owner of the uid"

echo "user-setup: ok"
