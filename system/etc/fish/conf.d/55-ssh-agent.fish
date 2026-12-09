# The host's ssh-agent (50-ssh-gpg.conf), unless the session already has
# an agent, such as one forwarded over ssh.
if test -z "$SSH_AUTH_SOCK"; and test -S /mnt/host/ssh/ssh-agent.socket
    set -gx SSH_AUTH_SOCK /mnt/host/ssh/ssh-agent.socket
end
