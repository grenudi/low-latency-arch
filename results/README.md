# results

The measured trials behind the README's charts, as they were recorded, and the charts drawn from them.

| Folder | What |
|---|---|
| `2026-12-13-trial-v5/` | Before the packages, 2026-12-13 00:19: the game alone (BASE), then under a load on all 12 threads with nothing changed (A), with the weights 10000 (B), with the weights and scx_lavd gaming (C) |
| `2026-12-13-trial-v6/` | The installed packages, 2026-12-13 20:01, after a reboot: the game alone (BASE), under the load (P), and under the load with the game keeping one CCX as a cpuset partition (Q, not packaged) |
| `charts/` | Drawn by [`../charts`](../charts) (`cargo run -- write`); CI checks they are what the logs draw |

Each trial folder holds the game's MangoHud log (`*.csv.gz`) and the trial script's `phases.txt`.
The pw-top captures and the research around them are in grenudi/one-research,
`research/sound-and-games-first/`.
