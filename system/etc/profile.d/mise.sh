# shellcheck shell=sh
# mise activation for bash sessions; fish has its own in conf.d.
if [ -n "${BASH_VERSION:-}" ] && [ -x /usr/bin/mise ]; then
    eval "$(/usr/bin/mise activate bash)"
fi
