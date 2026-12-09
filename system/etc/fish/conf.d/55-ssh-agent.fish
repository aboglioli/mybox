# The host's ssh-agent (51-ssh-agent.conf), unless the session already has
# an agent, such as one forwarded over ssh.
if test -z "$SSH_AUTH_SOCK"; and test -S /mnt/host-agents/ssh/agent
    set -gx SSH_AUTH_SOCK /mnt/host-agents/ssh/agent
end
