#!/usr/bin/env bash
# One-time preparation of a Debian 13 host for this lab, fully OFFLINE:
# QEMU/KVM, libvirt, Packer, Docker, KVM module and groups - all installed from the
# local bundle in offline/ (created once by fetch-offline.sh). Nothing is
# downloaded.
#
#   sudo bash setup-host.sh
#
# Safe to re-run. build-all.sh runs this if the host is not ready and picks up the
# new groups itself. Log out and back in to use virsh or docker directly.
set -euo pipefail
cd "$(dirname "$0")"
OFF="$PWD/offline"

[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0"; exit 1; }
LAB_USER="${SUDO_USER:-${LAB_USER:-}}"
[ -n "$LAB_USER" ] && [ "$LAB_USER" != root ] \
    || { echo "run via sudo from your normal user (or set LAB_USER=<name>)"; exit 1; }
[ -f "$OFF/debs/Packages" ] && [ -x "$OFF/bin/packer" ] \
    || { echo "ERROR: offline bundle missing - run 'sudo bash fetch-offline.sh' once on an online machine"; exit 1; }

# openssh-client: ssh/scp into the VMs; virt-viewer: open a VM's screen.
# python3-websockify: the WorkAdventure desk viewer; docker-ce + compose plugin:
# run WorkAdventure. All come from the offline bundle - no Docker install at runtime.
HOST_PKGS="qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-clients
           dnsmasq-base python3 python3-venv git python3-websockify kmod procps iproute2 rsync sudo
           openssh-client virt-viewer m4 nodejs
           docker-ce docker-ce-cli containerd.io docker-compose-plugin"

echo "==> [1/5] packages from the local bundle (no internet)"
# apt sees ONLY the bundle: its own sources list and its own package lists,
# so it never tries to reach a mirror.
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/lists/partial"
echo "deb [trusted=yes] file:$OFF/debs ./" > "$TMP/sources.list"
APT=(-o Dir::Etc::sourcelist="$TMP/sources.list" -o Dir::Etc::sourceparts=-
     -o Dir::State::Lists="$TMP/lists" -o APT::Sandbox::User=root)
export DEBIAN_FRONTEND=noninteractive
apt-get "${APT[@]}" update
apt-get "${APT[@]}" install -y --no-install-recommends $HOST_PKGS

echo "==> [2/5] KVM kernel module"
if grep -qw vmx /proc/cpuinfo; then KVM_MOD=kvm_intel
elif grep -qw svm /proc/cpuinfo; then KVM_MOD=kvm_amd
else echo "ERROR: CPU shows no vmx/svm flag: enable virtualization (VT-x/AMD-V) first"; exit 1
fi
modprobe "$KVM_MOD"
echo "$KVM_MOD" > /etc/modules-load.d/suaseclab-kvm.conf   # load on every boot
[ -e /dev/kvm ] || { echo "ERROR: /dev/kvm still missing after modprobe $KVM_MOD"; exit 1; }
# Packer runs QEMU as your normal user, so /dev/kvm must be root:kvm 0660.
# udev normally does this; re-apply its rule, and enforce it if it did not.
udevadm trigger --action=add --sysname-match=kvm 2>/dev/null || true
udevadm settle 2>/dev/null || true
if [ "$(stat -c %G:%a /dev/kvm)" != "kvm:660" ]; then
    chgrp kvm /dev/kvm && chmod 0660 /dev/kvm
    echo 'KERNEL=="kvm", GROUP="kvm", MODE="0660"' > /etc/udev/rules.d/65-suaseclab-kvm.rules
fi
ls -l /dev/kvm

echo "==> [3/5] Packer (from the bundle)"
install -m 0755 "$OFF/bin/packer" /usr/local/bin/packer
packer version

echo "==> [4/5] libvirt + docker daemons"
if [ -d /run/systemd/system ]; then
    systemctl enable --now libvirtd.service docker.service
    systemctl is-active libvirtd.service docker.service
else
    echo "WARNING: systemd is not running; start libvirtd and docker yourself"
fi

echo "==> [5/5] groups for $LAB_USER: libvirt, kvm, docker"
usermod -aG libvirt,kvm,docker "$LAB_USER"
id "$LAB_USER"

echo
echo "Host ready. Next: bash build-all.sh (it picks up the new groups itself)"
