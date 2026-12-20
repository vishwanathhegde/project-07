#!/usr/bin/env bash
# Build and test the lab, in order:
#   1. isolated libvirt network
#   2. target VM image   (Debian 13 + RAG stack) -> target/output/target.qcow2
#   3. attacker VM image (Kali)                  -> attacker/output/kali.qcow2
#   4. connectivity test (Kali pings target on the isolated network)
# The host tools, ISOs and Kali build come from the offline/ folders filled
# once by fetch-offline.sh. EXCEPTION: step 2 needs internet on this host,
# because target/scripts/01-install-docker.sh downloads the RAG artifacts
# (images, models, wheels) into the target image. The finished VMs never
# need internet.
set -euo pipefail
cd "$(dirname "$0")"

# Packer: use the plugin from the bundle, never phone home.
export PACKER_PLUGIN_PATH="$PWD/offline/packer-plugins"
export PACKER_CHECKPOINT_DISABLE=1

# ---- preflight
for cmd in packer virsh qemu-system-x86_64 qemu-img; do
    command -v "$cmd" >/dev/null || { echo "ERROR: '$cmd' not found - run: sudo bash setup-host.sh"; exit 1; }
done
[ -w /dev/kvm ] || { echo "ERROR: /dev/kvm missing or not writable (KVM off, or user not in group 'kvm')"; exit 1; }
virsh -c qemu:///system uri >/dev/null 2>&1 \
    || { echo "ERROR: cannot reach qemu:///system (add your user to group 'libvirt', then log in again)"; exit 1; }
for f in target/offline/iso/debian-13.8.0-amd64-netinst.iso \
         attacker/offline/iso/kali-linux-2026.3-installer-amd64.iso; do
    [ -f "$f" ] || { echo "ERROR: $f missing - run 'sudo bash fetch-offline.sh' once on an online machine"; exit 1; }
done
[ -d "$PACKER_PLUGIN_PATH/github.com/hashicorp/qemu" ] \
    || { echo "ERROR: Packer QEMU plugin missing in offline/packer-plugins - run fetch-offline.sh"; exit 1; }

compgen -G 'target/offline/portal/*.whl' >/dev/null || {
    echo "Missing portal wheels. Run sudo bash fetch-offline.sh"; exit 1;
}

# ---- credentials: only in lab.env (git-ignored, never committed)
[ -f lab.env ] || { echo "ERROR: lab.env missing - run: cp lab.env.example lab.env  and set the passwords"; exit 1; }
set -a; . ./lab.env; set +a
for v in KALI_USER KALI_PASSWORD TARGET_USER TARGET_PASSWORD; do
    [ -n "${!v:-}" ] && [ "${!v}" != "change-me" ] \
        || { echo "ERROR: set $v in lab.env (it is empty or still 'change-me')"; exit 1; }
done

# ---- internet for the target's RAG downloads (fail now, not mid-build)
for url in https://deb.debian.org https://download.docker.com https://github.com \
           https://ghcr.io/v2/ https://registry-1.docker.io/v2/ https://registry.ollama.ai \
           https://pypi.org/simple/; do
    curl -sS -o /dev/null --max-time 15 "$url" \
        || { echo "ERROR: cannot reach $url - the target build needs internet (see target/rag.pkr.hcl)"; exit 1; }
done

echo "==> [1/4] isolated network"
bash network/setup-network.sh

bash target/scripts/04-prepare-evaluation.sh preflight

# -force: rebuild even if <vm>/output/ already exists from an earlier build.
echo "==> [2/4] target VM (Debian 13 + RAG stack, 1 vCPU / 4 GB; downloads ~3.5 GB)"
PKR_VAR_username="$TARGET_USER" PKR_VAR_password="$TARGET_PASSWORD" \
    packer build -force target/rag.pkr.hcl

echo "==> [3/4] attacker VM (Kali)"
PKR_VAR_username="$KALI_USER" PKR_VAR_password="$KALI_PASSWORD" \
    packer build -force attacker/kali.pkr.hcl

echo "==> [4/4] connectivity test"
ls -lh target/output/target.qcow2 attacker/output/kali.qcow2
bash target/scripts/04-prepare-evaluation.sh provision
