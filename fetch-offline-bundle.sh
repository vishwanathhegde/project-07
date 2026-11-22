#!/usr/bin/env bash
# =============================================================================
# fetch-offline-bundle.sh - downloads every artifact the RAG VM needs, so that
# build-rag-vm.sh can then run with NO INTERNET at all.
#
# This is the ONLY script in the project that uses the internet. Run it once,
# on any Debian 13 machine that has network access and KVM. It produces a
# self-contained offline-bundle/ directory that you then carry (USB, scp, etc.)
# to the air-gapped build host, where build-rag-vm.sh consumes it offline.
#
# What it bundles (all pinned + checksummed):
#   - docker-images.tar   : ollama/ollama + open-webui:v0.8.12, via `docker save`
#   - ollama-model.tar.gz : the llama3.2:1b model blobs
#   - debs.tar.gz         : docker.io + docker-compose + every dependency .deb,
#                           gathered INSIDE a booted rag-base VM so the set
#                           exactly matches that OS (no "works on my host" drift)
#   - SHA256SUMS, manifest.txt
#
# It does this inside a throw-away overlay of rag-base.qcow2 (so nothing is
# installed on your host), then powers it off and deletes the overlay.
#
# Requirements: Debian 13 x86-64 with KVM, qemu-system-x86, qemu-utils,
#               ssh-client, INTERNET ACCESS.
# Usage:   ./fetch-offline-bundle.sh <rag-base.qcow2> <labadmin-private-key> [bundle-dir]
# Output:  offline-bundle/  (default, next to this script)
# =============================================================================
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

[[ $# -ge 2 && $# -le 3 ]] || die "Usage: $0 <rag-base.qcow2> <labadmin-private-key> [bundle-dir]"
BASE="$(realpath -e -- "$1")"
KEY="$(realpath -e -- "$2")"
cd "$(dirname "$(realpath "$0")")"
BUNDLE="${3:-$PWD/offline-bundle}"

# Pinned versions - must match the compose stack in build-rag-vm.sh exactly.
OLLAMA_IMAGE="ollama/ollama:0.6.1"
OPENWEBUI_IMAGE="ghcr.io/open-webui/open-webui:v0.8.12"
MODEL="llama3.2:1b"

SSH_PORT=2240
SSH_OPTS="-p $SSH_PORT -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i $KEY"
SSH="ssh $SSH_OPTS labadmin@127.0.0.1"
SCP_OPTS="-P $SSH_PORT -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i $KEY"

# --- 1. Check host + inputs ----------------------------------------------------
. /etc/os-release
[[ "$ID" == debian && "$VERSION_ID" == 13 && "$(uname -m)" == x86_64 ]] || die "Needs Debian 13 on x86-64."
[[ -r /dev/kvm && -w /dev/kvm ]] || die "KVM not usable. Enable virtualization and run: sudo usermod -aG kvm \$USER"
for tool in qemu-system-x86_64 qemu-img ssh scp sha256sum; do
    command -v "$tool" >/dev/null || die "Missing tool: $tool"
done
grep -q "PRIVATE KEY" "$KEY" || die "Give the labadmin PRIVATE key (its public half is baked into rag-base)."
[[ ! -e "$BUNDLE" ]] || die "$BUNDLE already exists. Move or delete it first."

# --- 2. Boot a throw-away overlay of rag-base, WITH internet --------------------
OVERLAY="$(mktemp -u /tmp/fetch-overlay.XXXXXX.qcow2)"
PIDFILE="$(mktemp -u /tmp/fetch-overlay.XXXXXX.pid)"
cleanup() {
    [[ -f "$PIDFILE" ]] && kill "$(cat "$PIDFILE")" 2>/dev/null || true
    rm -f "$OVERLAY" "$PIDFILE"
}
trap cleanup EXIT

echo "Booting a throw-away rag-base overlay (with internet) to gather artifacts..."
qemu-img create -f qcow2 -F qcow2 -b "$BASE" "$OVERLAY" >/dev/null
qemu-system-x86_64 \
    -enable-kvm -m 4096 -smp 2 \
    -drive file="$OVERLAY",if=virtio \
    -netdev user,id=net0,hostfwd=tcp::$SSH_PORT-:22 \
    -device virtio-net,netdev=net0 \
    -display none -pidfile "$PIDFILE" -daemonize

echo "Waiting for SSH..."
for i in $(seq 1 60); do
    $SSH -o ConnectTimeout=3 -o BatchMode=yes true 2>/dev/null && break
    sleep 2
done
$SSH -o ConnectTimeout=3 -o BatchMode=yes true 2>/dev/null || die "VM never came up on SSH."

# --- 3. Gather everything inside the VM ----------------------------------------
# Written as one remote script so it's one clean SSH session.
$SSH 'sudo bash -s' <<REMOTE
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

echo "== apt: download docker.io + docker-compose + full dependency closure =="
apt-get update -qq
# --download-only caches every .deb NOT already installed (i.e. the exact
# closure this OS needs) into /var/cache/apt/archives, without configuring them.
apt-get install -y --download-only docker.io docker-compose
mkdir -p /tmp/bundle/debs
cp /var/cache/apt/archives/*.deb /tmp/bundle/debs/

echo "== install docker (needed here only to pull + save the images) =="
apt-get install -y docker.io docker-compose
systemctl start docker

echo "== pull + save the Docker images =="
docker pull $OLLAMA_IMAGE
docker pull $OPENWEBUI_IMAGE
docker save -o /tmp/bundle/docker-images.tar $OLLAMA_IMAGE $OPENWEBUI_IMAGE

echo "== pull the model into a temporary ollama, then tar its data dir =="
mkdir -p /tmp/ollama-data
docker run -d --name ollama-fetch -v /tmp/ollama-data:/root/.ollama $OLLAMA_IMAGE
for i in \$(seq 1 60); do docker exec ollama-fetch ollama list >/dev/null 2>&1 && break; sleep 2; done
docker exec ollama-fetch ollama pull $MODEL
docker stop ollama-fetch >/dev/null
docker rm ollama-fetch >/dev/null
tar czf /tmp/bundle/ollama-model.tar.gz -C /tmp/ollama-data .

echo "== tar the debs + write checksums + manifest =="
tar czf /tmp/bundle/debs.tar.gz -C /tmp/bundle/debs .
rm -rf /tmp/bundle/debs
cat > /tmp/bundle/manifest.txt <<MANIFEST
ollama_image:     $OLLAMA_IMAGE
openwebui_image:  $OPENWEBUI_IMAGE
model:            $MODEL
gathered:         \$(date -u +%Y-%m-%dT%H:%M:%SZ)
gathered_on:      rag-base overlay (Debian 13), matches build-time OS exactly
MANIFEST
( cd /tmp/bundle && sha256sum docker-images.tar ollama-model.tar.gz debs.tar.gz > SHA256SUMS )
chmod -R a+r /tmp/bundle
echo "== gathered artifacts =="
ls -la /tmp/bundle
REMOTE

# --- 4. Copy the bundle out ----------------------------------------------------
echo "Copying the bundle out to $BUNDLE ..."
mkdir -p "$BUNDLE"
scp $SCP_OPTS labadmin@127.0.0.1:'/tmp/bundle/*' "$BUNDLE/"

# --- 5. Verify checksums on the host side --------------------------------------
echo "Verifying checksums..."
( cd "$BUNDLE" && sha256sum -c SHA256SUMS )

# --- 6. Power off + clean up (trap also covers failures) -----------------------
$SSH 'sudo shutdown -P now' >/dev/null 2>&1 || true
for i in $(seq 1 20); do kill -0 "$(cat "$PIDFILE")" 2>/dev/null || break; sleep 1; done

echo
echo "Done. Offline bundle ready: $BUNDLE"
echo "  $(cd "$BUNDLE" && du -sh . | cut -f1) total"
echo "Next (no internet needed): ./build-rag-vm.sh $1 $2 $BUNDLE"
