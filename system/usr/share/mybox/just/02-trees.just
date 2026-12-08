# Inspect and undo what this box has changed in /etc, the one overlay.
# /var, /opt, /home and /srv are plain binds: everything in them is this
# box's. /usr is the image's, read-only.
#
#     lower   the image's own /etc, published read-only by the pre-init
#             at /run/mybox/lower/etc before the overlay hides it
#     upper   /.mybox/etc/diff        what this box changed
#
# Anything nobody touched follows a rebase. A written file is copied up and
# this box owns it from then on.

STATE := "/.mybox"
LOWER := "/run/mybox/lower"

# What has this box changed, compared to the image it runs?
[group('system')]
list:
    #!/usr/bin/env bash
    set -uo pipefail
    upper="{{STATE}}/etc/diff"
    [[ -d "$upper" ]] || { echo "no upper for /etc" >&2; exit 1; }
    cd "$upper"
    # A deleted image file leaves an overlayfs whiteout: a character
    # device 0:0, not a regular file. Listing only -type f would report
    # every deletion as "unchanged", which is the one wrong answer here.
    find . -mindepth 1 -type f -printf 'changed  %P\n'
    find . -mindepth 1 -type c -printf 'deleted  %P\n'

# Show the content difference between a tree and the image's version.
[group('system')]
diff:
    #!/usr/bin/env bash
    set -uo pipefail

    lower="{{LOWER}}/etc"
    if [[ ! -d "$lower" ]]; then
        echo "no published lower for /etc" >&2
        exit 1
    fi

    # --no-dereference: /etc/mtab and the factory tree carry symlinks that
    # point at runtime paths, and following them turns every one into a
    # "No such file or directory" line that buries the real report.
    diff -rq --no-dereference "$lower" "/etc"
    status=$?
    # diff exits 1 when files differ, which is the normal outcome here and
    # not an error worth failing the recipe over.
    [[ $status -le 1 ]] || exit $status

# Stop overriding a path so it follows the image again. Needs a restart.
[group('system')]
reset path:
    #!/usr/bin/env bash
    set -euo pipefail
    [[ $EUID -eq 0 ]] || { echo "ERROR: run as root" >&2; exit 1; }
    p="{{path}}"; p="${p#/}"
    [[ $p == etc/* ]] || { echo "ERROR: only paths under /etc are overridden" >&2; exit 2; }
    rel="${p#etc/}"
    case "$rel" in ''|*..*) echo "ERROR: bad path: {{path}}" >&2; exit 2;; esac
    upper="{{STATE}}/etc/diff"
    if [[ ! -e "$upper/$rel" ]]; then
        echo "/etc/$rel is not overridden here — it already comes from the image."
        exit 0
    fi
    rm -rf "${upper:?}/$rel"
    echo "removed $rel from the /etc upper. Restart the container to apply."
    # The kernel does not promise a coherent view of an overlay whose upper
    # was edited underneath it, and only the pre-init can remount the tree.
    echo "Until then /etc/$rel may still show the old content."

# List overrides that no longer override anything, and offer to drop them.
[group('system')]
prune apply="":
    #!/usr/bin/env bash
    set -uo pipefail
    upper="{{STATE}}/etc/diff"
    lower="{{LOWER}}/etc"
    [[ -d "$upper" ]] || { echo "no upper for /etc" >&2; exit 1; }
    [[ -d "$lower" ]] || { echo "no published lower for /etc — cannot tell what still overrides" >&2; exit 1; }
    dead=()
    # An upper file byte-identical to the image's: overriding nothing, but
    # still pinned against every future rebase.
    while IFS= read -r rel; do
        if [[ -f "$lower/$rel" ]] && cmp -s "$upper/$rel" "$lower/$rel"; then
            dead+=("$rel"); echo "identical to image   $rel"
        fi
    done < <(cd "$upper" && find . -mindepth 1 -type f -printf '%P\n')
    # A whiteout for a file the image no longer ships: hiding nothing.
    while IFS= read -r rel; do
        if [[ ! -e "$lower/$rel" ]]; then
            dead+=("$rel"); echo "hides nothing        $rel"
        fi
    done < <(cd "$upper" && find . -mindepth 1 -type c -printf '%P\n')

    if [[ "${#dead[@]}" -eq 0 ]]; then echo "nothing to prune in /etc"; exit 0; fi
    if [[ "{{apply}}" != "apply" ]]; then
        echo
        echo "${#dead[@]} entr(ies) can be dropped. Re-run as: mybox prune apply"
        exit 0
    fi
    [[ $EUID -eq 0 ]] || { echo "ERROR: run as root to apply" >&2; exit 1; }
    for rel in "${dead[@]}"; do rm -rf "${upper:?}/$rel"; done
    echo "dropped ${#dead[@]} entr(ies) from /etc. Restart the container to apply."
