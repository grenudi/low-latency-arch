#!/usr/bin/env bash
# Scheduler trial on a real desktop: which CPU scheduler keeps a running Steam game's worst frames closest to its
# own, while a real compile uses every CPU thread. One MangoHud log for the whole run, split afterwards by the times
# in phases.txt. Each loaded part starts the same clean build from scratch, so every part sees the same work.
#   BASE      60 s: the game alone, as installed.
#   LAVD      70 s: scx_lavd in its gaming mode, as installed (--performance --pinned-slice-us 500).
#   LAVD-LAT  70 s: scx_lavd tuned for latency: shorter slices, preemption for a wider share of latency-critical tasks.
#   BPFLAND   70 s: scx_bpfland, its low-latency mode.
#   FLASH     70 s: scx_flash, its gaming mode.
#   EEVDF     70 s: no sched-ext scheduler: the kernel's own EEVDF (where the packages' cgroup weights act).
# Needs: a Steam game running with MangoHud (MANGOHUD=1 in its launch options), pw-top, scxctl (scx_loader), sudo
# (switching the scheduler; asked once, at the start), and a cargo workspace whose dependencies are already fetched.
# Changes, all undone at the end or on any failure: three lines appended to ~/.config/MangoHud/MangoHud.conf (a copy
# kept and put back); the scheduler switched for each part and put back to scx_loader's default (`scxctl restore`).
# The build writes only to ~/.cache/low-latency-arch-trial-target, removed at the end.
# Logs: ~/.local/share/low-latency-arch/trial/DATE/ (the MangoHud CSV, phases.txt, pw-top and build output per part).
#
# usage: scheduler-trial.sh run CARGO_WORKSPACE   (e.g. a rust-analyzer clone)
set -euo pipefail
export LC_ALL=C
[ "${1:-}" = run ] && [ -n "${2:-}" ] || { sed -n '2,20p' "$0"; exit 2; }
ws="$(readlink -f "$2")"
[ -f "$ws/Cargo.toml" ] || { echo "$ws holds no Cargo.toml." >&2; exit 2; }

out="$HOME/.local/share/low-latency-arch/trial/$(date +%Y%m%d-%H%M%S)"
ph="$out/phases.txt"
mh="$HOME/.config/MangoHud/MangoHud.conf"
tgt="$HOME/.cache/low-latency-arch-trial-target"
gu="$(systemctl --user list-units --plain --no-legend 'app-steam-app*.scope' | cut -d' ' -f1 | head -1)"
n="$(nproc)"

mark() { echo "$(date +%s.%N) $(date +%T.%3N) $*" >> "$ph"; }
sched() { scxctl get 2> /dev/null || echo "kernel scheduler"; }
restore() {
  [ -f "$mh.lla-trial" ] && mv "$mh.lla-trial" "$mh"
  systemctl --user stop lla-trial-build.scope 2> /dev/null || true
  sudo -n scxctl restore > /dev/null 2>&1 || sudo -n scxctl start --sched lavd --mode gaming > /dev/null 2>&1 || true
  rm -rf "$HOME/.cache/low-latency-arch-trial-target"
  mark "restored: scheduler=$(sched)"
}
switch() { # SCHED ARGS... | none
  if [ "$1" = none ]; then
    sudo -n scxctl stop > /dev/null 2>&1 || true
  elif [ "$(sched)" = "no scx scheduler running" ]; then
    sudo -n scxctl start --sched "$1" --args "$2"
  else
    sudo -n scxctl switch --sched "$1" --args "$2"
  fi
  sleep 3
}
part() { # NAME SCHED ARGS
  switch "$2" "${3:-}"
  rm -rf "$HOME/.cache/low-latency-arch-trial-target"
  pw-top -b > "$out/$1.pwtop" 2>&1 &
  local top=$!
  mark "start $1 scheduler=$(sched) args=${3:-none} load=cargo-build-$n-jobs"
  echo "== PART $1 ($(sched)): 70 s."
  (cd "$ws" && systemd-run --user --scope --quiet --collect --unit=lla-trial-build -p RuntimeMaxSec=70 \
    cargo build --release --offline --jobs "$n" --target-dir "$tgt" > "$out/$1.build" 2>&1) || true
  mark "end $1 scheduler=$(sched) crates-compiled=$(grep -c '^ *Compiling' "$out/$1.build" || true)"
  kill "$top" 2> /dev/null || true
  sudo -n true 2> /dev/null || true # keeps the password fresh, so nothing asks again inside the game
}

[ -n "$gu" ] || { echo "No Steam game scope (app-steam-app*.scope) is running: start the game first." >&2; exit 1; }
[ -f "$mh" ] || { echo "No $mh: MangoHud's config is needed for its log settings." >&2; exit 1; }
echo "Total about 8 minutes. Press Shift+F4, then Shift+F2, once each, at the start. That's all."
echo "Your password, once, for switching the scheduler:"
sudo -v
mkdir -p "$out"
cp "$mh" "$mh.lla-trial"
trap restore EXIT INT TERM
printf '\n%s\n%s\n%s\n' "output_folder=$out" 'log_duration=540' 'toggle_logging=Shift_L+F2' >> "$mh"
mark "trial schedulers game=$gu scheduler=$(sched) workspace=$ws cpus=$n"
echo "Now go to the game (steady scene)."
sleep 10
mark "told to press Shift_L+F4"
echo ">>> PRESS Shift_L+F4 NOW (MangoHud reloads its config)."
sleep 6
mark "told to press Shift_L+F2 (one recording starts)"
echo ">>> PRESS Shift_L+F2 NOW - once. Then just play; no more keys."
sleep 8

pw-top -b > "$out/BASE.pwtop" 2>&1 &
top=$!
mark "start BASE load=none scheduler=$(sched)"
echo "== PART BASE (the game alone): 60 s."
sleep 60
mark "end BASE"
kill "$top" 2> /dev/null || true
sudo -n true 2> /dev/null || true

part LAVD lavd "--performance --pinned-slice-us 500"
part LAVD-LAT lavd "--performance --pinned-slice-us 500 --slice-max-us 2000 --preempt-shift 3"
part BPFLAND bpfland "-m performance"
part FLASH flash "-m performance"
part EEVDF none

echo
echo "== ALL DONE. You can stop playing for the test; MangoHud stops its log by itself. Logs in $out."
echo "The scheduler goes back to scx_loader's default (scx_lavd gaming) now."
cat "$ph"
