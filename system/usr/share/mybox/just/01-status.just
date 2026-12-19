# What this box is: image, state, login user, changes in /etc, GPUs, Homebrew.
[group('system')]
[no-exit-message]
status:
    @/usr/libexec/mybox/status

# Which mybox build this box runs and its Arch snapshot.
[group('system')]
[no-exit-message]
version:
    @/usr/libexec/mybox/version
