Variants. A variant is the base image with system packages and files added,
for what Homebrew cannot provide. One directory per variant, built by the one
`variants/Containerfile`:

    packages.txt   packages to install with pacman, one per line; `#` starts a comment
    rootfs/        files copied onto the root at their final path, after the packages

Both are optional, so a new variant is a new directory. Its name is lowercase
words joined by hyphens.

What `rootfs/` usually holds:

    usr/lib/systemd/system-preset/NN-<name>.preset   units to turn on; NN below 50, so it is
                                                     read before the base's `disable *`
    usr/share/mybox/user-groups.d/NN-<name>.conf     groups the login user joins
    usr/lib/mybox/health.d/NN-<name>                 a check for `mybox health`
    usr/lib/tmpfiles.d/mybox-<name>.conf             directories it needs in /var
    usr/share/mybox/just/NN-<name>.just              `mybox` recipes

Build one with `just build-variant <name>`, which makes
`localhost/mybox-<name>:local` from the local base image, and select it for a
box with an `Image=` line in a drop-in (`container/40-virt.conf` does that for
`virt`). Rebuild variants after every base update.

`just check` validates every directory here without building it.
