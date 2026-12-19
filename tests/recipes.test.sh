#!/usr/bin/env bash
# Tests the recipes without running the commands behind them: the box's
# recipe files parse together as the one justfile `mybox` writes, no recipe
# writes one of its parameters into its shell text, where a value with a
# quote would run as a command, and `mybox` hands arguments over unchanged.
# The single-quoted texts below are recipe text and arguments, written out on purpose.
# shellcheck disable=SC2016
set -euo pipefail
shopt -s inherit_errexit

cd "$(dirname "${BASH_SOURCE[0]}")/.."
readonly MYBOX=$PWD/system/usr/local/bin/mybox
readonly RECIPES=$PWD/system/usr/share/mybox/just

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

# Prints the lines of recipe bodies that interpolate a parameter of their recipe.
find_spliced_parameters() {
    awk '
        /^[a-zA-Z_@\[]/ || /^$/ { delete parameters }
        /^@?[a-zA-Z_][a-zA-Z0-9_-]*( [^:]*)?:/ {
            header = $0; sub(/:.*/, "", header)
            count = split(header, words, " ")
            for (i = 2; i <= count; i++) { name = words[i]; gsub(/^[*+$]+/, "", name); sub(/=.*/, "", name); parameters[name] = 1 }
            next
        }
        /^[ \t]/ { for (name in parameters) if (index($0, "{{" name "}}") || index($0, "{{ " name " }}")) print FILENAME ": " $0 }
    ' "$1"
}

for file in justfile "$RECIPES"/*.just; do
    spliced=$(find_spliced_parameters "$file")
    [ -z "$spliced" ] || fail "a parameter is written into shell text, pass it as \"\$1\": $spliced"
done

printf 'bad name:\n    echo "{{name}}"\n' > "$WORK/bad.just"
[ -n "$(find_spliced_parameters "$WORK/bad.just")" ] || fail "the check does not see a spliced parameter"

just --justfile justfile --summary > /dev/null || fail "the host justfile does not parse"
grep -q '^set positional-arguments$' justfile || fail "the host justfile does not pass arguments positionally"
rendered=$(just --justfile justfile --dry-run start 'x"; echo injected; "' 2>&1)
[[ $rendered != *injected* ]] || fail "an argument of a host recipe reaches the shell text: $rendered"

export MYBOX_RUN_JUSTFILE=$WORK/run/justfile
listing=$(MYBOX_JUST_DIRS=$RECIPES "$MYBOX")
for recipe in status version health list diff reset reset-queue reset-cancel prune; do
    grep -qE "^ +$recipe( |\$)" <<< "$listing" || fail "mybox does not list '$recipe': $listing"
done

mkdir "$WORK/just"
printf 'show *arguments:\n    @printf "<%%s>" "$@"\n' > "$WORK/just/50-show.just"
shown=$(MYBOX_JUST_DIRS=$WORK/just "$MYBOX" show 'a b' 'c"; echo injected; "' '$(id)')
[ "$shown" = '<a b><c"; echo injected; "><$(id)>' ] || fail "mybox changed the arguments on the way: $shown"
MYBOX_JUST_DIRS=$WORK/missing "$MYBOX" > /dev/null 2>&1 && fail "mybox ran without a recipe"

listing=$(MYBOX_JUST_DIRS=$RECIPES:$WORK/just:$WORK/missing "$MYBOX")
{ grep -qE '^ +version( |$)' <<< "$listing" && grep -qE '^ +show( |$)' <<< "$listing"; } || fail "the box's own recipes are not added to the image's: $listing"

echo "recipes: ok"
