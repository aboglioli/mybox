# mybox — minimal Arch Linux OCI machine image (systemd PID 1).
#
# Arch over Fedora: rolling release, single pacman syntax across
# variants, smaller base. The image bakes NO login user — one public
# image serves any box; mybox-user-setup.service creates the user at
# boot from MYBOX_* env (see container/05-user.conf).
#
# /usr is read-only at runtime; more system packages mean an image built
# FROM this one (variants/). The image's /etc is the LOWER layer of the
# overlay /usr/libexec/mybox/preinit assembles at boot, so it is the live
# content of every box rather than a template to copy — nothing seeds
# anything. /usr/share/factory/{etc,var} is still snapshotted because
# systemd's own tmpfiles.d copies from it, and it stays a useful
# reference to diff a box against.

# The base tag and the package snapshot share one date, so a rebuild resolves
# the same packages. The mirrorlist stays in the image: a variant built FROM
# it installs from the same snapshot and never partially upgrades. Bump both
# together.
FROM docker.io/library/archlinux:base-20261206.0.635019 AS packages
ARG ARCH_SNAPSHOT=2026/12/06

# What packages leave out, honoured by every install from here on, in the
# images built FROM this one too. pacman.conf ends in an [options] section.
COPY system/etc/pacman.d/mybox-noextract.conf /etc/pacman.d/
RUN echo "Include = /etc/pacman.d/mybox-noextract.conf" >> /etc/pacman.conf

# systemd is already in archlinux:base; --needed makes it a no-op.
# Groups: service stack / shell+scm / base cli / nested podman /
# flatpak / GPU drivers / X11 on wayland / toolchain.
# Only what the box itself runs, and what must work before Homebrew does:
# the login shell, git and curl for the Homebrew install, just for the
# mybox CLI, neovim and tmux as fallbacks, rsync for copies from other
# hosts (their non-login ssh has no Homebrew in PATH). The CLI and dev
# tools come from Homebrew on first boot, see system/usr/share/mybox/Brewfile.
# libglvnd + vulkan-icd-loader are the dispatch layers the GPU's vendor
# libraries plug into. NVIDIA's proprietary userland must match the host
# kernel module, so CDI injects the host's own and the image ships none.
# Intel, AMD and nouveau talk to a stable kernel interface instead, so
# their userland lives here, for any host: mesa (OpenGL, AMD video
# decode), the Vulkan drivers, and the Intel VA-API drivers (iHD for
# Broadwell and newer, i965 for older). vulkan-tools / mesa-utils /
# libva-utils show which GPU an app gets (vkcube, glxgears, vulkaninfo,
# vainfo); prime-run is our own script
# (system/usr/local/bin), since Arch's nvidia-prime pulls in nvidia-utils. xorg-xwayland + xwayland-satellite
# give X11 apps (Steam's client among them) a DISPLAY on the host's
# compositor; mybox-xwayland.service starts them when it is there.
# xdg-desktop-portal-gtk is the portal backend: without one, flatpak apps
# get no file chooser, settings or inhibit portals. at-spi2-core gives GTK
# the accessibility bus it looks for.
# Nested podman is crun + pasta + netavark; slirp4netns is gone
# (podman 6 removed it) and buildah/skopeo are vendored into podman.
# fuse-overlayfs stays ONLY as the storage fallback for ephemeral runs:
# without a persistent /var bind the nested graphroot sits on the
# container's own overlay rootfs, and the kernel refuses native
# overlay-on-overlay.
# The toolchain is for cgo, Rust linking, native modules and tree-sitter
# parsers. base-devel would add autotools, a debugger and packaging tools.
RUN echo "Server=https://archive.archlinux.org/repos/${ARCH_SNAPSHOT}/\$repo/os/\$arch" \
        > /etc/pacman.d/mirrorlist && \
    pacman-key --init && \
    pacman -Syyuu --noconfirm && \
    pacman -S  --noconfirm --needed \
        systemd polkit dbus-broker openssh sudo \
        fish git just curl \
        jq tmux neovim \
        rsync unzip diffutils \
        podman crun fuse-overlayfs passt \
        netavark aardvark-dns \
        flatpak xdg-utils xdg-desktop-portal-gtk at-spi2-core \
        xorg-xwayland xwayland-satellite \
        libglvnd vulkan-icd-loader mesa \
        vulkan-intel vulkan-radeon vulkan-nouveau \
        intel-media-driver libva-intel-driver \
        vulkan-tools mesa-utils libva-utils \
        gcc make pkgconf patch m4 && \
    rm -rf /usr/share/doc /usr/share/info && \
    find /usr/share/locale -mindepth 1 -maxdepth 1 -type d \
         ! -name 'en*' -exec rm -rf {} +

# The locale archive is built here, while its sources are still around.
COPY system/etc/locale.gen /etc/locale.gen
RUN locale-gen && rm -rf /usr/share/i18n

# Pacman db lives in /usr: it describes the image's packages, so it ships
# and rebases with them. /var is a bind that hides the image's, so
# tmpfiles.d/mybox.conf recreates the /var/lib/pacman link on every boot.
#
# Then out with everything a box does not use, and proof that what stays
# still loads. Compilers, headers and pkg-config metadata stay: /usr is
# read-only at runtime, so anything a compile needs has to be in the image.
COPY build /build
RUN /build/trim-root /build/remove-packages.txt /etc/pacman.d/mybox-noextract.conf && \
    mv /var/lib/pacman /usr/lib/pacman && \
    ln -s ../../usr/lib/pacman /var/lib/pacman && \
    /build/check-libraries /build/missing-libraries.txt && \
    rm -rf /build

# pacman-key --init made a master key for this keyring, and its private half
# would be in every copy of a public image: anyone could sign packages that
# images built FROM this one accept. Checking signatures only needs the
# public keyring. An image that adds a repository key of its own makes a new
# keyring first: pacman-key --init && pacman-key --populate.
RUN gpgconf --homedir /etc/pacman.d/gnupg --kill all && \
    rm -rf /etc/pacman.d/gnupg/private-keys-v1.d /etc/pacman.d/gnupg/openpgp-revocs.d \
           /etc/pacman.d/gnupg/S.* && \
    rm -f /etc/passwd- /etc/shadow- /etc/group- /etc/gshadow- /etc/.pwd.lock

# Start over from nothing: files deleted above would otherwise still ship in
# the layers of the Arch base and of the install.
FROM scratch
COPY --from=packages / /

# Overlay our config AFTER pacman so nothing clobbers the drop-ins.
COPY system/etc /etc
COPY system/usr /usr
RUN chmod +x /usr/libexec/mybox/flatpak-setup /usr/libexec/mybox/link-gui-sockets \
             /usr/libexec/mybox/preinit /usr/libexec/mybox/user-setup \
             /usr/libexec/mybox/homebrew-setup \
             /usr/local/bin/mybox /usr/local/bin/prime-run && \
    mkdir -p /.mybox

ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8

# Rootless-podman prereq (xattrs survive podman build).
RUN setcap cap_setuid+ep /usr/bin/newuidmap && \
    setcap cap_setgid+ep /usr/bin/newgidmap

# pam_limits from required to optional. The box runs rootless, so its hard
# limits are the owning account's and nothing inside can raise them; any
# package shipping a limits.d entry above them (gamemode's `nice -10`,
# realtime-privileges' rtprio and memlock) would otherwise fail EVERY
# session of a user it names, systemd's user@.service included. Optional,
# the limits that fit still apply and the rest are skipped with a log line.
RUN sed -i -E 's/^(session[[:space:]]+)required([[:space:]]+pam_limits\.so)/\1optional\2/' \
        /etc/pam.d/su /etc/pam.d/su-l /etc/pam.d/system-auth /etc/pam.d/system-services && \
    ! grep -rqE '^session[[:space:]]+required[[:space:]]+pam_limits' /etc/pam.d

# Wire units via 50-mybox.preset. machine-id ships EMPTY: systemd then gives
# each box an id of its own at its first start and writes it to the box's
# /etc, where it stays. An id generated here would be the same in every box
# of a public image. Empty, not absent or "uninitialized": those two mean
# first boot, which would run the presets again inside the box.
#
# --global enable is the user-scope equivalent: it writes symlinks into
# /etc/systemd/user/, which the factory snapshot below carries, so every
# session gets them with no per-user `systemctl --user enable`. Listed
# explicitly rather than via `--global preset-all`, which pulls in the
# whole vendor set (podman.service, podman-auto-update.timer, p11-kit…)
# that this image deliberately leaves off.
#
#   podman.socket / podman-restart.service  rootless API socket +
#       resume of the user's --restart=always containers after a boot
#   mybox-gui-sockets / mybox-xwayland  GUI wiring; both self-gate
#       on Condition= so they are clean no-ops in a headless container
#
# pipewire.socket is DISABLED for the opposite reason. pipewire arrives
# as a dependency and its package enables the socket globally, but the
# usual mybox GUI (10-gui.conf) is a CLIENT of the host's pipewire: the
# host sockets are mounted at /mnt/host/gui and linked into
# XDG_RUNTIME_DIR, and a nested daemon racing to create its own
# pipewire-0 there shadows them — silence, intermittently. A
# box that runs its own compositor (a streaming server) enables it.
#
# systemd-sysusers runs HERE, at build time, so the users and groups
# mybox declares are already in the /etc that every box overlays. The
# overlay makes ConditionNeedsUpdate=/etc work again at runtime (the
# new /usr lower postdates the upper's stamp), so this is now belt and
# braces rather than the only path — but it keeps a first boot from
# depending on that condition firing.
RUN systemctl preset-all && \
    systemctl --global enable podman.socket podman-restart.service \
                              mybox-gui-sockets.service mybox-xwayland.service && \
    systemctl --global disable pipewire.socket pipewire.service && \
    systemd-sysusers && \
    : > /etc/machine-id && \
    rm -f /etc/passwd- /etc/shadow- /etc/group- /etc/gshadow- /etc/.pwd.lock

# User linger is enabled at RUNTIME by mybox-user-setup (it knows the
# configured user name) — a build-time /var/lib/systemd/linger marker
# cannot, and is dropped by logind's StateDirectory re-provisioning.

# Mask host-kernel/hardware units preset can only disable.
RUN for u in \
        systemd-firstboot.service \
        systemd-hwdb-update.service \
        systemd-tmpfiles-setup-dev.service \
        systemd-binfmt.service \
        systemd-machine-id-commit.service \
        systemd-modules-load.service \
        systemd-sysctl.service \
        systemd-udevd.service \
        systemd-udevd-control.socket \
        systemd-udevd-kernel.socket \
        systemd-udev-trigger.service \
        dev-hugepages.mount \
        sys-kernel-config.mount \
        sys-fs-fuse-connections.mount \
        sys-kernel-debug.mount \
        sys-kernel-tracing.mount \
        proc-sys-fs-binfmt_misc.automount; do \
        ln -sf /dev/null /etc/systemd/system/$u; \
    done

# Mask ostree-system-generator (flatpak → ostree dep): on boot it
# generates a bogus var.mount that hides the image's /var (linger
# marker, flatpak state). mybox is never ostree-booted.
RUN mkdir -p /etc/systemd/system-generators && \
    ln -sf /dev/null /etc/systemd/system-generators/ostree-system-generator

# Root's home → /var/roothome so root state rides the persistent /var.
RUN mkdir -p /var/roothome && \
    cp -a /root/. /var/roothome/ && \
    chmod 0700 /var/roothome && \
    rm -rf /root && ln -s var/roothome /root

# Which mybox build this is, readable from inside the box: os-release's
# own IMAGE_ID / IMAGE_VERSION fields, plus the commit. CI passes the
# release tag; a local `just build` passes git describe. Late in the file,
# so a new version rebuilds nothing but this and the factory snapshot.
ARG MYBOX_VERSION=dev
ARG MYBOX_REVISION=unknown
RUN f=$(readlink -f /etc/os-release) && \
    sed -i '/^IMAGE_ID=/d; /^IMAGE_VERSION=/d; /^MYBOX_REVISION=/d' "$f" && \
    printf 'IMAGE_ID=mybox\nIMAGE_VERSION=%s\nMYBOX_REVISION=%s\n' \
        "$MYBOX_VERSION" "$MYBOX_REVISION" >> "$f"

# Freeze /etc and /var as factory trees. rm first: Arch's `filesystem`
# package ships a skeleton /usr/share/factory/etc — cp'ing onto it would
# nest our tree and the seeds would deliver the broken skeleton.
RUN rm -rf /usr/share/factory/etc /usr/share/factory/var && \
    mkdir -p /usr/share/factory && \
    cp -a /etc /usr/share/factory/etc && \
    cp -a /var /usr/share/factory/var

# Nothing above may have left a secret that every box would share.
RUN --mount=type=bind,source=build,target=/run/build /run/build/check-root

LABEL org.opencontainers.image.title="mybox" \
      org.opencontainers.image.description="Minimal Arch Linux systemd-PID-1 OCI machine" \
      org.opencontainers.image.source="https://github.com/aboglioli/mybox" \
      org.opencontainers.image.licenses="MIT" \
      io.containers.autoupdate="registry"

STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
