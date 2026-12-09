# mise activation for fish sessions; its shims follow Homebrew on PATH.
if status is-interactive; and test -x /usr/bin/mise
    /usr/bin/mise activate fish | source
end
