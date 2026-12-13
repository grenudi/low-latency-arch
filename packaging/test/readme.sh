#!/usr/bin/env bash
# Runs the README's install lines as a person pastes them, the way the package conveyor's repository
# workflow runs a repository README's `<!-- snippet:repo-pacman -->` block (and with its awk): on a clean
# Arch system booted with systemd, as a user with sudo, from the live [grenudi]. The system starts the
# way the author's does - pacman.conf with [grenudi] twice, an earlier /etc/scx_loader.toml - so the
# guards are proven: no third [grenudi], the old file kept under a dated name. Then the blocks
# turn-it-on, check.sh, and undo.
#
# usage: readme.sh README   (run as root inside that container)
set -euo pipefail
readme="$1"
here="$(dirname "$(readlink -f "$0")")"
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "  ok    $*"; }
# snippet NAME: the lines of the README's block marked <!-- snippet:NAME --> (the conveyor's awk)
snippet() { awk -v m="<!-- snippet:$1 -->" '$0 == m { want = 1; next } want && /^```/ { if (inblock) exit; inblock = 1; next } inblock { print }' "$readme"; }

# the shell joins a cgroup of its own and systemd enables the controllers (prove.sh says why)
mkdir -p /sys/fs/cgroup/readme
echo $$ > /sys/fs/cgroup/readme/cgroup.procs
for _ in $(seq 1 120); do [ -S /run/systemd/private ] && break; sleep 0.5; done
timeout 120 systemctl is-system-running --wait >/dev/null 2>&1 || true
systemctl daemon-reexec

pacman-key --init >/dev/null 2>&1
pacman-key --populate archlinux >/dev/null 2>&1
timeout 600 pacman -Syu --noconfirm --needed sudo pipewire pipewire-pulse wireplumber >/dev/null 2>&1 || fail "the base system"
# shellcheck disable=SC2016 # $arch is pacman's, kept literal
section='\n[grenudi]\nServer = https://grenudi.github.io/arch-repository/$arch\nSigLevel = Required\n'
# shellcheck disable=SC2059 # the section is the format, as the README's printf has it
printf "$section$section" >> /etc/pacman.conf
printf 'default_sched = "scx_bpfland"\n' > /etc/scx_loader.toml
mkdir -p /etc/systemd/system/user@.service.d
printf '[Service]\nDelegate=cpu cpuset io memory pids\n' > /etc/systemd/system/user@.service.d/delegate.conf
systemctl daemon-reload
useradd -m u
echo 'u ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/u
loginctl enable-linger u
for _ in $(seq 1 30); do systemctl is-active --quiet user@1000.service && break; sleep 1; done
as_u() { setpriv --reuid=u --regid=u --init-groups env HOME=/home/u XDG_RUNTIME_DIR=/run/user/1000 \
  DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "$@"; }
as_u systemctl --user start pipewire.service pipewire-pulse.service wireplumber.service

# paste NAME: the block run as u, each line stopping the run when it fails; pacman's questions answered yes
paste() {
  local code
  code="$(snippet "$1")"
  [ -n "$code" ] || fail "the README has no block marked snippet:$1"
  (cd /home/u && { yes || true; } | as_u timeout 600 bash -euo pipefail -c "$code") > /tmp/paste.log 2>&1 ||
    { tail -20 /tmp/paste.log >&2; fail "the README's $1 lines"; }
  ok "the README's $1 lines run"
}

paste repo-pacman
paste repo-pacman
[ "$(grep -cx '\[grenudi\]' /etc/pacman.conf)" = 2 ] || fail "pacman.conf has $(grep -cx '\[grenudi\]' /etc/pacman.conf) [grenudi] sections, not the 2 it had"
ok "pasted twice, pacman.conf still has its 2 [grenudi] sections"
moved="$(ls /etc/scx_loader.toml.before-scx-lavd-gaming.* 2>/dev/null || true)"
{ [ "$(grep -c . <<<"$moved")" = 1 ] && grep -qx 'default_sched = "scx_bpfland"' "$moved"; } || fail "the earlier scx_loader.toml is not kept once under a dated name: '$moved'"
ok "the earlier /etc/scx_loader.toml kept as $moved"
paste turn-it-on
[ "$(systemctl is-enabled scx_loader.service)" = enabled ] || fail "scx_loader.service is not enabled"
ok "scx_loader.service enabled"
as_u bash "$here/check.sh" weights config

paste undo
! pacman -Q pipewire-low-latency proton-wine-low-latency scx-lavd-gaming >/dev/null 2>&1 || fail "a package is still installed after the undo"
[ "$(systemctl is-enabled scx_loader.service 2>/dev/null || true)" != enabled ] || fail "scx_loader.service is still enabled after the undo"
[ -z "$(as_u systemctl --user show pipewire.service -p DropInPaths --value)" ] || fail "pipewire.service still takes a drop-in after the undo"
[ -e "$moved" ] || fail "the undo lost the earlier scx_loader.toml"
ok "undone: no package, scx_loader disabled, no drop-in, the earlier file kept"
echo "PASS: the README's install, turn-it-on and undo lines"
