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
Containerfile              base image: install and trim, then a flattened final stage; it only wires
build/                     what the build reads and runs: packages.txt (what is installed, and why),
                           remove-packages.txt and trim-root, check-libraries, check-packages,
                           check-dependencies, check-root, install-variant
mybox@.container           quadlet template (persistence is part of it, always on)
container/*.conf           opt-in drop-ins, symlinked per box by `just install`
variants/<name>/           what a variant adds to the base: packages.txt and, in rootfs/, its files
variants/Containerfile     the one build file of every variant; it runs build/install-variant
system/etc, system/usr     image tree (COPY'd); /etc is also the overlay lower
  etc/systemd/system/      links to /dev/null: the units that are masked
  usr/libexec/mybox/       preinit, user-setup, homebrew-setup, flatpak-setup, link-gui-sockets,
                           etc-list, etc-diff, etc-reset, etc-prune (behind the `mybox` recipes),
                           apply-etc-reset (run by preinit), health-check, status, version;
                           the *.sh files are sourced by them (see Sharing between files)
  usr/lib/mybox/health.d/  one executable per check that `mybox health` adds to its own
  usr/share/mybox/         Brewfile, just/ (in-container recipes), user-groups.d/
tests/                     one `*.test.sh` per behaviour, against temporary directories; `just check`
tests/image/               checks of a built image: check-image.sh runs the scripts of inside/ in a
                           container of it, check-boot.sh boots a box, describe-image.sh lists it
tests/lint.sh              what `just lint` runs; .shellcheckrc holds shellcheck's settings
host/                      what the host recipes run: install-box, sync-boxes, box-status
justfile                   build, check, and install/drive the quadlet on the host; recipes only call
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

Three levels, each a recipe, and CI (`build.yml`) runs the same three on PRs
and pushes; it only publishes on tags.

```bash
just check                  # lint (scripts and workflows) and tests/*.test.sh; no build, no root
just build && just check-image   # contents, installing packages on top, the quadlet
just check-boot             # boots a throwaway box; `just check-boot homebrew` waits for the Brewfile
```

- Run `just check` before every commit. `just lint` finds every shell script
  by its first line, so a new one cannot be left out, and runs shellcheck at
  style level with the optional checks of `.shellcheckrc`, then actionlint
  over the workflows. Both run from images pinned in the `justfile`, so every
  machine and CI report the same findings; it needs podman.
  `tests/script-shape.test.sh` checks what shellcheck does not: the shape
  described under Conventions.
- `check-image` also lets the programs read what the image configures for
  them: `visudo`, `fish --no-execute`, `sshd -T`, `systemd-analyze verify`,
  `systemd-tmpfiles --dry-run`. Add the parser when you add a kind of file.
- `just check-boot` is the proof for changes to `preinit`, the boot scripts, the
  units, the presets and the quadlet. It starts the box with the command the
  quadlet generator makes of `mybox@.container`, with a private state
  directory and no drop-ins. Say in the PR whether it ran.
- Nothing automated covers the drop-ins on real hardware: windows on a
  desktop, GPUs, a VM in the virt variant, ssh through a published port. For
  those, `just install dev && just start dev && just enter dev`, and say what
  was not exercised.
- When you change what the image contains, compare the old and the new image:
  the list of files with mode and owner, and `pacman -Qq`. A layout change
  should show no difference you did not intend.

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
  Whatever walks the upper takes everything that is not a directory: a
  socket left by a daemon is a change of the box too.
- Only configuration lands in `/etc`. A unit of a package that keeps
  sockets or state there (pacman's keyring daemons) is masked, because in a
  box that path is the persistent layer; `check-boot` fails on a socket in
  the upper.
- **The upper layer of `/etc` is never edited while the overlay is mounted.**
  `reset` and `prune apply` append to `/.mybox/etc/reset.queue`; `preinit`
  runs `apply-etc-reset` before it mounts `/etc`. That script checks every
  queued path again, never fails the start, and keeps what it could not
  remove queued.
- `list`, `diff` and `prune` are run by the login user, who may not read all
  of `/etc`. They answer for the rest and name what they left out (`denied`,
  `Not compared:`); they never guess a state for a file they could not read.
  `tests/etc-without-root.test.sh` covers it, and it must run without root.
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
- Creation is one-shot; group binding runs every boot, and membership follows
  the lists both ways: a group that was listed and no longer is, is left.
  `user-setup` records what was listed in `/var/lib/mybox/user-groups`, so a
  group the owner joined by hand is never removed on a guess. If the uid is
  already owned, group binding retargets to the owner. Do not add checks that abort the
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
- The preset ends with `disable *`: a unit is on only when the preset names it.
  A unit that must not start whatever asks for it (udev, kernel mounts, the
  ostree generator that flatpak pulls in and that would mount over `/var`) is
  **masked** with a link to `/dev/null` under `system/etc/systemd/`. Do not also
  list it as `disable`. Mask a template (`gpg-agent@.socket`), never one of its
  instances: `preset-all` deletes the mask of an instance, and the build says
  nothing.
- User units are named one by one because `--global preset-all` would turn on
  the whole vendor set. `pipewire.socket` is disabled globally: a box with
  `10-gui` is a client of the host's pipewire, and a daemon in the box racing
  for the same socket name hides the host's.
- Scripts are executable in git. Do not `chmod` them in the Containerfile.
- **Do not use `Upholds=`** on units with a failable `Condition*=` or
  `Type=oneshot`: a skipped start counts as inactive and it busy-loops (one such
  unit restarted 27,380 times in 4.8 h in a sibling project). Plain `Wants=`.
- Optional units belong to the variant that ships their package, in its preset.

## Rebasing an existing box

Untouched `/etc` files follow the new image; edited ones stay pinned; files the
new image adds appear; deleted ones stay deleted, except the few that
tmpfiles.d copies back from `/usr/share/factory/etc` at every boot (`fstab`,
`hosts`, `issue`, `nsswitch.conf` and others: `grep -rh '^C' /usr/lib/tmpfiles.d`).
`ConditionNeedsUpdate=/etc` works again after a rebase. Before changing a default in `/etc`, ask what an
existing box that edited it will see.

## Conventions

- Base image holds only what the box runs and what must work before Homebrew
  does. CLI and dev tools belong in `system/usr/share/mybox/Brewfile`, installed
  on first boot; system packages belong in a variant.
- A package of the base is a line in `build/packages.txt`, in the group of what
  needs it, with the reason in that group's comment. The Containerfile holds no
  package names and no rationale: it wires files and scripts.
- Everything a variant adds lives in `variants/<name>/`: packages in its
  `packages.txt`, files in its `rootfs/` (preset, tmpfiles, `user-groups.d`,
  health checks, recipes). A variant has no build file of its own:
  `variants/Containerfile` builds all of them and `tests/variants.test.sh`
  checks their layout. The base holds nothing for a package it does not install.
- A variant turns its units on with a preset numbered below 50, never with
  `systemctl enable` in a build step: `install-variant` runs `preset-all`, and
  the base's `50-mybox.preset` ends with `disable *`.
- Drop-ins: GUI, GPU, devices, image variant, ports. A real file of the same
  name replaces a shipped symlink; `just install` and `just sync` only manage
  links and never overwrite a real file. Host mounts go under `/mnt/host/<thing>`,
  the box's own runtime mounts under `/run/mybox/`.
- Two boxes on one host need different `PublishPort=` host ports.
- In-container CLI: `mybox` imports `/usr/share/mybox/just/*.just`, the
  image's, and `/etc/mybox/just/*.just`, the box's. What a box adds to the
  image's configuration goes under `/etc/mybox/` (recipes, `user-groups.d`):
  `/usr` is read-only there, so nothing local can live in `/usr/share`.
- `mybox health` is the one definition of a healthy box: `check-boot` runs it,
  and so does a user. A check that the root model needs is a function of
  `health-check`. A check of something the image ships (a first-boot step, a
  service of a variant) is an executable in `usr/lib/mybox/health.d`, named
  `NN-<what>`: exit 0 when well, otherwise one line that says why and where to
  look. It only reads, needs no root and no remote service, and a state the
  owner chose (a masked unit) is healthy.
- A recipe never writes one of its parameters into its text as `{{name}}`: just
  pastes it into the shell, where a quote or a semicolon runs as a command.
  Both justfiles set `positional-arguments`; a recipe reads `"$1"` or `"$@"`.
  `tests/recipes.test.sh` fails on a spliced parameter.
- **A recipe with logic is a script with a test**; the recipe only calls it. In
  the box the scripts are in `usr/libexec/mybox`, on the host in `host/`.
  Scripts are linted and tested; recipe bodies are neither.
- A value that two files must agree on but cannot share (the image name, the
  state path, the uid, the sshd port, a marker a unit tests and a script
  writes, where brew lives) is stated on each side and compared by
  `tests/agreement.test.sh`. Add the pair there when you add such a value.
- Actions in the workflow are pinned to commit SHAs, with the version as a comment.
- Add or extend a test with every behaviour change of a script. A test runs the
  real script against a temporary directory, through the environment variables
  the script documents, with stubs only for tools that need privileges
  (`useradd`, `runuser`, `chown`), and ends with `<name>: ok`. No shared helper
  files. Break the script on purpose once to see that the test notices.
- The image is public. Nothing generated at build time may be secret or
  per-machine: no private key, no ssh host key, an empty `machine-id`. `build/check-root` fails the build on one; when
  a package generates a secret at install time, delete it in the Containerfile
  and teach the check to look for it.
- Shell scripts have one shape, the one myosc uses: a header that says what the
  script does and why, with `Usage:` and every environment variable it reads;
  `set -euo pipefail` (and `inherit_errexit` where a command substitution may
  fail); `readonly` constants and inputs; the steps as functions named by what
  they do (`read_`, `is_`/`has_`, `require_`, `create_`, `write_`); `main` last,
  one line per step in the order things happen; then `main "$@"`. `preinit` is
  one of the few scripts without `-e`; each says why, and
  `tests/script-shape.test.sh` names them. Comments say why, in general terms.
- Failures, as in myosc:
  - A failure stops the step, it is not only printed. `set -e` is off inside
    a function called from `if`, `!`, `&&` or `||`: where a result decides
    something, test it.
  - Assign, then use. `local value=$(command)` returns the status of `local`,
    so declare first and assign on a line of its own.
  - "Could not find out" is never "no". A check that cannot run fails, or
    says that it could not look (`denied`, `Not compared:`).
  - Write `if`, not `A && B || C`. Messages go to stderr, values to stdout.
  - Never a pipeline whose failure you rely on under `pipefail` (`getent`
    exits 2 on an unused uid).
- myosc is the sibling project and ships near copies of `homebrew-setup`, the
  Brewfile, `prime-run` and `etc-list`/`etc-diff`/`etc-reset`. When a fix in one applies to
  the other, port it and say so in the commit. Nothing is shared by a
  submodule or a copied library.
- A drop-in for a daemon holds only what the box changes, each line with its
  reason. Do not restate a default and do not pin a list the upstream
  maintains (ssh algorithms): `tests/image/inside/contents.sh` fails when sshd
  stops offering OpenSSH's default key exchange.
- NVIDIA only through CDI (no `NVIDIA_*` env, nothing installed inside); Intel,
  AMD and nouveau userland ships in the image.

## Sharing between files

- Share a **rule**, not a line. Two scripts share something only when the
  box breaks if they disagree on it. Two similar loops with different jobs
  stay separate, and no file is named `common`, `utils` or `helpers`.
- What several scripts must agree on is defined once, in a file they source
  that ships beside them. The file has one subject, named by its name, and
  sourcing it only defines constants and functions: no options, no `cd`, no
  `trap`, no exit. It starts with `# shellcheck shell=bash` and says
  "Sourced". A script finds it relative to itself, never through `PATH`.

  | File | Subject | Sourced by |
  |---|---|---|
  | `libexec/mybox/box-paths.sh` | where the box keeps things: the state, the layers of `/etc`, the reset queue, the first-boot markers | every script that touches one, `preinit` included |
  | `libexec/mybox/box-settings.sh` | the `MYBOX_*` settings of the container, the uid of the login user | `user-setup`, `homebrew-setup`, `health-check`, `status` |
  | `libexec/mybox/etc-path.sh` | judging a path below `/etc` so that it cannot leave the layer | `etc-diff`, `etc-reset`, `apply-etc-reset` |
  | `libexec/mybox/operator.sh` | how a `mybox` command fails and asks for root | `etc-list`, `etc-diff`, `etc-reset`, `etc-prune` |
  | `host/quadlets.sh` | where boxes are installed and how the template is linked | `install-box`, `sync-boxes`, `box-status` |

  A script of a unit keeps its own `die`, with its own name in the message.
  The two trees share nothing: `host/` runs on the host, `libexec` in the box.
- What a script shares with a file that is not a script (the quadlet, a unit,
  the `Containerfile`) cannot be sourced. Each side states it and
  `tests/agreement.test.sh` compares them. The same test fails when a path of
  `box-paths.sh` is written out in another script.
- One script calls another only as a command (`etc-prune` runs `etc-list` and
  `etc-reset`, `status` runs `version`).
- A producer and the check of its product stay independent. `check-boot`
  derives the start command from the quadlet instead of repeating it, and a
  test computes what it expects with other tools than the script under test.
  Shared code would let one mistake approve itself.
- Prefer what the platform provides over code: a preset line, a tmpfiles.d
  line, a unit condition.

| Rule | Stated by | Must agree with |
|---|---|---|
| Image name | `mybox@.container` | `justfile`, `check-boot.sh` |
| Where the state is mounted | `box-paths.sh` | `mybox@.container`, the `Containerfile` |
| Uid and gid of the login user | `box-settings.sh` | `mybox@.container` (`keep-id`) |
| sshd's port | `sshd_config.d/50-mybox.conf` | `container/85-ports.conf` |
| First-boot markers | `box-paths.sh` | the units of `homebrew-setup` and `flatpak-setup` |
| Where brew is | `homebrew-setup` | its unit, `profile.d/homebrew.sh`, fish's `60-homebrew.fish` |
| Units that are on | `50-mybox.preset`, a variant's `NN-<name>.preset` | nothing else: no `systemctl enable` for system units |
| What a healthy box is | `health-check` and `health.d` | `check-boot.sh` runs it |
| Which packages may be missing | `build/remove-packages.txt` | `check-dependencies` fails on any other broken dependency |

## Keeping the repository current

- **Arch.** The base tag and `ARCH_SNAPSHOT` in the `Containerfile` have one
  date; bump both. Then build and read the output: `trim-root` fails on a
  name in `remove-packages.txt` that is no longer installed, `check-libraries`
  on a library the trim took from a program that stays, `check-packages` on a
  wanted package that went as an orphan, `check-dependencies` on a package
  that went as an orphan while something still needs it. The summary of the
  CI run lists the size and every package (`just describe-image`). Compare the size and `pacman -Qq`
  with the previous image, run the three checks, rebuild the variants.
- **Pins.** `just` and the checkout action in the workflow, shellcheck and
  actionlint in the `justfile`. Use the latest stable version, pin
  actions by commit SHA, never `:latest` (the quadlet's is the documented
  exception).
- **Upstream defaults.** A drop-in that restates or replaces a default goes
  stale without anyone touching it. After an Arch bump, compare the effective
  configuration with the default (`sshd -T` with and without the drop-in) and
  delete lines that no longer differ.
- **myosc.** The near copies listed under Conventions: after a fix here, look
  at the other side.
- **Documentation.** What a user of a box relies on goes in `README.md`;
  rationale, invariants and gotchas go here. When a file moves, fix every
  mention of it, comments in units and scripts included.
- **Lessons.** When a bug teaches something, add the rule to the section it
  belongs to, in general terms, and remove entries that stopped being true.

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
- No private key and no machine id in the image; `mybox list` sees links.
- Scripts in one shape with tests, `just check` / `check-image` / `check-boot`,
  packages in `build/packages.txt`, libvirt's files in `variants/virt`, masks as
  files.
- Image trimmed and flattened, from 1.96 GB to 1.33 GB; pushed with zstd.
- `mybox reset` and `prune apply` queue; `preinit` applies the queue before it
  mounts `/etc`. `list`, `diff` and `prune` answer without root.
- A box adds recipes, groups and health checks under `/etc/mybox/`.
- `mybox health`; variants as directories of plain files with one build file.
- sshd follows OpenSSH's algorithms.
- pacman's keyring sockets masked; `mybox list` and `status` see every kind
  of entry; the user leaves a group that is no longer listed.
- Shared definitions in sourced files; `mybox status`; lint finds its scripts,
  checks their shape and the workflows; the image check parses its own
  configuration.

## Open items

- Decide how Arch's base tag and snapshot date get bumped: by hand, or a
  scheduled workflow that raises both, builds, smoke-tests and opens a PR.
- A base without the desktop and GPU userland, for a box that is only reached
  over ssh. It cannot be a variant, which only adds; it means splitting the
  base into a core image and a desktop layer on top, and deciding which of
  the two `:latest` is.
- The package check of `check-image` fails now and then at the download and
  passes when run again. The cause is not known; its output is printed now.
