# shellcheck shell=sh
# The host's ssh-agent (50-ssh-gpg.conf), unless the session already has
# an agent, such as one forwarded over ssh.
if [ -z "${SSH_AUTH_SOCK:-}" ] && [ -S /mnt/host/ssh/ssh-agent.socket ]; then
    export SSH_AUTH_SOCK=/mnt/host/ssh/ssh-agent.socket
fi
