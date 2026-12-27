# mybox

Daily-driver system container: an Arch Linux image with systemd as
PID 1, running as a **rootless podman user quadlet** on top of an
immutable host OS (sibling projects [myos](https://github.com/aboglioli/myos)
/ [myosi](https://github.com/aboglioli/myosi), or any Linux host with
podman ≥ 5). The `mybox@.container` template plus `container/*.conf`
drop-ins are symlinked from this checkout into
`~/.config/containers/systemd`, and the owning
account's systemd user manager owns the lifecycle. Nothing about it is
host root. Every box is a named instance, `mybox@<name>.service`, and the
name is also its hostname, container name and state directory
(`/srv/users/<uid>/<name>`). The default box is `mybox`.

It is intended to feel like a small user OS, not an app container:
a read-only `/usr`, real login sessions, SSH, background services, rootless and rootful
podman inside, Flatpak, the GPU through CDI with nothing installed
inside, KVM. Apps beyond the base come from Flatpak, Homebrew or mise
inside the box, and the CLI and dev tools from a Brewfile on first boot; system packages come from an image built `FROM` this one.

Repository layout, design rules and the reasoning behind them are in
[AGENTS.md](AGENTS.md).

## How it works

Read-only image plus writable state. `/usr` is the image's. `/etc` is an
overlay of the image's `/etc` (lower) and a host-side upper; `/var`,
`/opt`, `/home` and `/srv` are plain binds. All of it lives under one state
bind, `/srv/users/<uid>/<name>`, mounted at `/.mybox`. A pre-init
(`/usr/libexec/mybox/preinit`) assembles it as PID 1 and then execs systemd.
The container is disposable: quadlet recreates it on every stop, restart and
boot, and nothing of value lives inside it.

Nothing is seeded, so a newer image's `/etc` changes reach an existing box:

| On the box | After pulling a newer image |
|---|---|
| file you never touched | updated, it is served from the new lower |
| file you edited | yours wins |
| file only the new image ships | appears |
| file you deleted | stays deleted |

Ask the box what it changed, and reset it without touching your data:

```bash
mybox list              # what this box changed in /etc
mybox diff              # every name in /etc that differs from the image's
mybox diff <path>       # one file, as a diff against the image's
sudo mybox reset <path> # follow the image again for a path, from the next restart
mybox reset-queue       # what the next restart resets; `sudo mybox reset-cancel` drops it
mybox prune             # overrides that no longer override anything
```

`reset` and `prune apply` change nothing while the box runs. They queue the
paths, and the box removes its overrides at the next start, before it mounts
`/etc`.

A box started on an image older than this change shares its machine id with
every other such box. `sudo mybox reset /etc/machine-id` and a restart give it
one of its own; its earlier journal stays on disk under the old id.

`mybox list` marks each path `local` (the image has no such file), `changed`,
`deleted`, or `same`: a copy equal to the image's file, which no longer
follows the image until `sudo mybox prune apply` drops it.

Some of `/etc` is for root only (`sudoers`, `shadow`, the ssh host keys).
Without `sudo`, `list` marks such a path `denied`, `diff` ends with a line
`Not compared: <path>` for each, and `prune` leaves them alone. With `sudo`
they see everything.

A factory reset of configuration is `rm -rf /srv/users/<uid>/<name>/etc/diff`
while the box is stopped; `/home`, flatpaks and container images stay. If the
pre-init cannot assemble a tree it fails the unit rather than boot degraded;
the reason is in `journalctl --user -u mybox@<name>`. Design details live in
[AGENTS.md](AGENTS.md).

## Where things are mounted

Three places, by what the thing is. Drop-ins you add should follow them.

| What | Host | In the box |
|---|---|---|
| the box's state | `/srv/users/<uid>/<name>` | `/.mybox` (→ `/etc`, `/var`, `/opt`), `/home`, `/srv` |
| shared from the host | see below | `/mnt/host/<thing>` |
| the box's own runtime mounts | — | `/run/mybox/` |

| Drop-in | Host | In the box |
|---|---|---|
| `10-gui` | `%t/wayland-1`, `%t/pipewire-0`, `%t/pulse/native` | `/mnt/host/gui/` |
| `50-ssh-keys` | `~/.ssh` (read-only) | `/mnt/host/ssh` |
| `60-shared-folder` | `~/shared` | `/mnt/host/shared` |

`%t` is `/run/user/<uid>`. Devices keep their `/dev` paths. Nothing
is installed on the host besides the quadlet links.

## Quick start

A box under your own account with the GPU through CDI. For a desktop box,
add `+10-gui`: its apps then draw on your compositor and it runs while your
graphical session does:

```bash
just install        # box `mybox`: link template + default drop-ins, daemon-reload
just build          # OPTIONAL: local build over the published reference,
                    # into YOUR rootless store; skip it and the quadlet
                    # pulls ghcr.io/aboglioli/mybox instead
just start          # or log in again: 01-boot starts it with your user manager
just status
just login          # full PAM session as the runtime user
```

More boxes are more names, each with its own state, hostname and
drop-ins:

```bash
just install dev                                     # default drop-ins
just install games 01-boot 20-gpu 30-nvidia    # explicit set, no desktop
just start games && just enter games
```

`85-ports` publishes the box's sshd on host port 2222, and a host port
belongs to one box at a time. For another box, or any port of your own,
replace the link with a real file of the same name. `just install` and
`just sync` only manage links, so a real file is never overwritten:

```bash
D=~/.config/containers/systemd/mybox@dev.container.d
rm "$D/85-ports.conf"
printf '[Container]\nPublishPort=2223:2222\nPublishPort=127.0.0.1:8080:8080\n' \
  > "$D/85-ports.conf"
```

The same holds for any drop-in: a real file under its name is yours.

Host prereqs: rootless podman with a subuid/subgid range of at least
200000 for your account (nested podman inside needs 165536 of them), and
a `/srv/users/<uid>` directory you own — the rootless half of the
myenv storage convention. On myosi both exist already.

| Recipe | What it does |
|---|---|
| `just build` | local build tagged over the published reference, into your rootless store |
| `just install [name] [drop-ins…]` | **symlink** the template + the box's chosen drop-ins into `~/.config/containers/systemd`, `daemon-reload`. Declarative: removes previously-installed drop-ins not in the set. `+name` adds to the default set |
| `just start` / `stop [name]` | start/stop the box — stop removes the container; the state survives |
| `just sync` | repoint every installed link at this checkout (and turn copies from older installs into links), then `daemon-reload` |
| `just restart [name]` | `sync`, then recreate against the current image + drop-ins |
| `just status` | unit + container state of every box |
| `just logs [name]` | follow the box's journal |
| `just enter [name] [user]` | login shell (`podman exec` + `runuser -l`): the account's shell, in its home, with `SHELL` set and your terminal's `TERM`/`COLORTERM` (truecolor) |
| `just login [name] [user]` | full PAM/logind session (`login -f`) |
| `just check` | lint the scripts and run the tests; needs no build |
| `just check-image` / `check-boot` | check the image you built, then boot a throwaway box from it |

The links point into the checkout you ran `just install` from, so an
edit there is live at the next `just restart`. Install from the checkout
you keep: deleting it (a worktree, say) leaves dangling units, and
switching its branch changes the box at its next restart. Editing an
installed drop-in edits the repo file; keep host-local settings in a
drop-in of your own name, or in a real file that replaces a shipped one,
as with the ports above.

`name` defaults to `mybox` and must be a valid hostname: lowercase
letters, digits and inner dashes. Justfile knobs (env vars):
`MYBOX_NAME`, `MYBOX_IMAGE`, `MYBOX_USERNAME`,
`MYBOX_DROPINS`. Everything else — GUI, GPU, devices, image variant,
runtime user — is a drop-in in `container/` (see `container/README.md`).
Persistence is not: it is part of `mybox@.container` and always on.

## Isolated box

Run the box under a **dedicated system account** that owns nothing but
the box. That is the shape for untrusted code — games from anywhere, a
future streaming server: whatever escapes the box lands as an account
with no home worth reading, no keys and no other services.

```bash
sudo useradd -r -m -d /var/lib/games -s /usr/sbin/nologin games
echo 'games:3000000:1000000' | sudo tee -a /etc/subuid /etc/subgid  # a free range
sudo install -d -o games -g games -m 0700 /srv/users/$(id -u games)
sudo loginctl enable-linger games        # its user manager starts at boot

sudo machinectl shell games@ /bin/bash   # a shell as games, with its user bus
git clone https://github.com/aboglioli/mybox && cd mybox  # your tree is not readable from here
just install games 01-boot 20-gpu 30-nvidia
just start games
```

`machinectl shell` rather than `sudo -u`: it opens a real session, so
`systemctl --user` and rootless podman find the account's runtime dir
and bus.

`01-boot.conf` starts it with that account's user manager, which linger
brings up at boot — no login involved. Verified end to end: restarting
the account's `user@<uid>.service` brought the box up on its own, with
the GPU and box root at the account's first
subuid.

The account's sockets are not your desktop's, so this shape is headless:
no `10-gui.conf` (the sockets are yours, and other accounts
cannot traverse your runtime dir). Make sure your own state is not world-readable, or
the isolation stops at file permissions: `/srv/users/<uid>` and
anything holding keys should be `0700`.

## Installing by hand

Every file is **correct exactly as it sits in this repo**. `just install`
symlinks them and generates nothing, so `ln -s` by hand gives the same
install:

| Repo file | Installs to |
|---|---|
| `mybox@.container` | `~/.config/containers/systemd/mybox@.container` |
| *(per box)* a symlink to it | `~/.config/containers/systemd/mybox@<name>.container` |
| `container/<drop-in>.conf` | `~/.config/containers/systemd/mybox@<name>.container.d/` |

```bash
Q=~/.config/containers/systemd
mkdir -p $Q/mybox@mybox.container.d
ln -s "$PWD/mybox@.container" $Q/
ln -s mybox@.container $Q/mybox@mybox.container
for d in 01-boot 10-gui 20-gpu 30-nvidia 85-ports; do
  ln -s "$PWD/container/$d.conf" $Q/mybox@mybox.container.d/
done
systemctl --user daemon-reload
systemctl --user start mybox@mybox
```

**The instance name is the box.** `%i` resolves to it everywhere,
including every `/srv/users/%U/%i` path, so `mybox@games` is an
independent box with its own state, hostname and container name. The
symlink is what lets a box carry its own `[Install]` (`01-boot`, `10-gui`) and its
own drop-ins. `systemctl --user start mybox@<name>` works without one,
but such a box gets only the drop-ins in the shared
`mybox@.container.d/`. Two boxes on one host need different
`PublishPort=` host ports; nothing else clashes.

Check what the generator really does:

```bash
/usr/lib/systemd/user-generators/podman-user-generator --dryrun | grep -A3 Loading
systemctl --user cat mybox@mybox.service
```

## Start model

`01-boot` starts the box with its owner's user manager: at login, or at
boot with linger. It is in the default set, and it is what the isolated
account uses. With neither drop-in, only `just start` starts it.

Add `10-gui` and the box instead runs with the graphical session: at boot
the start is skipped, because there is no wayland socket yet, and the
session starts it. It stops when the session ends and restarts with the
compositor. `just start` with no session does nothing and reports success.
For a box with no desktop, leave `10-gui` out.

Leave `10-gui` out of a box that must outlive your graphical session:
anything running in a `10-gui` box ends with it.

## Runtime user

The image bakes NO user. `mybox-user-setup.service` creates one at boot
from env — with no env at all you get a user named like the host account
that owns the box (the quadlet passes it as `MYBOX_HOST_USER`), with
1000 / 1000 / fish. A host name the box cannot use (not a valid login
name, or already a system account of the image) falls back to `user`. Keep uid 1000: keep-id maps exactly that
box uid to the owning host account, whatever its own uid is.

```
MYBOX_USER / MYBOX_UID / MYBOX_GID / MYBOX_SHELL
MYBOX_AUTHORIZED_KEYS      comma-separated ssh keys
```

Set them in `/srv/users/<uid>/<name>/container.env`, which the quadlet loads and
creates empty on first start — per instance, no wiring (see
`container.env.example`). An `Environment=` in a drop-in overrides it. `MYBOX_AUTHORIZED_KEYS` is
synced every boot to `/etc/ssh/authorized_keys.d/<user>`; sshd reads
that alongside `~/.ssh/authorized_keys`. Local alternative — bind-mount
a host file instead:

```
Volume=/srv/users/%U/%i/authorized_keys:/etc/ssh/authorized_keys.d/<user>:ro
```

sshd listens on **port 2222**, published on the host by
`85-ports.conf`. Auth is
pubkey-only; the runtime user has an empty password (console/`podman
exec` entry only) and NOPASSWD sudo.

The account is created once; its groups (`wheel video render input audio
kvm`, plus those a variant image adds, such as `libvirt` in virt, and those
you list in `/etc/mybox/user-groups.d/<name>.conf`) are applied on every
start. A group that is no longer listed is left at the next start; one you
joined by hand with `gpasswd` is never touched.

## Adding software

| What | Where |
|---|---|
| CLI and TUI tools | Homebrew, in `/home` |
| language runtimes, developer CLIs | mise (from Homebrew), installs into `/home` |
| GUI apps | Flatpak |
| services | nested quadlets or user units |
| system packages | a variant image |

The base ships gcc, make, pkgconf, python and the headers, so cgo, Rust
linking, native modules and tree-sitter parsers compile out of the box. Perl,
autotools and debuggers are not included: take them from Homebrew, or from
pacman in a variant.

**Variants** are directories under `variants/`: a `packages.txt` with the
packages to add and a `rootfs/` with the files the variant ships, among them
the preset that turns its units on. One `variants/Containerfile` builds any of
them on top of the base, so a new variant is a new directory
(`variants/README.md`). The base pins Arch to one snapshot date and keeps that
mirrorlist, so a variant never partially upgrades it. Only the added layers
take extra disk.

The base is trimmed: packages nothing in a box uses are removed, and some
files of the others (static libraries, language-binding sources, translator
tools) are left out. Pacman installs a removed package again when something
needs it. Left-out files are listed in `/etc/pacman.d/mybox-noextract.conf`,
which also says how to get them back.

```bash
just build-variant virt     # localhost/mybox-virt:local, used by 40-virt
```

A box picks its image with an `Image=` line in a drop-in. Rebuild
variants after every base update.

The image carries the keys that verify Arch's packages, but not the private
key of its keyring. A variant that adds a repository with a key of its own
makes a new keyring first: `pacman-key --init && pacman-key --populate`.

To try a package without building anything, add a drop-in with
`[Container]` / `ReadOnly=false`: `sudo pacman -S` then writes to the
container's own layer, which is gone at the next restart.

## SSH keys

```bash
just install mybox +50-ssh-keys && just restart      # on the host
```

The drop-in mounts your host `~/.ssh` read-only at `/mnt/host/ssh`, and
the box's ssh config offers the default key names from there, with its own
`~/.ssh` first. `git` over ssh works with no setup. Commit signing can use
the same key instead of gpg:

```bash
git config gpg.format ssh
git config user.signingkey /mnt/host/ssh/id_ed25519.pub
```

Add that key as a signing key on your Git host once.

Anything running as the box user can read the private keys. For a box that
runs untrusted code leave the drop-in out and run `ssh-keygen` inside, which
persists in that box's `/home`. gpg has no drop-in: generate a key in the
box, or use SSH signing as above.

## Homebrew

Every box gets Homebrew for its login user, at
`/home/linuxbrew/.linuxbrew`, the prefix its bottles are built for.
It is not in the image: `/home` is a bind that hides anything the image
puts there, and the prefix must belong to a user that only exists after
`mybox-user-setup`. `mybox-homebrew.service` installs it instead, on the
first boot with network, the way Homebrew documents a git install: a
clone of the brew repository, `brew update` for the latest release and
its portable Ruby, and a cleanup of the downloaded tarball. It takes a
minute or two, does not hold up the boot, and retries on the next boot
if it fails. Once `bin/brew` exists the unit skips itself.

Right after, it installs the CLI and dev tools listed in
`/usr/share/mybox/Brewfile` (`brew bundle`), so the image ships only what
the box itself needs and the tools come at Homebrew's newer versions.
That also happens once: a failed or partial run retries next boot, and
after a complete one the tools are yours to upgrade or remove. A box that
already had Homebrew installs the bundle at its next boot. To pick up what
a newer image adds to the Brewfile, run
`brew bundle install --file /usr/share/mybox/Brewfile`. Shell integration
(mise activation, prompt, history) belongs to your dotfiles; the image
only puts `brew shellenv` in the session.

Homebrew keeps the download of every installed version, and its own
cleanup never removes those. The box does not clean it: that is the job
of whatever manages your user environment — run `brew cleanup
--prune=all -s` now and then, or schedule it with your dotfiles.

It lives in the box's `/home`, so it survives restarts and image
updates, belongs to that one box, and is gone with the box's state.
fish and bash sessions get `brew shellenv` once it is there (not root:
brew refuses to run as root). Bottles need nothing else; a formula that
builds from source needs `brew install gcc` first.

```bash
journalctl -u mybox-homebrew        # inside the box: how the install went
```

## Networking

`Network=pasta`: the box shares the host's addresses and reaches whatever
the owning account can. Inbound is through `PublishPort=` —
`85-ports.conf` holds every published port: the box's sshd at
`<host>:2222` by default, plus whatever else you serve, in a local file
of the same name (see its comment for the formats).

Rootless cannot give the box its own LAN address: no macvlan, no port on
the host's bridge, no static IP or MAC. DNS is
baked into the image (resolved.conf.d + nsswitch `resolve`).

## GPU

`20-gpu.conf` binds `/dev/dri`, `/dev/snd` and `/dev/input`;
`30-nvidia.conf` adds the NVIDIA GPU through **CDI**. Rootless podman
has no device cgroup, so the host's own permissions decide what opens:

- render nodes, `/dev/nvidia*`, `/dev/kvm`, `/dev/fuse` and
  `/dev/net/tun` are `0666`;
- sound and game controllers open through the ACLs logind's uaccess
  grants the seat's user — which keep-id makes the box user;
- **keyboards and mice do not**: verified on a laptop, neither box root
  nor the box user can open the keyboard's event node.

`/dev/input` and `/dev/snd` are bound as directories, so a controller
plugged in later appears inside. hidraw nodes cannot be bound that way;
Steam Input falls back to evdev.

**NVIDIA through CDI only.** Podman injects the device nodes and the host
driver's own userland — `libGLX_nvidia`, `libcuda`, the Vulkan and EGL
ICDs, `nvidia-smi` — so it always matches the host kernel module and
nothing is installed inside. Needs a CDI spec on the host
(`nvidia-ctk cdi list` → `nvidia.com/gpu=all`; the myosi nvidia sysexts
generate it at boot). The drop-in sets no `NVIDIA_*` environment on
purpose: CDI does not read it, and it is what wakes a legacy
`nvidia-container-runtime-hook` if a host still registers one.

Verified rootless on a desktop and a hybrid laptop with NVIDIA GPUs:
`nvidia-smi`, Vulkan, EGL and GLX on NVIDIA; on the laptop, windows in
niri from native Wayland (`vkcube`), X11 through the box's Xwayland
(`glxgears`), a nested gamescope, and GLX offloaded to the discrete GPU.

**X11 apps** get Xwayland inside the box: the base ships
`xorg-xwayland` + `xwayland-satellite`, and `mybox-xwayland.service` starts
it on `DISPLAY=:0` whenever the host wayland socket is there. The host's
own `:0` is unreachable — niri keeps it as an abstract socket, which is
network-namespace scoped.

**Compositors inside the box** run as clients of the host's (gamescope,
sway or niri nested in a window) or headless (`gamescope --backend
headless`, for streaming). One that takes over the screen from a TTY does
not work: rootless cannot become DRM master or open virtual terminals.

**Intel, AMD and nouveau** need no drop-in beyond `20-gpu`: their
drivers talk to a stable kernel interface, so the image ships their
userland (mesa, the Vulkan drivers, VA-API) and it works with any recent
host kernel. Intel graphics older than Skylake get OpenGL and video decode but
no Vulkan. Only NVIDIA's proprietary driver has to come from the host.

**Choosing a GPU.** Apps render on the GPU the compositor uses, like any
desktop app — on a laptop usually the integrated one. Send a single app to
the other GPU:

| Setup | Other GPU |
|---|---|
| integrated + NVIDIA | `prime-run <app>` |
| integrated + AMD, or two Mesa GPUs | `DRI_PRIME=1 <app>` |

Proton, DXVK and most Vulkan games pick the discrete GPU on their own; in
Steam, `prime-run %command%` forces it. `vulkaninfo --summary`,
`glxinfo -B` and `vainfo` show what an app would get, `vkcube` and
`glxgears` render a test window, and `nvtop` (from the Brewfile) shows
which processes use each GPU.

## Games

No gaming image: Steam runs from Flathub inside the box.

```bash
flatpak install --user flathub com.valvesoftware.Steam
flatpak run com.valvesoftware.Steam
```

CDI carries only the 64-bit NVIDIA libraries. Flatpak does not need
them: it installs Flathub's `GL.nvidia-<version>` and
`GL32.nvidia-<version>` extensions for the host's driver version, which
give Steam and Proton both halves. gamescope and MangoHud are Flatpak
extensions too (`com.valvesoftware.Steam.Utility.gamescope`,
`org.freedesktop.Platform.VulkanLayer.MangoHud`).

**Not included:** gamemode (rootless, the box cannot raise its nice limit)
and a streaming server (it needs `/dev/uinput`, which is root-only on the
host).

## Security posture

Rootless end to end: the podman that creates the box is the owning
account's, and **no box uid maps to host root**.

| Knob | State | Why |
|---|---|---|
| rootless user quadlet | on | an escape lands in the owning account, never root |
| `UserNS=keep-id:uid=1000,gid=1000` | on | box uid 1000 = the owning account; box root = its first subuid, which owns nothing on the host |
| dedicated account (Isolated box) | optional | makes the owning account worthless too |
| default seccomp, `/proc` masking | kept | validated with systemd + nested podman + bwrap + flatpak + Steam's pressure-vessel |
| `SYS_ADMIN NET_ADMIN NET_RAW SYS_NICE` | kept | namespaced: the pre-init's overlays, systemd, nested podman (rootful inside needs `NET_ADMIN`), VPNs, ping, realtime audio. None reaches the host |
| no `MKNOD` | dropped | an unprivileged user namespace cannot create device nodes anyway |
| devices | host permissions | no device cgroup rootless; only what the owning account can open — not keyboards |
| `pam_limits` optional | on | the box cannot raise its own hard limits; a limits.d entry above them would otherwise lock every login out |
| `label=disable` | the one open item | `container_t` is denied the GPU's device nodes (NVML: "Insufficient Permissions") and breaks systemd's boot |

Under your own account the box is a strong boundary for what runs as box
root, and an ordinary one for what runs as the box user: that is you.
Run untrusted code under the isolated account, and nested behind the
box's own rootless podman (a second user namespace) on top of that.

Not covered by any of it: the kernel and the GPU driver are shared, as
with every container.

**Store note:** each account has its own rootless image store; the user
quadlet reads its owner's. `just build` builds into it.

## In-container CLI

`mybox` (baked at `/usr/local/bin/mybox`) runs the recipes of
`/usr/share/mybox/just/*.just`, which come with the image, and of
`/etc/mybox/just/*.just`, which are yours: put a `*.just` file there and its
recipes are `mybox` commands. A recipe name can be used once.

`mybox health` also runs every executable in `/etc/mybox/health.d`: a check of
yours exits 0 when all is well and otherwise prints why on one line.

| Recipe | What it does |
|---|---|
| `status` | what this box is: image, state, login user, how many paths of `/etc` differ, GPUs, Homebrew |
| `version` | the mybox release and commit this box runs (also `IMAGE_VERSION` in `/etc/os-release`) |
| `health` | whether the box is as it should be: its root, its login user, its units, Flathub and Homebrew, one line per check |
| `list` | what this box changed in `/etc`: files, links and deletions, each `local`, `changed`, `same` or `deleted`; `denied` is what only root may read |
| `diff [path]` | every name in `/etc` that differs from the image's, or one file as a diff |
| `reset <path>...` | queue paths of `/etc` to follow the image again at the next restart (as root) |
| `reset-queue` | the paths the next restart resets |
| `reset-cancel` | drop the queue (as root) |
| `prune [apply]` | find overrides that no longer override anything; `apply` queues them like `reset` (as root) |

## License

MIT — see [LICENSE](LICENSE).
