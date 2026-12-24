#!/usr/bin/env bash
# Runs in a container of the image, without booting it: checks that the image
# holds what a box needs and nothing the trim removed.
#
# Usage: contents.sh
set -euo pipefail
shopt -s inherit_errexit

fail() {
    echo "contents: FAIL $*" >&2
    exit 1
}

check_boot_chain() {
    /usr/lib/systemd/systemd --version > /dev/null || fail "systemd does not run"
    local command
    for command in preinit user-setup homebrew-setup flatpak-setup link-gui-sockets etc-list etc-diff etc-reset apply-etc-reset etc-prune health-check status version; do
        [ -x "/usr/libexec/mybox/$command" ] || fail "$command is missing or not executable"
    done
    [ -d /.mybox ] || fail "the mount point of the state is missing"
    { [ -d /usr/share/factory/etc ] && [ -d /usr/share/factory/var ]; } || fail "the factory copy of /etc and /var is missing"
}

check_build_identity() {
    grep -q "^IMAGE_ID=mybox$" /etc/os-release || fail "os-release does not name mybox"
    grep -q "^IMAGE_VERSION=." /etc/os-release || fail "os-release has no version"
    mybox version > /dev/null || fail "mybox version does not run"
}

# Units are enabled at build time, so a missing link is a build defect.
check_enabled_units() {
    local unit
    for unit in mybox-user-setup mybox-homebrew flatpak-setup sshd; do
        [ -L "/etc/systemd/system/multi-user.target.wants/$unit.service" ] || fail "$unit.service is not enabled"
    done
    for unit in mybox-gui-sockets mybox-xwayland; do
        [ -L "/etc/systemd/user/default.target.wants/$unit.service" ] || fail "the user unit $unit.service is not enabled"
    done
    [ "$(readlink /etc/systemd/system/systemd-udevd.service)" = /dev/null ] || fail "units of a real machine are not masked"
    # The template, not the instance: preset-all removes the mask of an instance.
    local wanted template
    for wanted in /usr/lib/systemd/system/sockets.target.wants/*@etc-pacman.d-gnupg.socket; do
        template=$(basename "${wanted%%@*}")@.socket
        [ "$(readlink "/etc/systemd/system/$template")" = /dev/null ] || fail "$template would put a socket in /etc: it is not masked"
    done
    [ "$(readlink /etc/systemd/system-generators/ostree-system-generator)" = /dev/null ] || fail "the ostree generator is not masked"
    systemd-analyze verify /usr/lib/systemd/system/mybox-*.service /usr/lib/systemd/system/flatpak-setup.service \
        /usr/lib/systemd/system/proc-unmask.service || fail "a unit file does not parse"
}

check_desktop_and_graphics() {
    local driver
    [ -x /usr/bin/xwayland-satellite ] || fail "xwayland-satellite is missing"
    { [ -e /usr/share/xdg-desktop-portal/portals/gtk.portal ] && [ -e /usr/share/xdg-desktop-portal/portals.conf ]; } || fail "the portal backend is missing"
    for driver in intel radeon nouveau; do
        [ -e "/usr/share/vulkan/icd.d/${driver}_icd.json" ] || fail "the Vulkan driver for $driver is missing"
    done
    { [ -e /usr/lib/dri/iHD_drv_video.so ] && [ -e /usr/lib/dri/radeonsi_drv_video.so ]; } || fail "a video decode driver is missing"
    command -v prime-run vulkaninfo vkcube glxinfo glxgears vainfo > /dev/null || fail "a GPU tool is missing"
    # NVIDIA's userland comes from the host through CDI, matched to its kernel module.
    ! pacman -Qq nvidia-utils > /dev/null 2>&1 || fail "the image ships an NVIDIA userland"
}

# /usr is read-only in a box, so what a user compiles with has to be here.
check_toolchain() {
    command -v gcc g++ make pkgconf python3 > /dev/null || fail "a part of the toolchain is missing"
    python3 -c "import ssl, sqlite3, venv, ensurepip" || fail "python lacks a module that pip and venv need"
    echo "int main(void){return 0;}" | gcc -x c -o /tmp/probe - || fail "gcc cannot build a program"
    grep -q archive.archlinux.org /etc/pacman.d/mirrorlist || fail "the mirrorlist is not the pinned snapshot"
}

check_trim() {
    local package frontends frontend libraries
    for package in perl criu gstreamer libvips; do
        ! pacman -Qq "$package" > /dev/null 2>&1 || fail "$package is installed: the trim did not run"
    done
    { [ ! -e /usr/bin/podman-remote ] && [ ! -e /usr/share/gir-1.0/GLib-2.0.gir ]; } || fail "files the trim leaves out are there"
    # Command line and development tools come from Homebrew.
    [ -f /usr/share/mybox/Brewfile ] || fail "the Brewfile is missing"
    for package in mise zellij atuin btop nvtop; do
        ! pacman -Qq "$package" > /dev/null 2>&1 || fail "$package belongs in the Brewfile, not in the image"
    done
    # gpg asks in the terminal: only those pinentry frontends exist, and they load.
    frontends=$(cd /usr/bin && echo pinentry-*)
    [ "$frontends" = "pinentry-curses pinentry-tty" ] || fail "unexpected pinentry frontends: $frontends"
    for frontend in $frontends; do
        libraries=$(ldd "/usr/bin/$frontend")
        [[ $libraries != *"not found"* ]] || fail "$frontend does not load"
    done
}

# sshd keeps OpenSSH's algorithms: the post-quantum key exchange is one a
# list pinned in the past would not name.
check_sshd() {
    local settings expected
    ssh-keygen -A > /dev/null
    settings=$(sshd -T) || fail "sshd refuses its configuration"
    for expected in "port 2222" "passwordauthentication no" "authenticationmethods publickey" "permitrootlogin prohibit-password"; do
        grep -qix "$expected" <<< "$settings" || fail "sshd is not set to '$expected'"
    done
    grep -qi '^kexalgorithms mlkem768x25519-sha256,' <<< "$settings" || fail "sshd does not offer OpenSSH's default key exchange"
}

# What the image configures is read by the programs it is for, so a mistake
# shows here and not as a login without sudo or a unit that never starts.
check_configuration_parses() {
    local file
    visudo --check --strict > /dev/null || fail "sudo refuses the sudoers files: $(visudo --check --strict 2>&1 | head -n 3)"
    for file in /etc/fish/conf.d/*.fish; do
        fish --no-execute "$file" || fail "fish cannot parse $file"
    done
    for file in /etc/profile.d/editor.sh /etc/profile.d/gpg.sh /etc/profile.d/homebrew.sh /etc/profile.d/xdg.sh; do
        sh -n "$file" || fail "sh cannot parse $file"
    done
    systemd-analyze verify /usr/lib/systemd/system/mybox-*.service /usr/lib/systemd/system/flatpak-setup.service \
        /usr/lib/systemd/system/proc-unmask.service || fail "systemd finds a mistake in a unit of the image"
    systemd-tmpfiles --dry-run --create /usr/lib/tmpfiles.d/mybox.conf > /dev/null || fail "systemd-tmpfiles refuses mybox.conf"
}

main() {
    check_boot_chain
    check_build_identity
    check_enabled_units
    check_sshd
    check_configuration_parses
    check_desktop_and_graphics
    check_toolchain
    check_trim
    echo "contents: ok"
}

main "$@"
