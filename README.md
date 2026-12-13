# low-latency-arch - sound and games first on a loaded CPU

Three small Arch Linux packages (for CachyOS, Manjaro, ...) that keep sound and Steam's games smooth
while something else uses every CPU - a compile, a render, a background job - with no per-load rule.
They are served signed from `[grenudi]`, the shared pacman repository of
[grenudi/arch-repository](https://github.com/grenudi/arch-repository).

| Package | What it does |
|---|---|
| `pipewire-low-latency` | PipeWire, pipewire-pulse and WirePlumber at the top cgroup weight: `CPUWeight=10000`, `IOWeight=10000` (systemd user drop-ins in `/usr/lib/systemd/user/`) |
| `proton-wine-low-latency` | Every game Steam starts, with its Proton/Wine processes, at the same weight: one prefix drop-in, `app-steam-.scope.d`, reaches each `app-steam-app<ID>-<PID>.scope` Steam makes |
| `scx-lavd-gaming` | `scx_lavd` in its gaming mode as the CPU scheduler `scx_loader` starts at boot: `/etc/scx_loader.toml` |

Everything else keeps the default weight 100. A weight is shared among a cgroup's siblings and counts
only under contention: a game's scope against the other applications of `app.slice` (a terminal's
compile, a browser), PipeWire's services against the other services of `session.slice`. When they are
idle, the rest gets it all.

- **I/O:** `IOWeight` takes effect where the io controller is delegated to the user's systemd manager.
  CachyOS does it (`cachyos-settings`); stock Arch and Manjaro delegate only cpu, memory and pids, so
  there the CPU half works and the I/O half is in no effect. This package does not change the delegation.
- **Launchers:** only Steam's own games (`app-steam-app*` scopes). Lutris, Heroic, Bottles and Flatpak
  Steam name their scopes otherwise and are not covered yet.

## Why these, measured

On a 12-thread desktop under a load on every thread (grenudi/one-research, research `sagf-trial-v5`,
decision `2026-12-13-sagf-kept-setup`): the game at default settings ran 19 fps with two thirds of its
frames over 50 ms; with these weights 36 fps; with the weights and `scx_lavd` in gaming mode 35 fps with
a p99 frame time of 45 ms and 0.26% spikes. The same game alone: 48 fps. Sound had no playback xruns
under any load measured: its deadline path is already real-time (PipeWire with rtkit); the weight keeps
its non-real-time helpers (WirePlumber, pipewire-pulse) fed. Nice levels and ananicy rules do not cross
cgroups, so between a game and other load only the cgroup weight and the scheduler decide.

## Install

### In one paste

Paste this into a terminal as your own user (it asks for your password through `sudo`). It trusts
`[grenudi]`'s key, adds `[grenudi]` to `/etc/pacman.conf` only if that section is not there yet, moves an
existing `/etc/scx_loader.toml` aside with the date in its name, installs the three packages (with
`pacman -Syu`, the Arch way: the rest of the system is brought up to date with them), enables
`scx_loader`, and restarts your PipeWire services so the weights take effect now. Running it again
changes nothing more.

```sh
curl -fsSL https://grenudi.github.io/arch-repository/key.asc -o /tmp/grenudi-repo.asc &&
sudo pacman-key --add /tmp/grenudi-repo.asc &&
sudo pacman-key --lsign-key 9D20247C632A47A6AEEA6753C388B6405FCCD5BE &&
{ grep -qx '\[grenudi\]' /etc/pacman.conf ||
  printf '\n[grenudi]\nServer = https://grenudi.github.io/arch-repository/$arch\nSigLevel = Required\n' | sudo tee -a /etc/pacman.conf >/dev/null; } &&
{ [ ! -e /etc/scx_loader.toml ] || pacman -Qqo /etc/scx_loader.toml >/dev/null 2>&1 ||
  sudo mv -v /etc/scx_loader.toml "/etc/scx_loader.toml.before-scx-lavd-gaming.$(date +%Y-%m-%d-%H%M%S)"; } &&
sudo pacman -Syu --needed pipewire-low-latency proton-wine-low-latency scx-lavd-gaming &&
sudo systemctl enable --now scx_loader.service &&
systemctl --user daemon-reload &&
systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service &&
echo 'Sound and games first: installed. After the next reboot, `scxctl get` says: running Lavd in Gaming mode.'
```

Undo, in one paste (`[grenudi]` and its key stay; an `/etc/scx_loader.toml` you had before is still
beside it, under its dated name):

```sh
sudo systemctl disable --now scx_loader.service &&
sudo pacman -R pipewire-low-latency proton-wine-low-latency scx-lavd-gaming &&
systemctl --user daemon-reload &&
systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service &&
echo 'Sound and games first: removed. An /etc/scx_loader.toml you had before is beside it as /etc/scx_loader.toml.before-scx-lavd-gaming.*'
```

Both are tested in clean Arch systems booted with systemd, with `[grenudi]` absent and with it already
present (twice), and with an earlier `/etc/scx_loader.toml` in place.

### Step by step

If `[grenudi]` is not in your `/etc/pacman.conf` yet, add it first; the lines are in
[grenudi/arch-repository's README](https://github.com/grenudi/arch-repository#use-it) (one key, trusted
once). Then:

```sh
sudo pacman -Syu pipewire-low-latency proton-wine-low-latency scx-lavd-gaming
sudo systemctl enable --now scx_loader.service
systemctl --user daemon-reload
```

- The weights take effect for each service at its next start (log out and in, or
  `systemctl --user restart pipewire pipewire-pulse wireplumber`), and for each game at its start.
- `scx_loader.service` is enabled by you, once: on Arch a package ships units and leaves enabling them
  to the admin. It reads `/etc/scx_loader.toml` and starts `scx_lavd --performance --pinned-slice-us 500`
  (scx_loader's own flags for Gaming mode). Leave `scx.service` (the other loader, `/etc/default/scx`)
  disabled: two loaders would fight over the one scheduler slot.
- Any kernel with sched_ext (Arch's and CachyOS's have it since 6.12) runs `scx_lavd`.
- If `/etc/scx_loader.toml` already exists (CachyOS Kernel Manager's scheduler page writes it), pacman
  stops on the conflict: move it aside first, then install.

To check it took (as your user, no root): `packaging/test/check.sh weights scheduler` from this
repository. After a reboot, `scxctl get` says `running Lavd in Gaming mode`.

## Changing or undoing it

- Another scheduler or mode: CachyOS Kernel Manager's scheduler page, or edit `/etc/scx_loader.toml`.
  Your file is kept on updates (a `backup` file: a new one lands beside it as `.pacnew`).
- Another weight for one service: your own drop-in of the same name in `/etc/systemd/user/NAME.d/`
  takes the place of the packaged one.
- Undo: `sudo pacman -R pipewire-low-latency proton-wine-low-latency scx-lavd-gaming`, then
  `sudo systemctl disable --now scx_loader.service` and `systemctl --user daemon-reload`.

## How it is made

- **The packages** are only systemd drop-ins or the one config file, and the licence: no scripts, no
  install hooks. Each [`packaging/arch/NAME/PKGBUILD`](packaging/arch) takes the file beside it from
  this repository at its own release tag (the conveyor fetches only the PKGBUILD), checked by sha256.
- **CI** builds the three in a clean Arch container and proves them in another one booted with systemd
  ([`packaging/test/prove.sh`](packaging/test/prove.sh), then
  [`check.sh`](packaging/test/check.sh)), with the io controller delegated as CachyOS delegates it:
  installed by pacman, PipeWire's three services read
  `cpu.weight` and `io.weight` 10000 from their cgroups and take the `/usr/lib` drop-in, a scope named as Steam names a
  game's reads 10000, `/etc/scx_loader.toml` names `scx_lavd` in Gaming mode, and an admin's change to
  it survives the package installed again. The scheduler itself cannot run in CI's container; that part
  of `check.sh` runs on a real system. CI also fetches each PKGBUILD's files by URL alone, as the
  conveyor will.
- **Release.** Merging a change to a package tags `NAME-v$pkgver-$pkgrel` and attaches its PKGBUILD;
  the [package conveyor](https://github.com/linux-package-distribution-oco/conveyor)'s
  `arch-release.yml` builds it in a clean container and attaches the package, unsigned, with its sha256.
  `[grenudi]` takes it from there, signs it with its one key and serves it.
- **Decisions and research** are recorded in [grenudi/one-research](https://github.com/grenudi/one-research)
  (`tad q about --subject sound-and-games-first`): the measured trial, why `/etc/scx_loader.toml` and not
  another place (decision `2026-12-13-scheduler-as-scx-loader-config`), and what was rejected.

## Licence

The files of this repository are 0BSD ([LICENSE](LICENSE)).
