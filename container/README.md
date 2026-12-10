# container/

Quadlet drop-ins for the `mybox@.container` template. Podman ≥ 5.0 merges
`*.conf` files from `mybox@<name>.container.d/` into that one box's
`.service`, and from `mybox@.container.d/` into every box's. The
semantics match systemd `.service.d/*.conf`. `just install` puts each
box's selection in its own directory, so boxes never share drop-ins by
accident.

Persistence is **not** here. `mybox@.container` binds
`/srv/users/<uid>/<name>` at `/.mybox` and `/usr/libexec/mybox/preinit`
builds `/etc`, `/var` and `/opt` on top of it before systemd
starts (`/usr` is the image's, read-only), plus plain binds for `/home` and `/srv`. None of it is optional.
A throwaway box is just another name, `just install test` →
`/srv/users/<uid>/test`, and you delete that directory when done
(`podman unshare rm -rf`, since box root's files are in your subuid range).

## Drop-ins

| File | Adds |
|---|---|
| `01-boot.conf` | start with the owning user manager (`default.target`): at login, at boot with linger, and for the isolated account |
| `05-user.conf` | template for pinning `MYBOX_USER`/`UID`/`GID`/`SHELL`/`AUTHORIZED_KEYS` in the repo — all commented, since per-box identity belongs in `/srv/users/<uid>/<name>/container.env` |
| `10-gui.conf` | mounts the session's wayland / pipewire / pulse sockets at `/mnt/host/gui` and ties the box to the graphical session: it starts, stops and restarts with it. Next to `01-boot` it makes the box wait for the session. Only under the desktop account itself |
| `20-gpu.conf` | `/dev/dri`, `/dev/snd`, `/dev/input` — what the owning account may open, not keyboards — and the host's udev database read-only, so tools can find those devices |
| `30-nvidia.conf` | `AddDevice=nvidia.com/gpu=all` via CDI — device nodes and host userland, nothing installed inside |
| `40-virt.conf` | `/dev/kvm`, `/dev/vhost-net` and the virt variant image (`just build-variant virt`) |
| `50-ssh-keys.conf` | host `~/.ssh` read-only at `/mnt/host/ssh`, so ssh and git in the box use your keys |
| `60-shared-folder.conf` | the account's `~/shared` at `/mnt/host/shared`, created if missing |
| `85-ports.conf` | the ports the host publishes — the box's sshd at `<host>:2222`; replace it with a local file of the same name for your own |

## Usage

`just install [name] [drop-ins…]` symlinks the chosen set from the
checkout (see the repo justfile). It substitutes nothing, so linking by
hand gives exactly the same result:

```bash
Q=~/.config/containers/systemd
mkdir -p $Q/mybox@dev.container.d
ln -s "$PWD"/container/{20-gpu,30-nvidia}.conf $Q/mybox@dev.container.d/
systemctl --user daemon-reload
systemctl --user restart mybox@dev
```

## Verifying a drop-in applied

```bash
systemctl --user cat mybox@dev.service   # drop-ins are merged inline
/usr/lib/systemd/user-generators/podman-user-generator --dryrun | grep Loading
```

If a drop-in didn't merge, check the path. It has to be
`mybox@<name>.container.d/`, with the `.d` on the unit name, and the box
needs its `mybox@<name>.container` symlink. Also check the `.conf`
extension and the section headers.

## Drop-in merge semantics

systemd-standard:

- Read in lexicographic order — `10-` before `20-` before `30-`
- Most fields ADD (every `Volume=`, `AddDevice=`, `PodmanArgs=` line
  is additive)
- Singletons (`Image=`, `Network=`, `HostName=`) — LAST setter wins
- To REMOVE a base field, set it empty (`Volume=`), then re-add
