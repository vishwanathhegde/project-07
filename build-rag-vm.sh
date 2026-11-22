#!/usr/bin/env bash
# =============================================================================
# build-rag-vm.sh - builds the RAG application layer for the SUASecLab lab,
#                   WITH NO INTERNET ACCESS.
#
# Boots the already-built rag-base.qcow2 directly (no Debian installer, no ISO)
# via Packer's QEMU "disk_image" mode, and provisions on top of it ENTIRELY
# from a local offline bundle (produced once by fetch-offline-bundle.sh):
#   - Docker (docker.io + docker-compose) installed from local .deb packages
#   - Docker images (ollama + open-webui:v0.8.12) loaded from a local tar
#   - the llama3.2:1b model restored from a local tarball
#   - Open WebUI pinned to v0.8.12 - the last release before the first fix
#     (v0.9.0) for 6 real CVEs this lab reproduces (see rag-vm/docs/ATTACKS.md)
#
# NO INTERNET is used or required: no apt mirror, no docker pull, no model
# download. Everything comes from the bundle. This is the project's main
# constraint (see plan/rag-vm-plan-v2.md and rag-vm/docs/OFFLINE.md).
# (The build host must have run setup-build-host.sh once, with internet, to
# install packer + its qemu plugin locally; after that the build is offline.)
#
# Account/knowledge-base seeding is NOT done here - it needs the VM's real
# network address, which only exists after this image is deployed. Run
# rag-vm/seed/seed_tenants.py against the running VM instead (see rag-vm/README.md).
#
# Requirements (build host): Debian 13 x86-64 with KVM, packer (+ qemu plugin,
#                            installed by setup-build-host.sh), qemu-system-x86,
#                            qemu-utils, openssl, ssh-keygen. NO internet.
# Usage:   ./build-rag-vm.sh <rag-base.qcow2> <labadmin-private-key> [bundle-dir]
# Output:  output/rag-vm/rag-vm.qcow2  (+ .sha256, build-info.txt)
#
# Resource budget: this build runs the deployed VM's own 1 vCPU / 4GB RAM target
# (see "RQ4" in plan/rag-vm-plan-v2.md) - not a bigger build-time-only budget -
# so that "it builds and boots here" is the same claim as "it works in the lab".
# =============================================================================
set -euo pipefail

die() { echo "ERROR: $*" >&2; exit 1; }

[[ $# -ge 2 && $# -le 3 ]] || die "Usage: $0 <rag-base.qcow2> <labadmin-private-key> [bundle-dir]"
BASE="$(realpath -e -- "$1")"
KEY="$(realpath -e -- "$2")"
cd "$(dirname "$(realpath "$0")")"
BUNDLE="$(realpath -e -- "${3:-$PWD/offline-bundle}")"

WORK="$PWD/build-work"
OUT="$PWD/output/rag-vm"

# --- 1. Check the build host ---------------------------------------------------
. /etc/os-release
[[ "$ID" == debian && "$VERSION_ID" == 13 && "$(uname -m)" == x86_64 ]] || die "Needs Debian 13 on x86-64."
[[ -r /dev/kvm && -w /dev/kvm ]] || die "KVM not usable. Enable virtualization and run: sudo usermod -aG kvm \$USER"
for tool in packer qemu-system-x86_64 qemu-img openssl ssh-keygen sha256sum; do
    command -v "$tool" >/dev/null || die "Missing tool: $tool"
done
# The qemu plugin must already be installed locally (setup-build-host.sh does
# this once, with internet) so `packer init` needs no network here.
packer plugins installed 2>/dev/null | grep -q qemu || die "Packer qemu plugin not installed. Run setup-build-host.sh once (with internet) first."
[[ ! -e "$OUT" ]] || die "$OUT already exists. Move or delete it first."

# --- 2. Check the inputs -------------------------------------------------------
grep -q "PRIVATE KEY" "$KEY" || die "That is not a PRIVATE key. rag-vm boots an already-installed VM, so Packer must authenticate as labadmin directly - give the private key matching the .pub that was baked into rag-base.qcow2."
ssh-keygen -y -f "$KEY" >/dev/null 2>&1 || die "Not a valid SSH private key: $KEY"

echo "Checking the offline bundle..."
for f in docker-images.tar ollama-model.tar.gz debs.tar.gz SHA256SUMS; do
    [[ -f "$BUNDLE/$f" ]] || die "Offline bundle incomplete: missing $f in $BUNDLE. Run fetch-offline-bundle.sh first (with internet)."
done
( cd "$BUNDLE" && sha256sum -c SHA256SUMS >/dev/null ) || die "Offline bundle failed its checksums ($BUNDLE/SHA256SUMS)."
echo "Offline bundle verified."

echo "Checking rag-base.qcow2 checksum..."
BASE_SHA256="$(sha256sum "$BASE" | cut -d' ' -f1)"
BASE_SUMS="$BASE.sha256"
if [[ -f "$BASE_SUMS" ]]; then
    grep -q "^$BASE_SHA256  $(basename "$BASE")\$" "$BASE_SUMS" || die "rag-base.qcow2 does not match $BASE_SUMS"
    echo "rag-base.qcow2 verified against $(basename "$BASE_SUMS")."
else
    echo "WARNING: no $(basename "$BASE_SUMS") next to the image; compare manually: $BASE_SHA256"
fi

# --- 3. Prepare the work folder (deleted again at the end) ---------------------
rm -rf "$WORK"
mkdir -p "$WORK"
chmod 700 "$WORK"
trap 'rm -rf "$WORK"' EXIT

# --- 4. Docker Compose stack ---------------------------------------------------
# pull_policy: never  -> compose NEVER reaches a registry; images must already
#                        be loaded locally (they are, from the bundle).
# bind mounts         -> model + app data live in /opt/rag, so restoring the
#                        model offline is just extracting a tar into a folder.
cat > "$WORK/docker-compose.yml" <<'EOF'
services:
  ollama:
    image: ollama/ollama:0.6.1
    container_name: ollama
    pull_policy: never
    restart: unless-stopped
    volumes:
      - ./ollama-data:/root/.ollama
    networks:
      - ragnet

  open-webui:
    image: ghcr.io/open-webui/open-webui:v0.8.12
    container_name: open-webui
    pull_policy: never
    restart: unless-stopped
    depends_on:
      - ollama
    env_file:
      - .env
    environment:
      - OLLAMA_BASE_URL=http://ollama:11434
      - WEBUI_AUTH=true
      - ENABLE_SIGNUP=true
      # No internet at runtime (RQ4) - disable analytics/telemetry so nothing
      # tries to phone home once the lab exercise is running.
      - SCARF_NO_ANALYTICS=true
      - DO_NOT_TRACK=true
      - ANONYMIZED_TELEMETRY=false
      - HF_HUB_OFFLINE=1
    ports:
      - "8080:8080"
    volumes:
      - ./open-webui-data:/app/backend/data
    networks:
      - ragnet

networks:
  ragnet: {}
EOF

# --- 5. Setup steps that run inside the VM as root (OFFLINE) --------------------
cat > "$WORK/provision.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Everything here is offline: local .debs, local image tar, local model tar.
# No apt-get update, no docker pull, no model download - not once.

# The bundle's files are uploaded individually into /tmp by Packer (see the
# file provisioners below) - no subdirectory, to avoid directory-upload quirks.
mkdir -p /opt/rag/ollama-data /opt/rag/open-webui-data

echo "== install docker from local .debs (no apt network) =="
mkdir -p /tmp/debs
tar xzf /tmp/debs.tar.gz -C /tmp/debs
# Install the whole dependency closure in one go so dpkg resolves ordering.
dpkg -i /tmp/debs/*.deb
systemctl enable --now docker

echo "== load the Docker images from the local tar (no registry) =="
docker load -i /tmp/docker-images.tar

echo "== restore the llama3.2:1b model from the local tarball =="
tar xzf /tmp/ollama-model.tar.gz -C /opt/rag/ollama-data

echo "== compose + per-VM secret =="
mv /tmp/docker-compose.yml /opt/rag/docker-compose.yml
umask 077
printf 'WEBUI_SECRET_KEY=%s\n' "$(openssl rand -hex 24)" > /opt/rag/.env
chmod 600 /opt/rag/.env

cd /opt/rag
# --pull never is belt-and-braces on top of pull_policy: never in the compose.
docker-compose up -d --pull never

echo "== wait for ollama, confirm the model is already present (NOT pulled) =="
for i in $(seq 1 60); do
    docker exec ollama ollama list 2>/dev/null | grep -q 'llama3.2:1b' && break
    sleep 2
done
docker exec ollama ollama list 2>/dev/null | grep -q 'llama3.2:1b' || { echo "Model not present offline - bundle restore failed" >&2; exit 1; }

echo "== smoke test: the model loads and answers, under the 1 vCPU / 4GB budget =="
SMOKE="$(docker exec ollama ollama run llama3.2:1b 'Reply with exactly one word: OK' 2>&1)"
echo "Smoke test response: $SMOKE"
echo "$SMOKE" | grep -qi 'ok' || { echo "Model smoke test did not return the expected reply" >&2; exit 1; }

echo "== wait for Open WebUI health (wget - already in the base image, no curl) =="
for i in $(seq 1 60); do
    wget -q -O /dev/null http://localhost:8080/health 2>/dev/null && break
    sleep 2
done
wget -q -O /dev/null http://localhost:8080/health 2>/dev/null || { echo "Open WebUI never became healthy" >&2; exit 1; }

echo "== record what got installed =="
docker images --format '{{.Repository}}:{{.Tag}} {{.Digest}}' > /tmp/image-versions.txt
docker exec ollama ollama list > /tmp/ollama-models.txt

echo "== clean up the bundle inside the image (keep the qcow2 small) =="
rm -rf /tmp/debs /tmp/debs.tar.gz /tmp/docker-images.tar /tmp/ollama-model.tar.gz

# Every copy of this image gets its own machine-id and SSH host keys at first
# boot - same as rag-base, this is still "one image, many VM instances".
truncate -s 0 /etc/machine-id
rm -f /etc/ssh/ssh_host_*
mkdir -p /etc/systemd/system/ssh.service.d
cat > /etc/systemd/system/ssh.service.d/10-host-keys.conf <<'CONF'
[Service]
ExecStartPre=
ExecStartPre=/usr/bin/ssh-keygen -A
ExecStartPre=/usr/sbin/sshd -t
CONF

apt-get clean
EOF

# --- 6. Packer recipe ------------------------------------------------------------
cat > "$WORK/rag.pkr.hcl" <<'EOF'
packer {
  required_plugins {
    qemu = {
      source  = "github.com/hashicorp/qemu"
      version = ">= 1.1.0, < 2.0.0"
    }
  }
}

variable "base_image"      { type = string }
variable "base_checksum"   { type = string }
variable "output_dir"      { type = string }
variable "ssh_private_key" { type = string }
variable "bundle_dir"      { type = string }

source "qemu" "rag" {
  iso_url          = var.base_image
  iso_checksum     = var.base_checksum
  disk_image       = true   # boot the existing qcow2 instead of installing
  use_backing_file = false  # copy it - rag-vm.qcow2 is self-contained
  output_directory = var.output_dir
  vm_name          = "rag-vm.qcow2"
  format           = "qcow2"
  disk_size        = "30G"  # matches rag-base's existing partition size (26G free)
  disk_interface   = "virtio"
  disk_compression = true
  net_device       = "virtio-net"
  accelerator      = "kvm"
  headless         = true

  # Matches the deployed VM's own 1 vCPU / 4GB RAM budget (RQ4).
  cpus   = 1
  memory = 4096

  boot_wait = "10s"

  communicator         = "ssh"
  ssh_username         = "labadmin"
  ssh_private_key_file = var.ssh_private_key
  ssh_timeout          = "45m"
  shutdown_command     = "sudo shutdown -P now"
}

build {
  sources = ["source.qemu.rag"]

  # Push the offline bundle into the VM, one file at a time into /tmp (no
  # network fetch inside, and no directory-upload quirks).
  provisioner "file" {
    source      = "${var.bundle_dir}/docker-images.tar"
    destination = "/tmp/docker-images.tar"
  }

  provisioner "file" {
    source      = "${var.bundle_dir}/ollama-model.tar.gz"
    destination = "/tmp/ollama-model.tar.gz"
  }

  provisioner "file" {
    source      = "${var.bundle_dir}/debs.tar.gz"
    destination = "/tmp/debs.tar.gz"
  }

  provisioner "file" {
    source      = "${path.root}/docker-compose.yml"
    destination = "/tmp/docker-compose.yml"
  }

  provisioner "shell" {
    script          = "${path.root}/provision.sh"
    execute_command = "sudo env {{ .Vars }} bash '{{ .Path }}'"
  }

  provisioner "file" {
    direction   = "download"
    source      = "/tmp/image-versions.txt"
    destination = "${path.root}/image-versions.txt"
  }

  provisioner "file" {
    direction   = "download"
    source      = "/tmp/ollama-models.txt"
    destination = "${path.root}/ollama-models.txt"
  }

  provisioner "shell" {
    inline          = ["rm -f /tmp/image-versions.txt /tmp/ollama-models.txt"]
    execute_command = "sudo env {{ .Vars }} bash '{{ .Path }}'"
  }
}
EOF

# --- 7. Build (CHECKPOINT_DISABLE stops packer's own telemetry call) ----------
export CHECKPOINT_DISABLE=1
packer init "$WORK/rag.pkr.hcl"
packer build \
    -var "base_image=$BASE" \
    -var "base_checksum=sha256:$BASE_SHA256" \
    -var "output_dir=$OUT" \
    -var "ssh_private_key=$KEY" \
    -var "bundle_dir=$BUNDLE" \
    "$WORK/rag.pkr.hcl" 2>&1 | tee "$PWD/build-rag-vm.log"

# --- 8. Check and record the result -------------------------------------------------
qemu-img check "$OUT/rag-vm.qcow2"
mv "$WORK/image-versions.txt" "$OUT/"
mv "$WORK/ollama-models.txt" "$OUT/"
cp "$PWD/build-rag-vm.log" "$OUT/build.log"
(cd "$OUT" && sha256sum rag-vm.qcow2 > rag-vm.qcow2.sha256)
cat > "$OUT/build-info.txt" <<EOF
built:            $(date -u +%Y-%m-%dT%H:%M:%SZ)
base_image:       $(basename "$BASE")
base_sha256:      $BASE_SHA256
bundle_dir:       $BUNDLE
script_sha256:    $(sha256sum "$(realpath "$0")" | cut -d' ' -f1)
packer:           $(packer version | head -1)
packer_plugins:   $(packer plugins installed | tr '\n' ' ')
qemu:             $(qemu-system-x86_64 --version | head -1)
resource_budget:  1 vCPU, 4096MB RAM (build-time and deployed - same number, see RQ4)
offline:          built with NO internet - all artifacts from the local bundle
open_webui:       ghcr.io/open-webui/open-webui:v0.8.12 (intentionally vulnerable - see rag-vm/docs/ATTACKS.md)
EOF
chmod 755 output "$OUT"
chmod 644 "$OUT"/*

echo
echo "Done: $OUT/rag-vm.qcow2"
echo "Admin login: ssh labadmin@<vm-ip> with the key matching $(basename "$KEY")"
echo "Next: seed accounts/knowledge bases - see rag-vm/README.md"
