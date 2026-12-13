#!/usr/bin/env bash
# Frame-time trial on a real desktop: how a running Steam game holds up under a load on every CPU thread, with this
# repository's packages installed, and with the game keeping its own cores. One MangoHud log for the whole run,
# split afterwards by the times in phases.txt.
#   BASE 60 s: the game alone.
#   P    80 s: one busy process per CPU thread (sha256sum of /dev/zero), the installed setup as it is.
#   Q    80 s: the same load, and the game's scope keeps one L3 group of CPUs (cores, their SMT siblings, their
#              cache) as a cgroup v2 cpuset partition: the kernel moves every other process off them at once.
# Needs: a Steam game running with MangoHud (MANGOHUD=1 in its launch options), pw-top, sudo (part Q writes the
# root-owned cpuset.cpus.exclusive of the game's ancestors; asked once, at the start).
# Changes, all undone at the end or on any failure: three lines appended to ~/.config/MangoHud/MangoHud.conf (a copy
# kept and put back); for part Q, cpuset.cpus.exclusive on the game's ancestors and the game's scope as a partition
# root, written back to empty and "member", and AllowedCPUs on the game's scope at runtime, reset.
# Logs: ~/.local/share/low-latency-arch/trial/DATE/ (the MangoHud CSV, phases.txt, pw-top per part).
#
# usage: frametime-trial.sh run
set -euo pipefail
[ "${1:-}" = run ] || { sed -n '2,16p' "$0"; exit 2; }

out="$HOME/.local/share/low-latency-arch/trial/$(date +%Y%m%d-%H%M%S)"
ph="$out/phases.txt"
mh="$HOME/.config/MangoHud/MangoHud.conf"
cg=/sys/fs/cgroup
u1="$cg/user.slice"
u2="$u1/user-$(id -u).slice"
u3="$u2/user@$(id -u).service"
u4="$u3/app.slice"
gu="$(systemctl --user list-units --plain --no-legend 'app-steam-app*.scope' | cut -d' ' -f1 | head -1)"
g="$u4/$gu"
n="$(nproc)"
last=$((n - 1))
# the L3 group of the last CPU: the game's in part Q; the rest of the machine keeps the others
keep="$(cat "/sys/devices/system/cpu/cpu$last/cache/index3/shared_cpu_list")"

mark() { echo "$(date +%s.%N) $(date +%T.%3N) $*" >> "$ph"; }
sched() { scxctl get 2>/dev/null || echo "kernel scheduler"; }
unpartition() {
  echo member | sudo -n tee "$g/cpuset.cpus.partition" > /dev/null 2>&1 || true
  for d in "$g" "$u4" "$u3" "$u2" "$u1"; do echo "" | sudo -n tee "$d/cpuset.cpus.exclusive" > /dev/null 2>&1 || true; done
  systemctl --user set-property --runtime "$gu" AllowedCPUs= 2> /dev/null || true
}
restore() {
  [ -f "$mh.lla-trial" ] && mv "$mh.lla-trial" "$mh"
  systemctl --user stop lla-trial-load-P.scope lla-trial-load-Q.scope 2> /dev/null || true
  unpartition
  mark "restored: game partition=$(cat "$g/cpuset.cpus.partition" 2> /dev/null) game cpus=$(cat "$g/cpuset.cpus.effective" 2> /dev/null) scheduler=$(sched)"
}
part() { # NAME
  pw-top -b > "$out/$1.pwtop" 2>&1 &
  local top=$!
  mark "start $1 load=$n-threads scheduler=$(sched) game-cpus=$(cat "$g/cpuset.cpus.effective" 2> /dev/null || echo all) partition=$(cat "$g/cpuset.cpus.partition" 2> /dev/null || echo none)"
  echo "== PART $1: 80 s."
  # shellcheck disable=SC2016 # expanded by the load's own shell
  systemd-run --user --scope --quiet --collect --unit="lla-trial-load-$1" -p RuntimeMaxSec=80 \
    sh -c 'sleep 2; cat "/sys/fs/cgroup$(cut -d: -f3 /proc/self/cgroup)/cpuset.cpus.effective" > "$1" 2> /dev/null; for i in $(seq "$2"); do sha256sum /dev/zero & done; wait' \
    load "$out/$1.load-cpus" "$n" > /dev/null 2>&1 || true
  mark "end $1 load-cpus=$(cat "$out/$1.load-cpus" 2> /dev/null || echo all) scheduler=$(sched)"
  kill "$top" 2> /dev/null || true
  sudo -n true 2> /dev/null || true # keeps the password fresh, so nothing asks again inside the game
}

[ -n "$gu" ] || { echo "No Steam game scope (app-steam-app*.scope) is running: start the game first." >&2; exit 1; }
[ -f "$mh" ] || { echo "No $mh: MangoHud's config is needed for its log settings." >&2; exit 1; }
[ "$keep" != "0-$last" ] || { echo "This CPU has one L3 group for all its threads; part Q needs two." >&2; exit 1; }
echo "Total about 4.5 minutes. Press Shift+F4, then Shift+F2, once each, at the start. That's all."
echo "Your password, once, for part Q:"
sudo -v
mkdir -p "$out"
cp "$mh" "$mh.lla-trial"
trap restore EXIT INT TERM
printf '\n%s\n%s\n%s\n' "output_folder=$out" 'log_duration=300' 'toggle_logging=Shift_L+F2' >> "$mh"
mark "trial game=$gu weight=$(cat "$g/cpu.weight" 2> /dev/null) scheduler=$(sched) cpus=$n keep-for-game=$keep"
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

part P

# Q: systemd keeps the cpuset controller on down to the game (AllowedCPUs at runtime); then a remote partition:
# every ancestor below the root lends the CPUs as exclusive, and the game's scope becomes a partition root.
systemctl --user set-property --runtime "$gu" AllowedCPUs="0-$last"
for d in "$u1" "$u2" "$u3" "$u4" "$g"; do echo "$keep" | sudo -n tee "$d/cpuset.cpus.exclusive" > /dev/null; done
echo root | sudo -n tee "$g/cpuset.cpus.partition" > /dev/null
sleep 2
state="$(cat "$g/cpuset.cpus.partition")"
mark "partition: game=$state game-cpus=$(cat "$g/cpuset.cpus.effective") app.slice=$(cat "$u4/cpuset.cpus.effective") system.slice=$(cat "$cg/system.slice/cpuset.cpus.effective" 2> /dev/null)"
[ "$state" = root ] || { echo "Part Q could not be applied (partition: $state); restoring." >&2; exit 1; }
part Q
unpartition
mark "unpartitioned: game partition=$(cat "$g/cpuset.cpus.partition") game-cpus=$(cat "$g/cpuset.cpus.effective")"

echo
echo "== ALL DONE. You can stop playing for the test; MangoHud stops its log by itself. Logs in $out."
echo "Everything is back as it was (the packages' weights and scheduler, all CPUs for everyone)."
cat "$ph"
