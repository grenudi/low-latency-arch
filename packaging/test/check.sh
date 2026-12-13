#!/usr/bin/env bash
# Proves what the packages promise, on a running system, as the user (no root): the values are the ones
# the trial measured (grenudi/one-research, research sagf-trial-v5; decision 2026-12-13-sagf-kept-setup).
#
#   weights    PipeWire, pipewire-pulse and WirePlumber, and a scope named as Steam names a game's
#              (app-steam-app<ID>-<PID>.scope, started here for a few seconds around `sleep`): each takes
#              exactly the packaged /usr/lib drop-in (none from ~/.config or /etc), and each running one's
#              cgroup reads cpu.weight and io.weight 10000. io.weight needs the io controller delegated to
#              the user's manager (CachyOS's cachyos-settings does it; stock Arch delegates only cpu,
#              memory and pids) - without it the I/O half is in no effect, and this fails.
#   scheduler  config, plus: scx_loader.service enabled (it starts the scheduler at boot), scx.service
#              (the other loader) not enabled, and `scxctl get` says "running Lavd in Gaming mode".
#              Run it after a reboot: a scheduler started by hand passes too.
#   config     /etc/scx_loader.toml belongs to scx-lavd-gaming and names scx_lavd in Gaming mode, with
#              no /etc/scx_loader/config.toml before it (CI's container cannot run sched_ext).
#
# usage: check.sh weights|scheduler|config ...   Every expectation is checked; any failure fails the run.
set -euo pipefail
[ $# -gt 0 ] || { echo "usage: check.sh weights|scheduler|config ..." >&2; exit 2; }

failed=0
ok() { echo "  ok    $*"; }
bad() { echo "  FAIL  $*" >&2; failed=1; }
# expect WHAT GOT WANT
expect() { if [ "$2" = "$3" ]; then ok "$1: $2"; else bad "$1: '$2', not '$3'"; fi; }

# unit DROPIN: the unit takes exactly DROPIN, and, when running, its cgroup reads both weights 10000
unit() {
  local u="$1" want="$2" props cg
  props="$(systemctl --user show "$u" -p DropInPaths -p ActiveState -p ControlGroup)" || { bad "$u: no answer from the user's systemd"; return; }
  expect "$u drop-ins" "$(sed -n 's/^DropInPaths=//p' <<<"$props")" "$want"
  if [ "$(sed -n 's/^ActiveState=//p' <<<"$props")" != active ]; then
    echo "  --    $u is not running: its cgroup weights are not known yet (start it and run again)"
    return
  fi
  cg="/sys/fs/cgroup$(sed -n 's/^ControlGroup=//p' <<<"$props")"
  expect "$u cpu.weight" "$(cat "$cg/cpu.weight" 2>/dev/null || echo none)" 10000
  expect "$u io.weight" "$(sed -n 's/^default //p' "$cg/io.weight" 2>/dev/null || true)" 10000
}

weights() {
  local s
  for s in pipewire pipewire-pulse wireplumber; do
    unit "$s.service" "/usr/lib/systemd/user/$s.service.d/50-low-latency.conf"
  done
  local scope="app-steam-app0-$$.scope" pid
  systemd-run --user --quiet --scope --slice=app.slice --unit="$scope" sleep 15 &
  pid=$!
  for _ in $(seq 1 50); do systemctl --user is-active --quiet "$scope" && break; sleep 0.1; done
  unit "$scope" /usr/lib/systemd/user/app-steam-.scope.d/50-low-latency.conf
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

config() {
  expect "owner of /etc/scx_loader.toml" "$(pacman -Qqo /etc/scx_loader.toml 2>/dev/null || echo nobody)" scx-lavd-gaming
  expect "/etc/scx_loader.toml default_sched" "$(sed -n 's/^default_sched *= *"\(.*\)"$/\1/p' /etc/scx_loader.toml 2>/dev/null)" scx_lavd
  expect "/etc/scx_loader.toml default_mode" "$(sed -n 's/^default_mode *= *"\(.*\)"$/\1/p' /etc/scx_loader.toml 2>/dev/null)" Gaming
  # scx_loader reads /etc/scx_loader/config.toml first: one there would hide this file
  if [ -e /etc/scx_loader/config.toml ]; then bad "/etc/scx_loader/config.toml exists and takes precedence"; else ok "no /etc/scx_loader/config.toml before it"; fi
}

scheduler() {
  config
  expect "scx_loader.service" "$(systemctl is-enabled scx_loader.service 2>/dev/null || true)" enabled
  if [ "$(systemctl is-enabled scx.service 2>/dev/null || true)" = enabled ]; then bad "scx.service (the other loader) is enabled"; else ok "scx.service (the other loader) is not enabled"; fi
  expect "scxctl get" "$(scxctl get 2>&1 || true)" "running Lavd in Gaming mode"
}

for part in "$@"; do
  case "$part" in
    weights | scheduler | config) echo "$part:"; "$part" ;;
    *) echo "check.sh: no part '$part' (weights, scheduler, config)" >&2; exit 2 ;;
  esac
done
[ "$failed" -eq 0 ] || { echo "FAIL" >&2; exit 1; }
echo "PASS"
