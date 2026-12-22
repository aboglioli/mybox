#!/usr/bin/env bash
# Runs in a container of the image, with the repository at /src: checks what
# podman's quadlet generator makes of mybox@.container. Two boxes, laid out
# the way `just install` does it: `full` with every drop-in, `bare` with none,
# which also proves that a box's drop-ins stay with that box.
#
# The generator is the image's because the one of the host that runs this may
# be missing or older.
#
# Usage: quadlet.sh
set -euo pipefail
shopt -s inherit_errexit

readonly UNITS=/tmp/quadlet

fail() {
    echo "quadlet: FAIL $*" >&2
    exit 1
}

# has_all <file> <text>...: every text is in the file.
has_all() {
    local file=$1 text
    shift
    for text in "$@"; do
        grep -q -- "$text" "$file" || return 1
    done
}

# has_none <file> <text>...: no text is in the file.
has_none() {
    local file=$1 text
    shift
    for text in "$@"; do
        ! grep -q -- "$text" "$file" || return 1
    done
}

generate_units() {
    local generated
    mkdir -p "$UNITS/mybox@full.container.d"
    cp /src/mybox@.container "$UNITS/"
    ln -s mybox@.container "$UNITS/mybox@full.container"
    ln -s mybox@.container "$UNITS/mybox@bare.container"
    cp /src/container/*.conf "$UNITS/mybox@full.container.d/"
    generated=$(QUADLET_UNIT_DIRS=$UNITS /usr/lib/podman/quadlet -user -dryrun 2> "$UNITS/log") ||
        fail "the quadlet does not parse: $(cat "$UNITS/log")"
    sed -n '/^---mybox@full.service---/,/^---/p' <<< "$generated" > "$UNITS/full"
    sed -n '/^---mybox@bare.service---/,/^---/p' <<< "$generated" > "$UNITS/bare"
    { [ -s "$UNITS/full" ] && [ -s "$UNITS/bare" ]; } || fail "a box got no unit"
}

# What every box needs, whatever its drop-ins.
check_template() {
    local unit=$1
    has_all "$unit" "--name %i " "--hostname %i " || fail "$unit: the instance name is not the box's name and hostname"
    has_all "$unit" "-v /srv/users/%U/%i:/.mybox " "-v /srv/users/%U/%i/home:/home " "-v /srv/users/%U/%i/srv:/srv " ||
        fail "$unit: the state, /home or /srv is not mounted from the state directory"
    has_all "$unit" "--read-only" || fail "$unit: the root is writable"
    has_all "$unit" "--pids-limit -1" || fail "$unit: the box has a process limit"
    has_all "$unit" "--userns keep-id:uid=1000,gid=1000" || fail "$unit: the owner is not mapped to uid 1000"
    has_all "$unit" "--user 0:0" "libexec/mybox/preinit" || fail "$unit: PID 1 is not the pre-init as root of the box"
}

check_drop_ins() {
    local full=$UNITS/full bare=$UNITS/bare
    has_all "$full" "^WantedBy=default.target" "^WantedBy=graphical-session.target" || fail "the start drop-ins are not applied"
    has_all "$full" "^ConditionPathExists=%t/wayland-1" "-v %t/wayland-1:/mnt/host/gui/wayland-1 " || fail "10-gui is not applied"
    has_all "$full" "-v %h/.ssh:/mnt/host/ssh:ro " || fail "50-ssh-keys is not applied"
    has_all "$full" "--device nvidia.com/gpu=all" "-v /run/udev:/run/udev:ro" || fail "the GPU drop-ins are not applied"
    has_none "$bare" "^WantedBy=" "/mnt/host/" "--device nvidia.com/gpu=all" || fail "a box without drop-ins got another box's"
}

main() {
    generate_units
    check_template "$UNITS/full"
    check_template "$UNITS/bare"
    check_drop_ins
    echo "quadlet: ok"
}

main "$@"
