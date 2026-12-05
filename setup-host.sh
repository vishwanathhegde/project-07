#!/usr/bin/env bash
# One-time preparation of a Debian 13 host for this lab:
#   KVM kernel module, QEMU, libvirt, Packer, and group membership.
#
#   sudo bash setup-host.sh
#
# Safe to re-run. Log out and back in afterwards so the new groups apply.
set -euo pipefail

[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0"; exit 1; }
LAB_USER="${SUDO_USER:-${LAB_USER:-}}"
[ -n "$LAB_USER" ] && [ "$LAB_USER" != root ] \
    || { echo "run via sudo from your normal user (or set LAB_USER=<name>)"; exit 1; }

export DEBIAN_FRONTEND=noninteractive

echo "==> [1/5] base packages: QEMU/KVM, libvirt, tools"
apt-get update
apt-get install -y --no-install-recommends \
    qemu-system-x86 qemu-utils \
    libvirt-daemon-system libvirt-clients dnsmasq-base \
    python3 kmod procps iproute2 \
    git rsync curl wget gpg ca-certificates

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

echo "==> [3/5] Packer (HashiCorp apt repo)"
if ! command -v packer >/dev/null; then
    CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
    # Fall back to bookworm if HashiCorp has no repo for this release yet
    # (packer is a static binary, the bookworm package works on trixie).
    curl -fsI "https://apt.releases.hashicorp.com/dists/$CODENAME/Release" >/dev/null || CODENAME=bookworm
    curl -fsSL https://apt.releases.hashicorp.com/gpg \
        | gpg --dearmor --yes -o /usr/share/keyrings/hashicorp.gpg
    echo "deb [signed-by=/usr/share/keyrings/hashicorp.gpg] https://apt.releases.hashicorp.com $CODENAME main" \
        > /etc/apt/sources.list.d/hashicorp.list
    apt-get update
    apt-get install -y packer
fi
packer version

echo "==> [4/5] libvirt daemon"
if [ -d /run/systemd/system ]; then
    systemctl enable --now libvirtd.service
    systemctl is-active libvirtd.service
else
    echo "WARNING: systemd is not running; start libvirtd yourself (e.g. 'libvirtd -d')"
fi

echo "==> [5/5] groups for $LAB_USER: libvirt, kvm"
usermod -aG libvirt,kvm "$LAB_USER"
id "$LAB_USER"

echo
echo "Host ready. Log out and back in (new groups), then: bash build-all.sh"
