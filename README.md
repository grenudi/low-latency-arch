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

A 12-thread desktop (Ryzen 5 3600, GTX 1080, CachyOS) running Helldivers 2 capped at 48 fps, with
`sha256sum` on every CPU thread beside it. With nothing changed, the game loses most of its frames.
The weights bring the frame rate back, and `scx_lavd` takes out the long frames that the weights alone
leave. The numbers below are drawn from the logs. Nice levels and ananicy rules do not cross cgroups, so
between a game and other load only the cgroup weight and the scheduler decide.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="results/charts/summary-dark.svg">
  <img alt="Median frames per second, 99th-percentile frame time and frames over 50 ms for each setup of trials v5 and v6" src="results/charts/summary-light.svg">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="results/charts/timeline-dark.svg">
  <img alt="The longest frame of every half second over trials v5 and v6, each setup shaded" src="results/charts/timeline-light.svg">
</picture>

<!-- sagf-charts:numbers (written by charts/: cargo run -- write) -->
In trial v5, under the load: nothing changed, **18 fps** and a 99th-percentile frame time of **105 ms**; with the weights alone 35 fps but still 115 ms; with the weights and scx_lavd gaming **34 fps and 45 ms**. In trial v6, with the packages installed: **46 fps and 38 ms**, against 48 fps with the game alone.

| Trial | Setup | Median frame time (fps) | 99th percentile | Frames over 50 ms |
|---|---|---|---|---|
| v5 BASE | Game alone | 20.8 ms (48.0) | 27.8 ms | 0% |
| v5 A | Full load, nothing changed | 55.0 ms (18.2) | 105.3 ms | 68% |
| v5 B | Full load, weights 10000 | 28.9 ms (34.6) | 115.2 ms | 8% |
| v5 C | Full load, weights + scx_lavd gaming | 29.6 ms (33.7) | 44.7 ms | 0.26% |
| v6 BASE | Game alone, packages installed | 20.8 ms (48.0) | 21.2 ms | 0% |
| v6 P | Full load, packages installed | 21.9 ms (45.6) | 37.7 ms | 0.07% |
| v6 Q | Full load, + game keeps one CCX (not packaged) | 20.8 ms (48.0) | 38.6 ms | 0.16% |
<!-- /sagf-charts:numbers -->

**Sound.** From the trial runs' pw-top captures, kept in grenudi/one-research beside the same logs (not
rederived here): the output device had no errors in any part (pw-top's ERR, before and after each part).
The game's microphone stream did: v5 A +2, B 0, C +32; v6 game alone +13, P +46, Q +93. EasyEffects'
sink and source had none in v6. Why capture errors grow under `scx_lavd` is an open question
(grenudi/one-research, backlog `sagf-gap-under-full-load`); playback, which is what you hear, stays clean.

**What to keep in mind.**
- One run per setup, and the game's scenes were not controlled; v6's game-alone part was a lighter scene.
  Compare within a trial: v5's setups one by one, v6's installed packages against the game alone. The
  same setup ran faster in v6 (P) than in v5 (C), in a different scene, after a reboot with the packages
  in place.
- During v6's P and Q another job was flashing a phone over USB on the same machine.
- Q, the game keeping one CCX of CPUs to itself, was measured but is not packaged: it gained little over
  P (decision `2026-12-13-no-core-reservation` in grenudi/one-research).

**Reproduce.** The logs are in [`results/`](results): MangoHud's CSV and the trial's `phases.txt`, as
[`packaging/test/frametime-trial.sh`](packaging/test/frametime-trial.sh) writes them. Each part's window
is its start and end from `phases.txt`, less 5 s at each end; the log's own start comes from its file
name, to the second. The charts, the sentence and the table above are drawn from them by
[`charts/`](charts): `cargo run -- write` there; CI fails when what is committed is not what the logs
give. Median is the N/2-th of the sorted frame times, p99 the 0.99·N-th.

## Install

Add the repository once, then updates come with the rest of your system:

<!-- snippet:repo-pacman -->
```sh
curl -fsSL https://grenudi.github.io/arch-repository/key.asc -o /tmp/grenudi-repo.asc
sudo pacman-key --add /tmp/grenudi-repo.asc
sudo pacman-key --lsign-key 9D20247C632A47A6AEEA6753C388B6405FCCD5BE
grep -qx '\[grenudi\]' /etc/pacman.conf || printf '\n[grenudi]\nServer = https://grenudi.github.io/arch-repository/$arch\nSigLevel = Required\n' | sudo tee -a /etc/pacman.conf
[ ! -e /etc/scx_loader.toml ] || pacman -Qqo /etc/scx_loader.toml >/dev/null 2>&1 || sudo mv -v /etc/scx_loader.toml /etc/scx_loader.toml.before-scx-lavd-gaming.$(date +%Y-%m-%d-%H%M%S)
sudo pacman -Syu --needed pipewire-low-latency proton-wine-low-latency scx-lavd-gaming
```

- `[grenudi]` is the shared repository of [grenudi/arch-repository](https://github.com/grenudi/arch-repository),
  with its one key. Its section is added only if `/etc/pacman.conf` does not have it yet, so pasting
  this again never adds a second copy.
- An `/etc/scx_loader.toml` you already have (CachyOS Kernel Manager's scheduler page writes it) would
  stop pacman on the conflict: it is moved aside first, under a dated name, and stays there.
- `-Syu` rather than `-Sy`: Arch does not support installing from a refreshed database without the
  upgrade that goes with it (a partial upgrade), so the rest of the system comes up to date too.

Installing changes nothing else: like every Arch package, these start nothing by themselves. That is the
next step.

## Turn it on

<!-- snippet:turn-it-on -->
```sh
sudo systemctl enable --now scx_loader.service
systemctl --user daemon-reload
systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service
```

- `scx_loader` starts the scheduler now and at every boot: it reads `/etc/scx_loader.toml` and runs
  `scx_lavd --performance --pinned-slice-us 500` (scx_loader's own flags for Gaming mode). Leave
  `scx.service` (the other loader, `/etc/default/scx`) disabled: two loaders would fight over the one
  scheduler slot. Any kernel with sched_ext (Arch's and CachyOS's have it since 6.12) runs `scx_lavd`.
- The restart gives PipeWire's services their weight now; each game gets it when it starts.

To check it took (as your user, no root): `packaging/test/check.sh weights scheduler` from this
repository. After a reboot, `scxctl get` says `running Lavd in Gaming mode`.

CI runs both blocks above as they are written, in a clean Arch system booted with systemd whose
`pacman.conf` already has `[grenudi]` twice and which has an earlier `/etc/scx_loader.toml`, then the
check ([`packaging/test/readme.sh`](packaging/test/readme.sh)).

## Changing or undoing it

- Another scheduler or mode: CachyOS Kernel Manager's scheduler page, or edit `/etc/scx_loader.toml`.
  Your file is kept on updates (a `backup` file: a new one lands beside it as `.pacnew`).
- Another weight for one service: your own drop-in of the same name in `/etc/systemd/user/NAME.d/`
  takes the place of the packaged one.
- Undo (`[grenudi]` and its key stay; an earlier `/etc/scx_loader.toml` is still beside it, under its
  dated name):

<!-- snippet:undo -->
```sh
sudo systemctl disable --now scx_loader.service
sudo pacman -R pipewire-low-latency proton-wine-low-latency scx-lavd-gaming
systemctl --user daemon-reload
systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service
```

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
