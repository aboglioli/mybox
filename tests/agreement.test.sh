#!/usr/bin/env bash
# Values that two files must agree on but cannot share: one side is a quadlet
# or a unit, the other a script that runs somewhere else. Each side states the
# value; this compares them, so that changing one without the other fails
# here and not in a box.
# The single-quoted texts below are patterns, with $ and \ meant for sed.
# shellcheck disable=SC2016,SC1003
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

readonly QUADLET='mybox@.container'
readonly SCRIPTS=system/usr/libexec/mybox
readonly UNITS=system/usr/lib/systemd/system
readonly HEALTH_CHECKS=system/usr/lib/mybox/health.d

fail() { echo "FAIL: $*" >&2; exit 1; }

# value_of <file> <extended regex with one group>: the group of the only
# line that matches. No match, or two, is a failure: the comparison would be
# of something else than intended.
value_of() {
    local file=$1 pattern=$2 matches
    matches=$(sed -nE "s~^$pattern\$~\\1~p" "$file")
    [ -n "$matches" ] || fail "$file has no line like: $pattern"
    [ "$(wc -l <<< "$matches")" -eq 1 ] || fail "$file has several lines like: $pattern"
    echo "$matches"
}

# agree <what> <expected> (<file> <regex>)...: every file states the expected
# value. Each value is read in a statement of its own, so that a missing line
# ends the test instead of comparing an empty text.
agree() {
    local what=$1 expected=$2 actual
    shift 2
    while [ $# -gt 0 ]; do
        actual=$(value_of "$1" "$2")
        [ "$actual" = "$expected" ] || fail "$what: $1 says '$actual' where the other side says '$expected'"
        shift 2
    done
}

image=$(value_of "$QUADLET" 'Image=(.*)')
agree "the image a box runs, a local build tags and the boot check replaces" "$image" \
    justfile 'mybox_image := env_var_or_default\("MYBOX_IMAGE", "(.*)"\)' \
    tests/image/check-boot.sh 'readonly IMAGE=\$\{MYBOX_IMAGE:-(.*)\}' \
    tests/image/check-boot.sh ' +(.*)\) word=\$IMAGE ;;'

state=$(value_of "$QUADLET" 'Volume=/srv/users/%U/%i:(.*)')
agree "where the state of the box is mounted" "$state" \
    "$SCRIPTS/preinit" 'readonly STATE=(.*)' \
    Containerfile 'RUN mkdir -p (/[^ /]*) && \\' \
    "$SCRIPTS/etc-list" 'readonly UPPER=\$\{MYBOX_STATE:-(.*)\}/etc/diff' \
    "$SCRIPTS/etc-reset" 'readonly UPPER=\$\{MYBOX_STATE:-(.*)\}/etc/diff' \
    "$SCRIPTS/etc-prune" 'readonly UPPER=\$\{MYBOX_STATE:-(.*)\}/etc/diff' \
    "$SCRIPTS/apply-etc-reset" 'readonly UPPER=\$\{MYBOX_STATE:-(.*)\}/etc/diff'

queue=$(value_of "$SCRIPTS/etc-reset" 'readonly QUEUE=\$\{MYBOX_STATE:-.*\}(/.*)')
agree "where the resets of /etc wait for a restart" "$queue" \
    "$SCRIPTS/apply-etc-reset" 'readonly QUEUE=\$\{MYBOX_STATE:-.*\}(/.*)'

apply=$(value_of "$SCRIPTS/preinit" 'readonly APPLY_ETC_RESET=(.*)')
[ -x "system$apply" ] || fail "the pre-init applies resets with $apply, which the image does not ship"

agree "the first program of the box" /usr/libexec/mybox/preinit "$QUADLET" 'Exec=(.*)'
[ -x "$SCRIPTS/preinit" ] || fail "the pre-init is not executable"

runtime=$(value_of "$SCRIPTS/preinit" 'readonly RUNTIME=(.*)')
agree "where the image's /etc is published" "$runtime/lower" \
    "$SCRIPTS/etc-list" 'readonly LOWER=\$\{MYBOX_LOWER:-(.*)\}/etc' \
    "$SCRIPTS/etc-diff" 'readonly LOWER=\$\{MYBOX_LOWER:-(.*)\}/etc' \
    "$SCRIPTS/etc-prune" 'readonly LOWER=\$\{MYBOX_LOWER:-(.*)\}/etc' \
    "$SCRIPTS/health-check" 'readonly LOWER=\$\{MYBOX_LOWER:-(.*)\}/etc'

uid=$(value_of "$QUADLET" 'UserNS=keep-id:uid=([0-9]+),gid=[0-9]+')
agree "the uid of the login user, which the host account is mapped to" "$uid" \
    "$QUADLET" 'UserNS=keep-id:uid=[0-9]+,gid=([0-9]+)' \
    "$SCRIPTS/user-setup" ' +uid=\$\{MYBOX_UID:-([0-9]+)\}' \
    "$SCRIPTS/user-setup" ' +gid=\$\{MYBOX_GID:-([0-9]+)\}' \
    "$SCRIPTS/homebrew-setup" ' +echo ([0-9]+)' \
    "$SCRIPTS/health-check" 'readonly LOGIN_UID=([0-9]+)'

port=$(value_of system/etc/ssh/sshd_config.d/50-mybox.conf 'Port ([0-9]+)')
agree "the port sshd listens on and the host publishes" "$port" \
    container/85-ports.conf 'PublishPort=[0-9]+:([0-9]+)'

marker=$(value_of "$SCRIPTS/homebrew-setup" 'readonly BUNDLE_MARKER=\$\{BUNDLE_MARKER:-(.*)\}')
agree "the marker of the installed Brewfile" "$marker" \
    "$UNITS/mybox-homebrew.service" 'ConditionPathExists=\|!(/var/.*)' \
    "$HEALTH_CHECKS/20-homebrew" 'readonly MARKER=(.*)'
marker=$(value_of "$SCRIPTS/flatpak-setup" 'readonly MARKER=(.*)')
agree "the marker of the added Flathub remote" "$marker" \
    "$UNITS/flatpak-setup.service" 'ConditionPathExists=!(.*)' \
    "$HEALTH_CHECKS/20-flathub" 'readonly MARKER=(.*)'

parent=$(value_of "$SCRIPTS/homebrew-setup" 'readonly PARENT=\$\{HOMEBREW_PARENT:-(.*)\}')
agree "where brew is installed, looked for and put in PATH" "$parent/.linuxbrew/bin/brew" \
    "$UNITS/mybox-homebrew.service" 'ConditionPathExists=\|!(/home/.*)' \
    system/etc/profile.d/homebrew.sh 'if \[ -x ([^ ]+) \].*' \
    system/etc/fish/conf.d/60-homebrew.fish 'if test -x ([^;]+);.*'

default_drop_ins=$(value_of host/install-box 'readonly DEFAULT_DROP_INS=\$\{MYBOX_DROPINS:-(.*)\}')
for drop_in in $default_drop_ins; do
    [ -f "container/$drop_in.conf" ] || fail "the default set of install-box names container/$drop_in.conf, which does not exist"
done

echo "agreement: ok"
