#!/usr/bin/env bash
# Runs inside the Kali VM during the Packer build (as root, with internet via
# Packer's NAT). Minimal for the NETWORK milestone; real tooling comes later
# (e.g. add kali-linux-headless here).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get -y install \
    qemu-guest-agent \
    iputils-ping iproute2 nmap curl netcat-traditional

apt-get clean
echo "[kali] tools installed: $(nmap --version | head -1)"
