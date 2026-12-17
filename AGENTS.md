# AGENTS.md — working on mybox

Rules for agents changing this repository. `README.md` is for people using a
box; this file is for whoever edits the box. Your own global directives still
apply; where this file is more specific, it wins inside this tree.

## What this is

An Arch Linux image with systemd as PID 1, run as a **rootless podman user
quadlet** (`mybox@.container`, one instance per box). Nothing is host root.
The instance name is the box's hostname, container name and state directory
(`/srv/users/<uid>/<name>`). Layout:

```
Containerfile              base image: install and trim, then a flattened final stage
build/                     the trim: packages to remove, the script, the library check;
                           check-root, which refuses secrets baked into the image
tests/                     one `*.test.sh` per behaviour, run against temporary directories
mybox@.container           quadlet template (persistence is part of it, always on)
container/*.conf           opt-in drop-ins, symlinked per box by `just install`
variants/                  images built FROM the base
system/etc, system/usr     image tree (COPY'd); /etc is also the overlay lower
  usr/libexec/mybox/       preinit, user-setup, homebrew-setup, flatpak-setup, link-gui-sockets,
                           etc-list, etc-reset, etc-prune (behind the `mybox` recipes)
  usr/share/mybox/         Brewfile, just/ (in-container recipes), user-groups.d/
justfile                   build + install/drive the quadlet on the host
.github/workflows/build.yml
```

## Workflow

- Base branch `main`. Work in a worktree: `.worktrees/<type>-<slug>`.
- Conventional commits, one line, scope = area (`container`, `image`, `gpu`,
  `justfile`, `gui`). Mark breaking changes with `!` — a changed default for
  new boxes counts.
- **Public repository.** Never push, tag or open a PR unless asked in the
  session. Never add `Co-Authored-By`, "Generated with" or any AI attribution
  to commits or PR text.
- PR descriptions are short prose: what changed, why, what you checked and what
  you did not. Pass bodies with a quoted heredoc and no backslash-escaped
  backticks, or GitHub shows the backslashes.
- Releases are calver tags `YYYY.MM.DD[.NN]`; CI builds and pushes
  `ghcr.io/aboglioli/mybox:<tag>` and `:latest`. Do not tag.
- Keep `README.md` user-facing. Design rationale, invariants and gotchas go here.

## Validating a change

CI (`build.yml`) runs on PRs and pushes and only publishes on tags:
shellcheck (`-S warning`) over `system/usr/libexec/mybox/*`,
`system/usr/local/bin/mybox`, `system/etc/profile.d/*.sh`, the scripts in
`build/` and the tests; the tests; image build; smoke test; virt variant build; reinstall of trimmed
packages; quadlet validation. Locally:

```bash
shellcheck -S warning system/usr/libexec/mybox/* build/trim-root build/check-libraries build/check-root tests/*.sh
for test in tests/*.test.sh; do "$test"; done
just --list
/usr/lib/systemd/user-generators/podman-user-generator --dryrun | grep -A3 Loading
```

A real check means `just install dev && just start dev && just enter dev`.
Say so in the PR when you did not boot a box.

## Decisions and exceptions

These are deliberate. Do not "fix" them.

| Item | State | Why |
|---|---|---|
| `Image=ghcr.io/aboglioli/mybox:latest` in the quadlet, `:latest` pushed by CI | accepted | Global rule says pin images; for mybox, `AutoUpdate=registry` rolls the box forward and releases are the periodic update. Pin a date tag in a drop-in to freeze one box |
| Base `FROM docker.io/library/archlinux:base-<date>` + `ARCH_SNAPSHOT` | pinned, bump **both together** | The mirrorlist stays in the image so a variant's `pacman -Sy` resolves the same snapshot and never partially upgrades. A floating base tag with a pinned mirror would be a large silent up/downgrade. Floating both would let variants drift from the base |
| NOPASSWD sudo and an empty password for the box user | accepted | Auth is ssh keys or `podman exec`. For untrusted code use the isolated account, not a password |
| `Network=pasta` | on | Works rootless on myosi. `slirp4netns` is gone in podman 6 |
| `SecurityLabelDisable=true` | the one open security item | `container_t` is denied the GPU nodes and breaks systemd's boot |
| No `mybox status`-style first-boot progress | declined | The journal and `journalctl -u mybox-homebrew` are enough |
| pacman stays in the image | accepted | About 13 MB, and it is what makes the image a base for others. In a box it installs nothing, because `/usr` is read-only |
| Guile's 56 MB stay for `make` | accepted | make links it. Deleting its files while pacman lists it as installed makes gdb crash in an image that adds gdb; they compress to 9 MB |
| No gamemode, no streaming server | not shipped | rootless nice limit is 0; `/dev/uinput` is host-global |

## Image size

The `packages` stage installs and trims; the final image starts `FROM scratch`
and copies the result, because a deletion in a later layer frees nothing.

- **Whole packages** go through `build/remove-packages.txt` with `pacman -Rdd`,
  so the database stays true and an image built `FROM` mybox gets them back as
  a dependency. Orphans go with them and are not listed. `pacman -Dk` reports
  the removed ones as missing; that is expected.
- **Files** of a package that stays go through the NoExtract rules in
  `system/etc/pacman.d/mybox-noextract.conf`. Pacman still lists that package as
  installed and never restores the files by itself, so leave out only what no
  other package could need.
- `build/check-libraries` fails the build when something cannot load. Add a line
  to `build/missing-libraries.txt` only with the reason it is fine. It sees linked
  libraries, not scripts, plugins opened by name or data files: boot a box and try
  the feature as well.
- Hard links become symlinks in the trim, because a copy between stages writes
  every name as its own file.
- Config and units are layers on top of the flattened root, so changing them does
  not rebuild it. Do not delete or rewrite large files there.
- Measure with `podman save <image> | wc -c`; `podman images` can count a layer
  twice.

## Invariants of the root model

- `/usr` is the image's, read-only. `/etc` is the only overlay (lower = the
  image's `/etc`, upper = `/.mybox/etc/diff`). `/var` and `/opt` are plain
  binds; `/home` and `/srv` raw binds. Everything lives under one state bind
  at `/.mybox`, because the kernel refuses overlayfs as an upperdir.
- **Nothing is seeded.** An empty upper is a complete `/etc`; edited files copy
  up and win, untouched files track the image. Never reintroduce seeding.
- `preinit` runs as PID 1, assembles the mounts, then `exec`s systemd. It must
  fail the container rather than boot degraded; publishing the read-only lowers
  (`/run/mybox/lower/etc`) is the only warn-and-continue step.
- Box root owns every tree directory and overlay upper (otherwise
  systemd-tmpfiles refuses an unsafe transition under a user-owned `/var`).
  The host account creates only `home/` and `srv/`.
- The pristine lower is reachable inside at `/run/mybox/lower/etc`.
  `mybox list` / `diff` / `reset` / `prune` work from it. A deleted image file
  is a **whiteout** (char device 0:0) and much of `/etc` is symbolic links
  (enabled units, the timezone), so `find -type f` on the upper misses both.
- Host tooling sees the image's `/etc`, not the box's: `podman exec -u <name>`
  fails for the runtime user. Resolve the name inside (`runuser`, or the uid).
- The journal is persistent on purpose: `/var` owns `/var/log/journal`.
- `/var/lib/pacman` points at the image's `/usr/lib/pacman`.

## Runtime user

- The image bakes no user. `mybox-user-setup.service` creates it at boot from
  `MYBOX_USER/UID/GID/SHELL`. Keep uid/gid 1000: `keep-id` maps exactly that
  box uid to the owning host account.
- Default name = the owning host account (`MYBOX_HOST_USER=%u`, set by the
  quadlet), falling back to `user` for names that are not valid logins or that
  belong to another uid in the image. `MYBOX_USER` always wins.
- **`Environment=` in a drop-in or the template overrides `container.env`.**
  Never set a user-configurable value with `Environment=` in the template; add a
  separate default variable like `MYBOX_HOST_USER`. That is why `05-user.conf`
  is all comments.
- Creation is one-shot; group binding runs every boot. If the uid is already
  owned, group binding retargets to the owner. Do not add checks that abort the
  unit: a wedged `user-setup` locks the box out.
- `just enter` / `login` default to the uid-1000 account resolved inside the
  box, so renamed or older boxes keep working. `MYBOX_USERNAME` overrides.

## Start model

`10-gui` ties the box to the graphical session on purpose: a bound socket is
pinned to the inode it had at container start, and the compositor creates a new
wayland socket on every start. Starting and stopping with the session keeps the
mounted sockets live with no host service to relink them. Do not add one.

`pam_limits` is optional in the base because the box cannot raise its own hard
limits: a `limits.d` entry above them (gamemode ships one) would lock every
login out.

## Units

- No sysexts, no late-merged `/usr`: enable units the ordinary way. System units
  through `system/usr/lib/systemd/system-preset/50-mybox.preset` (`preset-all`
  at build); user units with `systemctl --global enable` at build. Both land in
  the image's `/etc`, which is the overlay lower, so they exist at first boot.
- **Do not use `Upholds=`** on units with a failable `Condition*=` or
  `Type=oneshot`: a skipped start counts as inactive and it busy-loops (one such
  unit restarted 27,380 times in 4.8 h in a sibling project). Plain `Wants=`.
- Optional units belong to the variant that ships their package: enable at its
  build time.

## Rebasing an existing box

Untouched `/etc` files follow the new image; edited ones stay pinned; files the
new image adds appear; deleted ones stay deleted. `ConditionNeedsUpdate=/etc`
works again after a rebase. Before changing a default in `/etc`, ask what an
existing box that edited it will see.

## Conventions

- Base image holds only what the box runs and what must work before Homebrew
  does. CLI and dev tools belong in `system/usr/share/mybox/Brewfile`, installed
  on first boot; system packages belong in a variant.
- Drop-ins: GUI, GPU, devices, image variant, ports. A real file of the same
  name replaces a shipped symlink; `just install` and `just sync` only manage
  links and never overwrite a real file. Host mounts go under `/mnt/host/<thing>`,
  the box's own runtime mounts under `/run/mybox/`.
- Two boxes on one host need different `PublishPort=` host ports.
- In-container CLI: `mybox` scans `/usr/share/mybox/just/*.just`. Slots 00-49
  ship with the image, 50-99 are local additions.
- A recipe that takes arguments is one line calling a script in
  `usr/libexec/mybox` with `"$@"`. Never write an argument into a recipe as
  `{{name}}`: just pastes it into the shell text, where a quote or a semicolon
  runs as a command. Scripts are linted and tested; recipe bodies are neither.
- Add or extend a test with every behaviour change of a script. A test runs the
  real script against a temporary directory, through the environment variables
  the script documents, and ends with `<name>: ok`. No shared helper files.
- The image is public. Nothing generated at build time may be secret or
  per-machine: no private key, no ssh host key, an empty `machine-id`. `build/check-root` fails the build on one; when
  a package generates a secret at install time, delete it in the Containerfile
  and teach the check to look for it.
- Shell scripts: `set -euo pipefail`, explain *why* in comments, never a
  pipeline whose failure exit you rely on under `pipefail` (`getent` exits 2 on
  an unused uid).
- NVIDIA only through CDI (no `NVIDIA_*` env, nothing installed inside); Intel,
  AMD and nouveau userland ships in the image.

## Recent history (to 2026-12)

- Rootless user quadlet template, state in `/srv/users/<uid>/<name>`, GPU via CDI.
- Read-only `/usr` with the Arch snapshot pinned; `/etc` overlay with no seeding.
- Homebrew on first boot, then the Brewfile (`brew bundle`); the image ships
  only what the box itself needs.
- GUI sockets mounted directly (`10-gui`), box tied to the graphical session;
  ssh keys shared as files (`50-ssh-keys`); `~/shared` at `/mnt/host/shared`.
- `85-publish-ssh` became `85-ports`; local files of a shipped drop-in's name
  are kept. Mesa drivers for Intel/AMD/nouveau and `prime-run`; host udev
  database mounted so tools find the GPUs; `mybox version`.
- Box user defaults to the host account name (`MYBOX_HOST_USER`).
- Image trimmed and flattened, from 1.96 GB to 1.33 GB; pushed with zstd.

## Open items

- Decide how Arch's base tag and snapshot date get bumped: by hand, or a
  scheduled workflow that raises both, builds, smoke-tests and opens a PR.
