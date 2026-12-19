# Inspect and undo what this box has changed in /etc, the one overlay.
# /var, /opt, /home and /srv are plain binds: everything in them is this
# box's. /usr is the image's, read-only.
#
# Anything nobody touched follows a rebase. A written file is copied up and
# this box owns it from then on.
#
# A recipe passes its arguments on as "$@". Never write one into the recipe's
# text as a just expression: the value would run as shell code.
#
# The scripts say themselves why they failed, so just adds no line of its own.

# What this box changed in /etc: local, changed, same or deleted.
[group('system')]
[no-exit-message]
list:
    @/usr/libexec/mybox/etc-list

# Compare /etc with the image's: every name that differs, or one file as a diff.
[group('system')]
[no-exit-message]
diff *path:
    @/usr/libexec/mybox/etc-diff "$@"

# Queue paths of /etc to follow the image again at the next restart.
[group('system')]
[no-exit-message]
reset +paths:
    @/usr/libexec/mybox/etc-reset "$@"

# Show the paths that the next restart resets.
[group('system')]
[no-exit-message]
reset-queue:
    @/usr/libexec/mybox/etc-reset --list

# Drop the queue: the next restart resets nothing.
[group('system')]
[no-exit-message]
reset-cancel:
    @/usr/libexec/mybox/etc-reset --cancel

# List overrides that no longer override anything; `prune apply` queues them like `reset`.
[group('system')]
[no-exit-message]
prune *apply:
    @/usr/libexec/mybox/etc-prune "$@"
