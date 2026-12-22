# shellcheck shell=bash
# Sourced. Where the box keeps things: the one statement of every path that
# two scripts of the image must agree on. Sourcing it only defines constants.
#
# Environment, for tests: MYBOX_STATE (default /.mybox), MYBOX_RUNTIME
# (default /run/mybox), MYBOX_LOWER (default MYBOX_RUNTIME/lower),
# MYBOX_MARKS (default /var/lib/mybox/.marks)

# Each script uses some of these.
# shellcheck disable=SC2034

# The directory of the host that holds the box's state, mounted by the quadlet.
readonly BOX_STATE=${MYBOX_STATE:-/.mybox}
# What the pre-init publishes for the running box.
readonly BOX_RUNTIME=${MYBOX_RUNTIME:-/run/mybox}

# /etc is an overlay: the image's /etc below, published read-only by the
# pre-init, and what the box changed above.
readonly ETC_LOWER=${MYBOX_LOWER:-$BOX_RUNTIME/lower}/etc
readonly ETC_UPPER=$BOX_STATE/etc/diff
# Paths of ETC_UPPER to remove before /etc is mounted the next time.
readonly ETC_RESET_QUEUE=$BOX_STATE/etc/reset.queue

# A first-boot step leaves its marker when it has succeeded once.
readonly MARKS=${MYBOX_MARKS:-/var/lib/mybox/.marks}
readonly FLATHUB_MARKER=$MARKS/flatpak-setup.done
readonly BREWFILE_MARKER=$MARKS/homebrew-bundle.done
