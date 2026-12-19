# mybox: an Arch Linux image that runs systemd as PID 1 in a rootless container.
#
# Two stages. `packages` installs and trims; the final image starts from
# nothing and copies the result, because a file deleted in a later layer
# still ships in the earlier one. Configuration and units are layers on top,
# so changing them does not rebuild the root.
#
# The reasons behind each step are in AGENTS.md.

# The base tag and the package snapshot have the same date. Bump both together.
FROM docker.io/library/archlinux:base-20261206.0.635019 AS packages
ARG ARCH_SNAPSHOT=2026/12/06

# Files that packages leave out, in this image and in those built FROM it.
COPY system/etc/pacman.d/mybox-noextract.conf /etc/pacman.d/
RUN echo "Include = /etc/pacman.d/mybox-noextract.conf" >> /etc/pacman.conf

# The mirrorlist stays in the image, so a variant installs from the same snapshot.
COPY build/packages.txt /build/packages.txt
RUN echo "Server=https://archive.archlinux.org/repos/${ARCH_SNAPSHOT}/\$repo/os/\$arch" \
        > /etc/pacman.d/mirrorlist && \
    pacman-key --init && \
    pacman -Syyuu --noconfirm && \
    pacman -S --noconfirm --needed $(grep -Ev '^(#|$)' /build/packages.txt) && \
    rm -rf /usr/share/doc /usr/share/info && \
    find /usr/share/locale -mindepth 1 -maxdepth 1 -type d \
         ! -name 'en*' -exec rm -rf {} +

# The locale archive is built while its sources are still there.
COPY system/etc/locale.gen /etc/locale.gen
RUN locale-gen && rm -rf /usr/share/i18n

# Remove what a box does not use, then prove that what stays still loads,
# that no wanted package went with the rest, and that nothing still depends
# on a package nobody chose to remove.
# pacman's database moves to /usr: it describes the image, and /var is the
# box's. tmpfiles.d/mybox.conf links it back at every boot.
COPY build /build
RUN /build/trim-root /build/remove-packages.txt /etc/pacman.d/mybox-noextract.conf && \
    mv /var/lib/pacman /usr/lib/pacman && \
    ln -s ../../usr/lib/pacman /var/lib/pacman && \
    /build/check-libraries /build/missing-libraries.txt && \
    /build/check-packages /build/packages.txt && \
    /build/check-dependencies /build/remove-packages.txt && \
    rm -rf /build

# The private half of the keyring's master key, which pacman-key --init made,
# must not ship: with it anyone could sign packages that images built FROM
# this one accept. Checking signatures needs only the public keyring.
RUN gpgconf --homedir /etc/pacman.d/gnupg --kill all && \
    rm -rf /etc/pacman.d/gnupg/private-keys-v1.d /etc/pacman.d/gnupg/openpgp-revocs.d \
           /etc/pacman.d/gnupg/S.* && \
    rm -f /etc/passwd- /etc/shadow- /etc/group- /etc/gshadow- /etc/.pwd.lock


FROM scratch
COPY --from=packages / /

# After the packages, so that none of them replaces a file of ours.
COPY system/etc /etc
COPY system/usr /usr

ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8

# /.mybox is where the quadlet mounts the state of the box. The capabilities
# are what rootless podman inside the box maps its ids with. The settings
# schemas are compiled again so that the override shipped above counts, and
# the sudoers file gets the mode sudo asks for, which git cannot record.
RUN mkdir -p /.mybox && \
    chmod 0440 /etc/sudoers.d/wheel && \
    glib-compile-schemas /usr/share/glib-2.0/schemas && \
    setcap cap_setuid+ep /usr/bin/newuidmap && \
    setcap cap_setgid+ep /usr/bin/newgidmap

# pam_limits becomes optional. A box cannot raise its own hard limits, and a
# limits.d entry above them would otherwise fail every login of the users it names.
RUN sed -i -E 's/^(session[[:space:]]+)required([[:space:]]+pam_limits\.so)/\1optional\2/' \
        /etc/pam.d/su /etc/pam.d/su-l /etc/pam.d/system-auth /etc/pam.d/system-services && \
    ! grep -rqE '^session[[:space:]]+required[[:space:]]+pam_limits' /etc/pam.d

# Units. System units follow 50-mybox.preset. User units are named one by one:
# `--global preset-all` would turn on the whole vendor set. pipewire is off
# because a box with 10-gui is a client of the host's, and a second daemon
# in the box would hide the host's socket.
#
# The accounts that packages declare are created now, so they are in the
# /etc every box starts from. machine-id is left empty: systemd gives each
# box its own at the first start. Empty, not absent, which would mean a
# first boot and run the presets again inside the box.
RUN systemctl preset-all && \
    systemctl --global enable podman.socket podman-restart.service \
                              mybox-gui-sockets.service mybox-xwayland.service && \
    systemctl --global disable pipewire.socket pipewire.service && \
    systemd-sysusers && \
    : > /etc/machine-id && \
    rm -f /etc/passwd- /etc/shadow- /etc/group- /etc/gshadow- /etc/.pwd.lock

# Root's home moves to /var, which persists.
RUN mkdir -p /var/roothome && \
    cp -a /root/. /var/roothome/ && \
    chmod 0700 /var/roothome && \
    rm -rf /root && ln -s var/roothome /root

# Which build this is, readable in the box from /etc/os-release. Late in the
# file, so a new version rebuilds only this and what follows.
ARG MYBOX_VERSION=dev
ARG MYBOX_REVISION=unknown
RUN f=$(readlink -f /etc/os-release) && \
    sed -i '/^IMAGE_ID=/d; /^IMAGE_VERSION=/d; /^MYBOX_REVISION=/d' "$f" && \
    printf 'IMAGE_ID=mybox\nIMAGE_VERSION=%s\nMYBOX_REVISION=%s\n' \
        "$MYBOX_VERSION" "$MYBOX_REVISION" >> "$f"

# A copy of /etc and /var for systemd's tmpfiles.d, which reads from it. The
# skeleton that Arch ships there is removed first, or the copy would nest in it.
RUN rm -rf /usr/share/factory/etc /usr/share/factory/var && \
    mkdir -p /usr/share/factory && \
    cp -a /etc /usr/share/factory/etc && \
    cp -a /var /usr/share/factory/var

# Nothing above may have left a secret that every box would share.
RUN --mount=type=bind,source=build,target=/run/build /run/build/check-root

LABEL org.opencontainers.image.title="mybox" \
      org.opencontainers.image.description="Minimal Arch Linux systemd-PID-1 OCI machine" \
      org.opencontainers.image.source="https://github.com/aboglioli/mybox" \
      org.opencontainers.image.licenses="MIT"

STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
