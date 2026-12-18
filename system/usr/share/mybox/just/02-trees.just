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

# Stop overriding paths of /etc so they follow the image again. Needs a restart.
[group('system')]
[no-exit-message]
reset +paths:
    @/usr/libexec/mybox/etc-reset "$@"

# List overrides that no longer override anything; `prune apply` drops them.
[group('system')]
[no-exit-message]
prune *apply:
    @/usr/libexec/mybox/etc-prune "$@"
