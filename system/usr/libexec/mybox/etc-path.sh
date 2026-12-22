# shellcheck shell=bash
# Sourced, after box-paths.sh. Naming a path below /etc so that it can never
# lead out of the overlay's upper layer: what queues a reset and what applies
# it must judge a path by the same rule.

# shellcheck disable=SC2154  # ETC_UPPER is box-paths.sh's

# Prints the path relative to /etc: /etc/hosts, etc/hosts and hosts are one.
read_path_below_etc() {
    local relative=${1#/}
    relative=${relative#etc/}
    [ "$relative" != etc ] || relative=
    echo "$relative"
}

is_safe_path_below_etc() {
    local relative=$1
    [ -n "$relative" ] || return 1
    [[ $relative != /* && $relative != *$'\n'* ]] || return 1
    [[ /$relative/ != *//* && /$relative/ != */../* && /$relative/ != */./* ]]
}

# A symlinked directory on the way would lead a removal out of the layer.
# Prints the first such parent.
find_symlinked_parent() {
    local parent
    parent=$(dirname "$1")
    while [ "$parent" != . ] && [ "$parent" != / ]; do
        if [ -L "$ETC_UPPER/$parent" ]; then
            echo "$parent"
            return 0
        fi
        parent=$(dirname "$parent")
    done
    return 1
}
