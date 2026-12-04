#!/usr/bin/env bash
# Runs inside the Kali VM during the Packer build (as root, with internet via
# Packer's NAT). Installs the attacker tooling.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

APT_OPTS=(-y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)

apt-get update
apt-get "${APT_OPTS[@]}" full-upgrade

# kali-linux-headless = the standard Kali tool set without a desktop.
# Add kali-desktop-xfce here if you want a GUI.
apt-get "${APT_OPTS[@]}" install \
    kali-linux-headless \
    qemu-guest-agent \
    iputils-ping iproute2 nmap curl netcat-traditional tcpdump

# Keep the image small.
apt-get -y autoremove --purge
apt-get clean

echo "[kali] tools installed: $(nmap --version | head -1)"
