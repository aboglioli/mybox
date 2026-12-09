# shellcheck shell=sh
# The host's ssh-agent (51-ssh-agent.conf), unless the session already has
# an agent, such as one forwarded over ssh.
if [ -z "${SSH_AUTH_SOCK:-}" ] && [ -S /mnt/host-agents/ssh/agent ]; then
    export SSH_AUTH_SOCK=/mnt/host-agents/ssh/agent
fi
