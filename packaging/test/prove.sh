#!/usr/bin/env bash
# Proves the built packages on a clean Arch system booted with systemd (a privileged container whose
# PID 1 is systemd, as CI runs it): installed by pacman with their depends, then check.sh as a user
# whose systemd manager runs (lingering, with the io controller delegated as CachyOS delegates it): the
# weights, read from the cgroups, and the scheduler's file.
# Last, an admin's change to /etc/scx_loader.toml survives the package installed again (backup=).
#
# usage: prove.sh DIR   (DIR holds the built *.pkg.tar.zst; run as root inside that container)
set -euo pipefail
dir="$1"
here="$(dirname "$(readlink -f "$0")")"
fail() { echo "FAIL: $*" >&2; exit 1; }
# quietly, but a failure shows what it said
run() { "$@" > /tmp/step.log 2>&1 || { tail -30 /tmp/step.log >&2; fail "$*"; }; }

# docker exec puts this shell in the container's root cgroup, and cgroup v2 enables no controller for the
# children of a cgroup that holds processes - if it got there before systemd enabled them, none are (as on
# GitHub's runner). This shell moves to a cgroup of its own and systemd is re-executed to enable them.
mkdir -p /sys/fs/cgroup/prove
echo $$ > /sys/fs/cgroup/prove/cgroup.procs
# the container's systemd has finished starting (degraded is fine: no hardware here); its socket may not be up yet
for _ in $(seq 1 120); do [ -S /run/systemd/private ] && break; sleep 0.5; done
timeout 120 systemctl is-system-running --wait >/dev/null 2>&1 || true
run systemctl daemon-reexec

run timeout 600 pacman -Syu --noconfirm
run timeout 600 pacman -S --noconfirm --needed pipewire-pulse
run timeout 600 pacman -U --noconfirm "$dir"/pipewire-low-latency-*.pkg.tar.zst \
  "$dir"/proton-wine-low-latency-*.pkg.tar.zst "$dir"/scx-lavd-gaming-*.pkg.tar.zst
echo "installed: $(pacman -Q pipewire-low-latency proton-wine-low-latency scx-lavd-gaming | tr '\n' ' ')"

# the io controller delegated to user managers, as CachyOS's cachyos-settings does
# (/usr/lib/systemd/system/user@.service.d/delegate.conf); stock Arch delegates only cpu, memory and pids,
# and there IOWeight is in no effect
mkdir -p /etc/systemd/system/user@.service.d
printf '[Service]\nDelegate=cpu cpuset io memory pids\n' > /etc/systemd/system/user@.service.d/delegate.conf
run systemctl daemon-reload

useradd -m u
uid="$(id -u u)"
run loginctl enable-linger u
for _ in $(seq 1 30); do systemctl is-active --quiet "user@$uid.service" && break; sleep 1; done
systemctl is-active --quiet "user@$uid.service" || fail "u's systemd manager did not start"
as_u() { setpriv --reuid=u --regid=u --init-groups env HOME=/home/u XDG_RUNTIME_DIR="/run/user/$uid" \
  DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" "$@"; }
# nothing logs u in here, so nothing starts the sound services: they are started as a session would
run as_u systemctl --user start pipewire.service pipewire-pulse.service wireplumber.service
# which controllers reach the user's units (a runner whose container lacks one shows it here)
echo "cgroup controllers of u's manager: $(cat "/sys/fs/cgroup/user.slice/user-$uid.slice/user@$uid.service/cgroup.controllers" 2>/dev/null)"
as_u bash "$here/check.sh" weights config

# an admin's own choice is kept when the package is installed again (pacman's backup=)
sed -i 's/^default_mode = .*/default_mode = "LowLatency"/' /etc/scx_loader.toml
run pacman -U --noconfirm "$dir"/scx-lavd-gaming-*.pkg.tar.zst
grep -qx 'default_mode = "LowLatency"' /etc/scx_loader.toml || fail "installed again, the package overwrote an admin's /etc/scx_loader.toml"
echo "  ok    an admin's change to /etc/scx_loader.toml survives the package installed again"
echo "PASS: pipewire-low-latency, proton-wine-low-latency and scx-lavd-gaming, installed and in effect"
