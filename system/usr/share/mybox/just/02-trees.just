# Inspect and undo what this box has changed in /etc, the one overlay.
# /var, /opt, /home and /srv are plain binds: everything in them is this
# box's. /usr is the image's, read-only.
#
# Anything nobody touched follows a rebase. A written file is copied up and
# this box owns it from then on.
#
# A recipe passes its arguments on as "$@". Never write one into the recipe's
# text as a just expression: the value would run as shell code.

# What this box changed in /etc: local, changed, same or deleted.
[group('system')]
list:
    @/usr/libexec/mybox/etc-list

# Compare /etc with the image's, file by file.
[group('system')]
diff:
    #!/usr/bin/env bash
    set -uo pipefail
    lower=/run/mybox/lower/etc
    [[ -d $lower ]] || { echo "no published lower for /etc" >&2; exit 1; }
    # --no-dereference: /etc holds links to runtime paths, and following
    # them buries the report under "No such file or directory".
    diff -rq --no-dereference "$lower" /etc
    # diff exits 1 when files differ, which is the normal outcome here.
    [[ $? -le 1 ]]

# Stop overriding paths of /etc so they follow the image again. Needs a restart.
[group('system')]
reset +paths:
    @/usr/libexec/mybox/etc-reset "$@"

# List overrides that no longer override anything; `prune apply` drops them.
[group('system')]
prune *apply:
    @/usr/libexec/mybox/etc-prune "$@"
