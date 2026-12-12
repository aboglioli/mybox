# mybox — build the images and drive the quadlet. Everything about how
# the container is composed lives in mybox@.container + container/*.conf;
# this file only builds, installs the unit files and gets you a shell.
# The container is disposable (recreated on every restart/boot); state
# persists under /srv/users/<uid>/<name>, which mybox@.container binds at
# /.mybox and the pre-init turns into an overlay upper for each tree.
#
# Every box is an instance of the template: `name` below is its unit
# (mybox@<name>.service), hostname, container name and state directory.
#
# Rootless throughout: run every recipe as the account that owns the box
# — yourself, or the isolated account (README "Isolated box"). No sudo.

set shell := ["bash", "-euo", "pipefail", "-c"]

mybox_dir := justfile_directory()

# Must match Image= in mybox@.container. A
# local build tags over the published reference in YOUR rootless store,
# which is the store your user quadlet reads.
mybox_image := env_var_or_default("MYBOX_IMAGE", "ghcr.io/aboglioli/mybox:latest")

# Default box name for every recipe that takes one.
mybox_name := env_var_or_default("MYBOX_NAME", "mybox")

# User for `enter` / `login`. Empty means the box's uid-1000 account,
# resolved inside, so it follows whatever mybox-user-setup created.
mybox_username := env_var_or_default("MYBOX_USERNAME", "")

# Default drop-in set for `just install`: a box with the GPU, up with your
# user manager. Add 10-gui for a desktop box, which then runs only with your
# graphical session.
# Persistence is NOT here — it is part of mybox@.container itself.
mybox_dropins := env_var_or_default("MYBOX_DROPINS", "01-boot 05-user 20-gpu 30-nvidia 85-ports")

config_dir := env_var_or_default("XDG_CONFIG_HOME", env_var("HOME") / ".config")
quadlet_dir := config_dir / "containers/systemd"

default:
    @just --list --unsorted

# Build the base image into your rootless store.
build:
    podman build \
      --build-arg MYBOX_VERSION="local-$(git -C "{{mybox_dir}}" describe --tags --always --dirty)" \
      --build-arg MYBOX_REVISION="$(git -C "{{mybox_dir}}" rev-parse HEAD)" \
      -t "{{mybox_image}}" "{{mybox_dir}}"

# Build variants/<variant> on top of the base, as localhost/mybox-<variant>:local.
build-variant variant:
    podman build --build-arg BASE="{{mybox_image}}" \
      -t "localhost/mybox-{{variant}}:local" "{{mybox_dir}}/variants/{{variant}}"

# SYMLINKS into this checkout, so the installed units are always the
# repo's: edit, then `just restart`. Install from the checkout you keep —
# a worktree you later delete leaves dangling links, and switching its
# branch changes the box at the next restart. An isolated account clones
# its own copy (README "Isolated box").
#
# The name doubles as hostname, so it must be one: lowercase letters,
# digits and inner dashes. Name drop-ins to override the default set:
#   just install                               # box `mybox`, default set
#   just install dev                           # box `dev`, default set
#   just install mybox +10-gui +50-ssh-keys     # default set plus two
#   just install games 01-boot 20-gpu 30-nvidia
#
# Install the template + one box with its drop-ins, then daemon-reload.
install name=mybox_name *dropins:
    #!/usr/bin/env bash
    set -euo pipefail
    NAME="{{name}}"
    [[ "$NAME" =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] ||
      { echo "ERROR: '$NAME' is not a valid hostname (a-z, 0-9, inner dashes, ≤63)" >&2; exit 1; }
    SRC="{{mybox_dir}}"; QD="{{quadlet_dir}}"; DIR="$QD/mybox@$NAME.container.d"
    LIST="{{dropins}}"
    # `+name` adds to the default set instead of replacing it.
    if [[ -z "$LIST" ]]; then LIST="{{mybox_dropins}}"
    elif [[ "$LIST" == +* ]]; then LIST="{{mybox_dropins}} ${LIST//+/}"
    fi
    for d in $LIST; do
      [[ -f "$SRC/container/$d.conf" ]] || { echo "ERROR: no drop-in container/$d.conf" >&2; exit 1; }
    done
    mkdir -p "$DIR"
    ln -sfn "$SRC/mybox@.container" "$QD/mybox@.container"
    ln -sfn mybox@.container "$QD/mybox@$NAME.container"
    # Only links are ours. A real file is the user's, even under a shipped
    # name: it replaces that drop-in and is never overwritten or removed.
    for d in $LIST; do
      f="$DIR/$d.conf"
      if [[ -f "$f" && ! -L "$f" ]]; then
        echo "    keeping local $d.conf"; continue
      fi
      ln -sfn "$SRC/container/$d.conf" "$f"
    done
    # Declarative: drop links that are no longer in LIST. A dangling link
    # always goes: its drop-in was deleted from the repo, and quadlet fails
    # on every reload while the link remains.
    for f in "$DIR"/*.conf; do
      [[ -L "$f" ]] || continue
      b=$(basename "$f" .conf)
      if [[ ! -e "$f" ]]; then
        echo "    removing deleted drop-in: $b"; rm -f "$f"; continue
      fi
      grep -qw -- "$b" <<<"$LIST" || { echo "    removing stale drop-in: $b"; rm -f "$f"; }
    done
    systemctl --user daemon-reload
    echo ">>> installed mybox@$NAME (state: /srv/users/$(id -u)/$NAME)"
    echo "    drop-ins: $LIST"
    echo "    start:    just start $NAME"

# Repoints every installed link at this checkout, keeping which drop-ins
# each box selects. Links to drop-ins deleted from the repo are removed;
# real files are the user's and stay as they are.
#
# Relink the template and every box's drop-ins, then daemon-reload.
sync:
    #!/usr/bin/env bash
    set -euo pipefail
    SRC="{{mybox_dir}}"; QD="{{quadlet_dir}}"
    [[ -e "$QD/mybox@.container" || -L "$QD/mybox@.container" ]] ||
      { echo "ERROR: mybox is not installed — run: just install" >&2; exit 1; }
    ln -sfn "$SRC/mybox@.container" "$QD/mybox@.container"
    for f in "$QD"/mybox@*.container.d/*.conf; do
      [[ -L "$f" ]] || continue
      b=$(basename "$f" .conf)
      if [[ -f "$SRC/container/$b.conf" ]]; then
        ln -sfn "$SRC/container/$b.conf" "$f"
      elif [[ ! -e "$f" ]]; then
        echo "removing deleted drop-in: ${f#"$QD"/}"; rm -f "$f"
      fi
    done
    systemctl --user daemon-reload

# Start a box — systemd creates the container from the image.
start name=mybox_name:
    systemctl --user start "mybox@{{name}}.service"

# Stop a box — systemd removes the container; the state survives.
stop name=mybox_name:
    systemctl --user stop "mybox@{{name}}.service"

# Syncs first, so edit-then-restart applies the edit.
#
# Recreate a box against the current image + drop-ins.
restart name=mybox_name: sync
    systemctl --user restart "mybox@{{name}}.service"

# Unit and container state of every installed box.
status:
    #!/usr/bin/env bash
    set -uo pipefail
    printf '%-20s %-10s %s\n' BOX UNIT CONTAINER
    for f in "{{quadlet_dir}}"/mybox@?*.container; do
      [[ -e "$f" ]] || continue
      name=$(basename "$f" .container); name=${name#mybox@}
      state=$(systemctl --user is-active "mybox@$name.service")
      ctr=$(podman ps -a --filter "name=^$name$" --format '{{{{.Status}}  {{{{.Image}}')
      printf '%-20s %-10s %s\n' "$name" "$state" "${ctr:--}"
    done

# Follow a box's unit journal.
logs name=mybox_name:
    journalctl --user -f -u "mybox@{{name}}.service"

# `runuser` inside, not `podman exec -u <user>`: podman resolves a user
# NAME against the image's /etc/passwd as seen from the host, and the image
# bakes no user — the account lives in the /etc overlay, which only exists
# inside the container's mount namespace.
#
# -l makes it a login: the account's own shell, in its home, with SHELL
# set — without it podman's working directory (/) stays, and SHELL stays
# unset, so tmux, zellij or tuios fall back to bash.
#
# Your terminal's TERM and COLORTERM go in with you (-e copies them from
# the terminal you run this in): podman -t otherwise says TERM=xterm and
# nothing about truecolor, and everything inside drops to 16 colours. A
# TERM the box has no terminfo for becomes xterm-256color, checked inside
# the same exec. -l clears the environment except TERM, so -w keeps
# COLORTERM.
#
# Login shell as USER (podman exec + runuser -l: own shell, home, SHELL, your TERM).
enter name=mybox_name user=mybox_username:
    podman exec -it -e TERM -e COLORTERM "{{name}}" sh -c \
      'infocmp "$TERM" >/dev/null 2>&1 || export TERM=xterm-256color; exec runuser -l -w COLORTERM "${1:-$(getent passwd 1000 | cut -d: -f1)}"' \
      sh "{{user}}"

# Full PAM/logind session as USER (login -f, empty-password user).
login name=mybox_name user=mybox_username:
    podman exec -it -e TERM -e COLORTERM "{{name}}" sh -c \
      'infocmp "$TERM" >/dev/null 2>&1 || export TERM=xterm-256color; exec login -f "${1:-$(getent passwd 1000 | cut -d: -f1)}"' \
      sh "{{user}}"
