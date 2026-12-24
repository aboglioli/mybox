#!/usr/bin/env bash
# Boots a throwaway box from a built image and checks it while it runs. This
# is the proof for changes to the pre-init, the boot scripts, the units and
# the quadlet, which no test without a boot covers.
#
# The box is started with the command podman's quadlet generator makes of
# mybox@.container, so the template is what is tested. Only what ties it to a
# systemd unit and to /srv/users is replaced: the state is a private
# directory, removed at the end. No drop-in is applied, so no GPU, no ports
# and no host directories are involved.
#
#   boot      first start, the login user, the root model, the `mybox`
#             commands, and that state and identity survive two restarts.
#             Homebrew is masked: about a minute, no downloads.
#   homebrew  a first start that waits for Homebrew and the Brewfile. Needs
#             network, several minutes and about 3 GB below MYBOX_CHECK_DIR.
#
# Usage: check-boot.sh [boot | homebrew]   (default: boot)
# Environment: MYBOX_IMAGE (default ghcr.io/aboglioli/mybox:latest),
#              MYBOX_CHECK_DIR (where the state goes, default /var/tmp)

# The single-quoted commands below are run by the shell of the box, not by this one.
# shellcheck disable=SC2016

set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/../.."

readonly USAGE='usage: check-boot.sh [boot | homebrew]'
readonly IMAGE=${MYBOX_IMAGE:-ghcr.io/aboglioli/mybox:latest}
readonly BOX=mybox-check-$$
readonly BOOT_TIMEOUT_SECONDS=180
readonly HOMEBREW_TIMEOUT_SECONDS=2400
# The box's own 100000 ids below the range user-setup gives the login user, and that range.
readonly NESTED_PODMAN_IDS=165536

# The state directory of the box, set by main; cleanup removes it.
STATE=
# The command that starts the box, set once by read_run_command.
run_command=()
# Checks that passed so far.
passed=0

pass() {
    passed=$((passed + 1))
    echo "ok    $1"
}

fail() {
    echo "check-boot: FAIL $*" >&2
    exit 1
}

# For a box that did not come up: its last lines say why.
fail_with_journal() {
    echo "check-boot: the journal of the box ends with" >&2
    podman exec "$BOX" journalctl --boot --no-pager --lines 30 >&2 || podman logs --tail 30 "$BOX" >&2 || true
    fail "$@"
}

cleanup() {
    podman rm --force --time 10 "$BOX" > /dev/null 2>&1 || true
    # The files belong to ids of the box's user namespace.
    [ -z "$STATE" ] || podman unshare rm -rf "$STATE"
}

# Prints the command of the generated unit, one word per line.
read_generated_command() {
    local units
    units=$(podman run --rm --security-opt label=disable --volume "$PWD:/src:ro" --entrypoint bash "$IMAGE" -c '
        mkdir /tmp/units && cp /src/mybox@.container /tmp/units/ && ln -s mybox@.container /tmp/units/mybox@box.container &&
        QUADLET_UNIT_DIRS=/tmp/units /usr/lib/podman/quadlet -user -dryrun 2> /dev/null') || fail "the quadlet does not parse"
    sed -n 's/^ExecStart=//p' <<< "$units" | tr ' ' '\n'
}

# Fills run_command: the generated one, without what only a systemd unit can
# honour, with this run's name, state directory and image.
read_run_command() {
    local word generated user
    generated=$(read_generated_command)
    user=$(id -un)
    while IFS= read -r word; do
        case $word in
            --replace | --rm | --cgroups=split | --sdnotify=conmon) continue ;;
            ghcr.io/aboglioli/mybox:latest) word=$IMAGE ;;
            *) ;;
        esac
        word=${word//\/srv\/users\/%U\/%i/$STATE}
        word=${word//%i/$BOX}
        word=${word//%u/$user}
        [[ $word != *%* ]] || fail "the quadlet uses a specifier this check does not know: $word"
        run_command+=("$word")
    done <<< "$generated"
    { [ "${run_command[0]:-}" = /usr/bin/podman ] && [ "${run_command[1]:-}" = run ]; } || fail "the generated unit does not start with podman run"
    run_command[0]=podman
}

# start_box [arguments for systemd]: what the unit does before and at its start.
start_box() {
    mkdir -p "$STATE/home" "$STATE/srv"
    touch "$STATE/container.env"
    "${run_command[@]}" "$@" > /dev/null || fail_with_journal "the box did not start"
}

stop_box() {
    podman rm --force --time 45 "$BOX" > /dev/null || fail "the box did not stop"
}

wait_for_boot() {
    local state deadline=$((SECONDS + BOOT_TIMEOUT_SECONDS))
    while [ "$SECONDS" -lt "$deadline" ]; do
        state=$(podman exec "$BOX" systemctl is-system-running 2> /dev/null) || true
        case $state in
            running) return ;;
            degraded) fail_with_journal "units failed: $(podman exec "$BOX" systemctl --failed --no-legend --plain)" ;;
            *) ;;
        esac
        sleep 2
    done
    fail_with_journal "the box did not finish booting in $BOOT_TIMEOUT_SECONDS seconds (state: ${state:-none})"
}

# guest <what must hold> <command>: runs the command as root of the box. A
# failure shows the trace of the command, which says which part did not hold.
guest() {
    local output
    output=$(podman exec "$BOX" bash -xc "$2" 2>&1) || fail "$1"$'\n'"$output"
    pass "$1"
}

# as_user <what must hold> <command>: runs it as the box user, in a login
# shell that is bash whatever the user's own shell is.
as_user() {
    local output
    output=$(podman exec "$BOX" bash -c 'exec runuser -l "$(id -nu 1000)" -s /usr/bin/bash -c "set -x; $1"' bash "$2" 2>&1) || fail "$1"$'\n'"$output"
    pass "$1"
}

read_from_guest() {
    podman exec "$BOX" bash -c "$1"
}

# Podman inside maps the user's subordinate ids, 100000 to 165535, and they
# exist in the box only when the host account has more subordinate ids than
# those. An account with the usual 65536 cannot run it, whatever the image.
check_nested_podman() {
    local mapped_ids
    mapped_ids=$(read_from_guest 'awk "{ ids += \$3 } END { print ids }" /proc/self/uid_map')
    if [ "$mapped_ids" -lt "$NESTED_PODMAN_IDS" ]; then
        echo "skip  rootless podman for the user: this host account gives the box $mapped_ids ids, it needs $NESTED_PODMAN_IDS"
        return
    fi
    as_user "rootless podman works for the user" 'podman info'
}

check_login_user() {
    guest "a login user owns uid 1000" 'id -nu 1000'
    guest "the user is in wheel and the device groups" 'groups=" $(id -nG 1000) "; for group in wheel video render input audio kvm; do [[ $groups == *" $group "* ]] || exit 1; done'
    guest "the user's service directory is its own" '[ "$(stat -c %u /srv/users/1000)" = 1000 ]'
    guest "linger is enabled and the user manager runs" '[ -e "/var/lib/systemd/linger/$(id -nu 1000)" ] && systemctl is-active --quiet user@1000.service'
    as_user "the user has sudo without a password" 'sudo -n true'
    check_nested_podman
    guest "sshd is running" 'systemctl is-active --quiet sshd.service'
    guest "a key logs the user in over ssh, and no password does" 'user=$(id -nu 1000) && ssh-keygen -q -t ed25519 -N "" -f /tmp/check-boot-key && install -D -m 0644 /tmp/check-boot-key.pub "/etc/ssh/authorized_keys.d/$user" && [ "$(ssh -i /tmp/check-boot-key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$user@127.0.0.1" id -u)" = 1000 ] && ! ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PubkeyAuthentication=no -o BatchMode=yes "$user@127.0.0.1" true'
    as_user "a flatpak app is given ten seconds to stop" 'systemd-run --user --quiet --scope --unit app-flatpak-check-1 sleep 30 & sleep 1; [ "$(systemctl --user show app-flatpak-check-1.scope --property TimeoutStopUSec --value)" = 10s ]; status=$?; systemctl --user stop app-flatpak-check-1.scope; exit $status'
    guest "apps that ask the portal are told to prefer dark" '[ "$(gsettings get org.gnome.desktop.interface color-scheme)" = "'"'"'prefer-dark'"'"'" ]'
}

check_root_model() {
    guest "/etc is the overlay over the image's" '[ "$(findmnt -no FSTYPE /etc)" = overlay ] && [ -d /run/mybox/lower/etc ]'
    guest "/usr is read-only" '! touch /usr/check-boot 2> /dev/null'
    guest "/var, /opt, /home and /srv are writable" 'for tree in /var /opt /home /srv; do touch "$tree/.check-boot" && rm "$tree/.check-boot" || exit 1; done'
    guest "the journal is kept in /var" '[ -n "$(ls /var/log/journal)" ]'
    guest "the box has a machine id of its own" '[[ $(cat /etc/machine-id) =~ ^[0-9a-f]{32}$ ]]'
    guest "pacman sees the image's packages" 'pacman -Qq systemd'
}

# The deleted file is one that tmpfiles.d does not copy back from the factory
# tree at every boot, as it does with fstab, hosts or issue.
check_etc_commands() {
    guest "writing to /etc works" 'echo box > /etc/check-boot.conf && echo LANG=C.UTF-8 > /etc/locale.conf && rm /etc/inputrc'
    as_user "mybox list shows what the box changed" 'listing=$(mybox list); for line in "local    check-boot.conf" "changed  locale.conf" "deleted  inputrc" "changed  passwd"; do grep -qxF "$line" <<< "$listing" || exit 1; done'
    as_user "mybox reset refuses to run without root" '! mybox reset /etc/locale.conf'
    as_user "mybox diff names what differs and what it may not read" 'differences=$(mybox diff) && grep -q check-boot.conf <<< "$differences" && grep -qxF "Not compared: /etc/sudoers" <<< "$differences"'
    as_user "mybox diff shows one file, also one only the box has" 'mybox diff /etc/locale.conf | grep -qx "+LANG=C.UTF-8" && mybox diff /etc/check-boot.conf | grep -qx "+box"'
    as_user "mybox diff says that one file needs root" '! complaint=$(mybox diff /etc/sudoers 2>&1) && [ "$complaint" = "mybox: /etc/sudoers needs root to be read: sudo mybox diff /etc/sudoers" ]'
    guest "root copies up a file and a directory that the user may not read" 'touch /etc/sudoers /etc/ssl/private/check-boot'
    as_user "mybox list marks what the user may not read" 'listing=$(mybox list) && grep -qxF "denied   sudoers" <<< "$listing" && grep -qxF "denied   ssl/private/" <<< "$listing"'
    guest "mybox list tells root their state" 'listing=$(mybox list) && grep -qxF "same     sudoers" <<< "$listing" && grep -qxF "local    ssl/private/check-boot" <<< "$listing"'
    as_user "mybox prune leaves alone what the user may not read" 'pruning=$(mybox prune) && ! grep -q sudoers <<< "$pruning"'
    guest "mybox diff compares everything for root" 'differences=$(mybox diff 2>&1) && ! grep -q "Not compared" <<< "$differences"'
}

# The checks of the box itself are `mybox health`, the ones a user runs.
check_health() {
    guest "nothing but files and links landed in /etc: a daemon keeps its sockets in /run" '[ -z "$(find /.mybox/etc/diff ! -type d ! -type f ! -type l ! -type c)" ]'
    guest "the keyring daemons of pacman, which installs nothing in a box, are not started" '[ -z "$(systemctl list-units --no-legend --plain "*@etc-pacman.d-gnupg.*")" ]'
    as_user "mybox status describes the box" 'report=$(mybox status) && grep -q "^image     mybox " <<< "$report" && grep -q "^box       $(uname -n), running since " <<< "$report" && grep -q "^user      $(id -un) (uid 1000), in " <<< "$report" && grep -q "^etc       [0-9]* paths differ" <<< "$report"' 
    as_user "mybox health finds the box healthy" 'report=$(mybox health) && ! grep -q "^FAIL" <<< "$report" && grep -qx "ok    homebrew" <<< "$report"'
    guest "the box gets a check of its own, which fails" 'mkdir -p /etc/mybox/health.d && printf "#!/bin/sh\necho the service does not answer\nexit 1\n" > /etc/mybox/health.d/50-service && chmod +x /etc/mybox/health.d/50-service'
    as_user "mybox health fails and says which check and why" '! report=$(mybox health 2> /dev/null) && grep -qx "FAIL  service: the service does not answer" <<< "$report"'
    guest "the check of the box is removed" 'rm /etc/mybox/health.d/50-service'
}

check_first_boot() {
    start_box systemd.mask=mybox-homebrew.service
    wait_for_boot
    pass "the box booted with no failed unit"
    check_health
    check_login_user
    check_root_model
    check_etc_commands
}

check_restart_keeps_state() {
    local machine_id user
    machine_id=$(read_from_guest 'cat /etc/machine-id')
    user=$(read_from_guest 'id -nu 1000')
    guest "the user leaves a file in its home" 'runuser -u "$(id -nu 1000)" -- touch "/home/$(id -nu 1000)/check-boot"'
    guest "a line is written to the journal" 'echo before-the-restart | systemd-cat --identifier check-boot && journalctl --sync'
    stop_box
    start_box systemd.mask=mybox-homebrew.service
    wait_for_boot
    pass "the box booted again on its state"
    [ "$(read_from_guest 'cat /etc/machine-id')" = "$machine_id" ] || fail "the machine id changed with a restart"
    pass "the machine id survived the restart"
    [ "$(read_from_guest 'id -nu 1000')" = "$user" ] || fail "the login user changed with a restart"
    pass "the login user survived the restart"
    guest "changes in /etc and the home survived the restart" '[ "$(cat /etc/check-boot.conf)" = box ] && [ ! -e /etc/inputrc ] && [ -e "/home/$(id -nu 1000)/check-boot" ]'
    # A container has the boot id of its host, so both starts are one boot to journalctl.
    guest "the journal holds what was logged before the restart" '[ -n "$(journalctl --identifier check-boot --grep before-the-restart --output cat)" ]'
}

check_reset_follows_the_image() {
    guest "mybox reset queues paths as root" 'mybox reset /etc/locale.conf /etc/inputrc && [ "$(mybox reset-queue)" = "locale.conf
inputrc" ]'
    guest "until the restart /etc is as it was" '[ "$(cat /etc/locale.conf)" = LANG=C.UTF-8 ] && [ ! -e /etc/inputrc ]'
    guest "a cancelled queue resets nothing" 'mybox reset-cancel && [ -z "$(mybox reset-queue)" ] && mybox reset /etc/locale.conf /etc/inputrc'
    guest "the box has a recipe of its own" 'mkdir -p /etc/mybox/just && printf "hello:\n    @echo from the box\n" > /etc/mybox/just/50-hello.just'
    as_user "mybox runs the recipes of /etc/mybox/just" '[ "$(mybox hello)" = "from the box" ] && mybox | grep -q version'
    stop_box
    start_box systemd.mask=mybox-homebrew.service
    wait_for_boot
    guest "after a restart the reset paths are the image's again" 'cmp --silent /etc/locale.conf /run/mybox/lower/etc/locale.conf && [ -e /etc/inputrc ]'
    guest "the queue is empty again" '[ -z "$(mybox reset-queue)" ] && [ ! -e /.mybox/etc/reset.queue ]'
    guest "what was not reset stays" '[ "$(cat /etc/check-boot.conf)" = box ]'
}

check_boot() {
    echo "check-boot: a new box, restarted twice"
    check_first_boot
    check_restart_keeps_state
    check_reset_follows_the_image
    stop_box
}

wait_for_homebrew() {
    local deadline=$((SECONDS + HOMEBREW_TIMEOUT_SECONDS))
    while [ "$SECONDS" -lt "$deadline" ]; do
        if podman exec "$BOX" test -e /var/lib/mybox/.marks/homebrew-bundle.done; then
            return
        fi
        if ! podman exec "$BOX" systemctl is-active --quiet mybox-homebrew.service; then
            # The unit ends right after writing the marker.
            podman exec "$BOX" test -e /var/lib/mybox/.marks/homebrew-bundle.done && return
            fail "mybox-homebrew.service ended without installing the Brewfile"
        fi
        sleep 10
    done
    fail "Homebrew did not finish in $HOMEBREW_TIMEOUT_SECONDS seconds"
}

check_homebrew() {
    echo "check-boot: a new box that installs Homebrew and the Brewfile"
    start_box
    wait_for_boot
    pass "the box booted with no failed unit"
    wait_for_homebrew
    pass "Homebrew and the Brewfile were installed"
    as_user "brew is in the user's PATH and runs" 'brew --version'
    as_user "every formula of the Brewfile is installed" 'HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --file /usr/share/mybox/Brewfile'
    as_user "no downloads were left behind" '[ "$(du -sm "$(brew --cache)" | cut -f1)" -lt 50 ]'
    guest "a later boot has nothing to install" '! systemctl start mybox-homebrew.service 2> /dev/null || [ "$(systemctl show -p ConditionResult --value mybox-homebrew.service)" = no ]'
    stop_box
}

main() {
    local scenario=${1:-boot}
    [ $# -le 1 ] || { echo "$USAGE" >&2; exit 2; }
    case $scenario in
        boot | homebrew) ;;
        *) echo "$USAGE" >&2; exit 2 ;;
    esac
    command -v podman > /dev/null || fail "podman is not installed"
    podman image exists "$IMAGE" || fail "the image $IMAGE is not in the local store: build it, or set MYBOX_IMAGE"

    trap cleanup EXIT
    STATE=$(mktemp -d -p "${MYBOX_CHECK_DIR:-/var/tmp}" mybox-check.XXXXXX)
    read_run_command
    "check_$scenario"
    echo "check-boot: ok ($passed checks)"
}

main "$@"
