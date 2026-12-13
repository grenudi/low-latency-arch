#!/usr/bin/env bash
# Scheduler trial on a real desktop, under the builds that really run beside a game: a container build (Docker,
# rust:1-alpine, in system.slice like nix-daemon's builds) and a user build (cargo in app.slice, like an IDE's or an
# agent's). Which setup keeps a running Steam game's worst frames closest to its own? One MangoHud log for the
# whole run, split afterwards by the times in phases.txt. Each loaded part starts the same clean build from scratch.
#   BASE            60 s: the game alone, as installed.
#   LAVD-DOCKER     70 s: scx_lavd gaming (as installed), container build.     LAVD-CARGO     70 s: user build.
#   TOP-DOCKER      70 s: the kernel's EEVDF with user.slice at CPUWeight 10000 against system.slice's 100, so the
#                         session (and inside it the game at 10000) outweighs every system-side build.  TOP-CARGO.
#   LAYERED-DOCKER  70 s: scx_layered with one layer that preempts: Steam's game scopes and session.slice (audio,
#                         compositor); everything else in a second layer.                             LAYERED-CARGO.
# Needs: a Steam game running with MangoHud (MANGOHUD=1 in its launch options), pw-top, scxctl (scx_loader),
# scx_layered (scx-scheds), docker with the rust:1-alpine image, sudo (asked once, at the start), and a cargo
# workspace whose dependencies are already in ~/.cargo/registry.
# Changes, all undone at the end or on any failure: three lines appended to ~/.config/MangoHud/MangoHud.conf (a copy
# kept and put back); the scheduler switched and put back to scx_loader's default (`scxctl restore`); user.slice's
# CPUWeight set at runtime and set back to 100. Builds write only to ~/.cache/low-latency-arch-trial-target and a
# container's tmpfs; the container is removed.
# Logs: ~/.local/share/low-latency-arch/trial/DATE/ (the MangoHud CSV, phases.txt, pw-top and build output per part).
#
# usage: scheduler-trial.sh run CARGO_WORKSPACE [SETUP...]   (a rust-analyzer clone; SETUP: BASE LAVD TOP LAYERED,
#        all four when none is named - e.g. "run ~/rust-analyzer BASE TOP LAYERED" to redo only those)
set -euo pipefail
export LC_ALL=C
[ "${1:-}" = run ] && [ -n "${2:-}" ] || { sed -n '2,22p' "$0"; exit 2; }
ws="$(readlink -f "$2")"
[ -f "$ws/Cargo.toml" ] || { echo "$ws holds no Cargo.toml." >&2; exit 2; }
shift 2
setups="${*:-BASE LAVD TOP LAYERED}"
for s in $setups; do
  case "$s" in BASE | LAVD | TOP | LAYERED) ;; *) echo "Unknown setup $s: BASE, LAVD, TOP or LAYERED." >&2; exit 2 ;; esac
done
want() { case " $setups " in *" $1 "*) return 0 ;; esac; return 1; }
# about 74 s per loaded part, two parts per setup; 60 s for BASE; 25 s to start
minutes=$(((25 + $(want BASE && echo 60 || echo 0) + 148 * $(echo "$setups" | tr ' ' '\n' | grep -cv BASE)) / 60 + 1))

out="$HOME/.local/share/low-latency-arch/trial/$(date +%Y%m%d-%H%M%S)"
ph="$out/phases.txt"
mh="$HOME/.config/MangoHud/MangoHud.conf"
tgt="$HOME/.cache/low-latency-arch-trial-target"
gu="$(systemctl --user list-units --plain --no-legend 'app-steam-app*.scope' | cut -d' ' -f1 | head -1)"
n="$(nproc)"
uid="$(id -u)"
ub="user.slice/user-$uid.slice/user@$uid.service"

power() { echo "profile=$(powerprofilesctl get 2> /dev/null) epp=$(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2> /dev/null)"; }
mark() { echo "$(date +%s.%N) $(date +%T.%3N) $*" >> "$ph"; }
sched() { scxctl get 2> /dev/null | grep -v '^no scx' || cat /sys/kernel/sched_ext/root/ops 2> /dev/null || echo "kernel EEVDF"; }
top_weight() { # N
  sudo -n systemctl set-property --runtime user.slice CPUWeight="$1"
  [ "$1" != 100 ] || sudo -n systemctl set-property --runtime user.slice CPUWeight=
}
layered_off() { sudo -n pkill -x scx_layered 2> /dev/null || true; sleep 2; }
# CPU time a cgroup has used, in microseconds (cgroup v2 cpu.stat); 0 when it is gone
usec() { awk '$1 == "usage_usec" { print $2 }' "/sys/fs/cgroup/$1/cpu.stat" 2> /dev/null || echo 0; }
# the raw counters a part's background is computed from afterwards: background = system + app - game - build
counters() { echo "usec: system=$(usec system.slice) app=$(usec "$ub/app.slice") session=$(usec "$ub/session.slice") game=$(usec "$ub/app.slice/$gu")"; }
# before anything changes: what else uses the CPU now, over 5 s - every cgroup but the game, by its own counter
background() {
  local d before after total=0 list=""
  declare -A before
  for d in /sys/fs/cgroup/system.slice/*/ "/sys/fs/cgroup/$ub/app.slice"/*/ "/sys/fs/cgroup/$ub/session.slice"/*/ "/sys/fs/cgroup/$ub/background.slice"/*/; do
    [ -f "$d/cpu.stat" ] && before["$d"]="$(awk '$1 == "usage_usec" { print $2 }' "$d/cpu.stat")"
  done
  sleep 5
  for d in "${!before[@]}"; do
    case "$d" in */"$gu"/) continue ;; esac
    # the desktop itself (audio, compositor, EasyEffects) is listed but not counted as load to hold
    local desk=0
    case "$d" in */session.slice/*/ | */app-com.github.wwmm.easyeffects*/) desk=1 ;; esac
    after="$(awk '$1 == "usage_usec" { print $2 }' "$d/cpu.stat" 2> /dev/null || echo "${before[$d]}")"
    # milli-cores over the 5 s
    local m=$(((after - ${before[$d]}) / 5000))
    [ "$desk" = 1 ] || total=$((total + m))
    [ "$m" -ge 100 ] && list="$list $(basename "$d")=$((m / 10))%"
  done
  echo "$total|$list"
}
restore() {
  [ -f "$mh.lla-trial" ] && mv "$mh.lla-trial" "$mh"
  systemctl --user stop lla-trial-build.scope 2> /dev/null || true
  docker rm -f lla-trial-build > /dev/null 2>&1 || true
  layered_off
  top_weight 100 2> /dev/null || true
  sudo -n scxctl restore > /dev/null 2>&1 || sudo -n scxctl start --sched lavd --mode gaming > /dev/null 2>&1 || true
  rm -rf "$HOME/.cache/low-latency-arch-trial-target"
  mark "restored: scheduler=$(sched) user.slice-weight=$(cat /sys/fs/cgroup/user.slice/cpu.weight)"
}
build() { # NAME docker|cargo - 70 s of the same clean build
  rm -rf "$HOME/.cache/low-latency-arch-trial-target"
  if [ "$2" = docker ]; then
    docker run -d --rm --init --name lla-trial-build -v "$ws:/src:ro" -v "$HOME/.cargo/registry:/usr/local/cargo/registry:ro" \
      --tmpfs /tgt:exec,size=8g -w /src rust:1-alpine cargo build --release --offline --jobs "$n" --target-dir /tgt > /dev/null
    sleep 70
    mark "build-usec $1 $(usec "system.slice/docker-$(docker inspect -f '{{.Id}}' lla-trial-build 2> /dev/null).scope")"
    docker logs lla-trial-build > "$out/$1.build" 2>&1 || true
    docker rm -f lla-trial-build > /dev/null 2>&1 || true
  else
    (cd "$ws" && systemd-run --user --scope --quiet --collect --unit=lla-trial-build \
      cargo build --release --offline --jobs "$n" --target-dir "$tgt" > "$out/$1.build" 2>&1) &
    local bp=$!
    sleep 70
    mark "build-usec $1 $(usec "$ub/app.slice/lla-trial-build.scope")"
    systemctl --user stop lla-trial-build.scope 2> /dev/null || true
    wait "$bp" || true
  fi
}
part() { # NAME docker|cargo
  timeout -k 5 90 stdbuf -oL pw-top -b > "$out/$1.pwtop" 2>&1 &
  local top=$!
  mark "start $1 $(power) scheduler=$(sched) user.slice-weight=$(cat /sys/fs/cgroup/user.slice/cpu.weight) load=$2-build-$n-jobs $(counters)"
  echo "== PART $1 ($(sched), $2 build): 70 s."
  build "$1" "$2"
  mark "end $1 crates-compiled=$(grep -c '^ *Compiling' "$out/$1.build" || true) $(counters)"
  kill "$top" 2> /dev/null || true
  sudo -n true 2> /dev/null || true # keeps the password fresh, so nothing asks again inside the game
}

[ -n "$gu" ] || { echo "No Steam game scope (app-steam-app*.scope) is running: start the game first." >&2; exit 1; }
[ -f "$mh" ] || { echo "No $mh: MangoHud's config is needed for its log settings." >&2; exit 1; }
docker image inspect rust:1-alpine > /dev/null 2>&1 || { echo "No rust:1-alpine image: docker pull rust:1-alpine first." >&2; exit 1; }
[ "$(powerprofilesctl get 2> /dev/null)" = performance ] || echo "Note: the power profile is $(powerprofilesctl get 2> /dev/null), not performance - is the game launched with game-performance? The run records it as it is."
echo "Looking at what else uses the CPU now (5 s)..."
bg="$(background)"
if [ "${bg%%|*}" -ge 500 ]; then
  echo "background load: $((${bg%%|*} / 10))% of one CPU outside the game and the desktop (busiest:${bg#*|}) - results not clean."
  echo "Hold those first (builds, agents, the conveyor), or go on anyway: Enter goes on, Ctrl-C stops (nothing is changed yet)."
  read -r _
else
  echo "background: $((${bg%%|*} / 10))% of one CPU outside the game and the desktop - clean enough."
fi
echo "Total about $minutes minutes ($setups). Press Shift+F4, then Shift+F2, once each, at the start. That's all."
echo "Your password, once, for switching the scheduler and the top-level weight:"
sudo -v
mkdir -p "$out"
cp "$mh" "$mh.lla-trial"
trap restore EXIT INT TERM
printf '\n%s\n%s\n%s\n' "output_folder=$out" "log_duration=$((minutes * 60 + 60))" 'toggle_logging=Shift_L+F2' >> "$mh"
cat > "$out/layered.json" << EOF
[
  { "name": "interactive", "comment": "Steam games and the session (audio, compositor): first, whatever else runs",
    "matches": [ [ { "CgroupPrefix": "$ub/app.slice/app-steam-app" } ], [ { "CgroupPrefix": "$ub/session.slice/" } ] ],
    "kind": { "Open": { "preempt": true, "weight": 10000, "slice_us": 2000 } } },
  { "name": "rest", "comment": "everything else: builds, services, containers",
    "matches": [ [] ],
    "kind": { "Open": { "preempt": false, "weight": 100, "slice_us": 20000 } } }
]
EOF
mark "trial real-builds setups=$setups game=$gu scheduler=$(sched) workspace=$ws cpus=$n background-at-start=${bg%%|*}milli-cores${bg#*|}"
echo "Now go to the game (steady scene)."
sleep 10
mark "told to press Shift_L+F4"
echo ">>> PRESS Shift_L+F4 NOW (MangoHud reloads its config)."
sleep 6
mark "told to press Shift_L+F2 (one recording starts)"
echo ">>> PRESS Shift_L+F2 NOW - once. Then just play; no more keys."
sleep 8

if want BASE; then
  timeout -k 5 80 stdbuf -oL pw-top -b > "$out/BASE.pwtop" 2>&1 &
  top=$!
  mark "start BASE load=none $(power) scheduler=$(sched) $(counters)"
  echo "== PART BASE (the game alone): 60 s."
  sleep 60
  mark "end BASE $(counters)"
  kill "$top" 2> /dev/null || true
  sudo -n true 2> /dev/null || true
fi

if want LAVD; then
  part LAVD-DOCKER docker
  part LAVD-CARGO cargo
fi

if want TOP; then
  sudo -n scxctl stop > /dev/null 2>&1 || true
  top_weight 10000
  sleep 2
  part TOP-DOCKER docker
  part TOP-CARGO cargo
  top_weight 100
fi

if want LAYERED; then
  sudo -n scxctl stop > /dev/null 2>&1 || true
  sudo -n sh -c "scx_layered f:$out/layered.json > $out/layered.log 2>&1 &"
  sleep 4
  case "$(cat /sys/kernel/sched_ext/root/ops 2> /dev/null)" in layered*) ;; *) mark "scx_layered did not start: $(tail -3 "$out/layered.log" | tr '\n' ' ')" ;; esac
  part LAYERED-DOCKER docker
  part LAYERED-CARGO cargo
  layered_off
fi

echo
echo "== ALL DONE. You can stop playing for the test; MangoHud stops its log by itself. Logs in $out."
echo "Everything goes back to the installed setup now (scx_lavd gaming, user.slice at 100)."
cat "$ph"
