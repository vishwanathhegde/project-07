#!/usr/bin/env bash
# Build the whole NETWORK milestone, in order:
#   1. isolated libvirt network
#   2. target VM image  (bare Debian 13)
#   3. attacker VM image (Kali)
# Then run: ./network/test-connectivity.sh
set -euo pipefail
cd "$(dirname "$0")"

# ---- preflight: only Debian 13 + qemu-kvm + libvirt + packer are assumed
for cmd in packer virsh qemu-system-x86_64 qemu-img; do
    command -v "$cmd" >/dev/null || { echo "ERROR: '$cmd' not found"; exit 1; }
done
[ -w /dev/kvm ] || { echo "ERROR: /dev/kvm missing or not writable (KVM off, or user not in group 'kvm')"; exit 1; }
virsh -c qemu:///system uri >/dev/null 2>&1 \
    || { echo "ERROR: cannot reach qemu:///system (add your user to group 'libvirt', then log in again)"; exit 1; }

echo "==> [1/3] isolated network"
bash network/setup-network.sh

# -force: rebuild even if output/<vm>/ already exists from an earlier build.
echo "==> [2/3] target VM (Debian 13, 1 vCPU / 4 GB)"
packer init  target/rag.pkr.hcl
packer build -force target/rag.pkr.hcl

echo "==> [3/3] attacker VM (Kali)"
packer init  attacker/kali.pkr.hcl
packer build -force attacker/kali.pkr.hcl

echo
echo "Done. Images:"
ls -lh output/target/target.qcow2 output/kali/kali.qcow2
echo "Next: ./network/test-connectivity.sh"
