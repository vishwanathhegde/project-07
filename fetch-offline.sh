#!/usr/bin/env bash
# Downloads the host tools and ISOs. Run it ONCE, on any online Debian 13
# (amd64) machine:
#
#   sudo bash fetch-offline.sh
#
# It downloads them into offline/ folders, each next to what uses it. Copy
# the whole repo (with those folders) to any Debian 13 machine; there
# setup-host.sh and the Kali build run with NO internet at all.
#
# The other step that uses the internet is the target build (inside
# build-all.sh): target/scripts/01-install-docker.sh downloads the RAG
# artifacts (Docker, Ollama, images, models, wheels) straight into the
# target image. They are not part of this bundle.
#
#   offline/debs/            host packages + all dependencies (for setup-host.sh)
#   offline/bin/packer       Packer binary
#   offline/packer-plugins/  Packer QEMU plugin
#   target/offline/iso/      Debian 13 netinst ISO (has SSH, ping, sudo)
#   virtual-machines/offline/iso/  Kali installer ISO (packages come from the mirror at build time)
#   */SHA256SUMS             checksums of every downloaded file
#
# Safe to re-run: files already present with the right checksum are kept.
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$PWD"

[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0"; exit 1; }
OWNER="${SUDO_USER:-${LAB_USER:-root}}"

PACKER_VERSION="1.16.3"

# Host packages installed by setup-host.sh. Their whole dependency tree
# is downloaded, so the lab machine needs only a Debian 13 base system.
# systemd, systemd-sysv and dbus are for very minimal systems that lack them.
# openssh-client: ssh/scp into the VMs; virt-viewer: open a VM's screen.
HOST_PKGS="qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-clients
           dnsmasq-base python3 python3-venv git python3-websockify kmod procps iproute2 rsync sudo
           openssh-client virt-viewer m4 nodejs
           systemd systemd-sysv dbus"

# Packages the VMs install from their own ISO. Checked here, so a missing one
# fails now (online) instead of later during an offline build.
TARGET_PKGS="openssh-server sudo iputils-ping"
# Kali's packages come from its mirror at build time (build-time internet), not
# from the ISO, so they are not verified on the ISO here.

# folder | file name | urls (tried in order) | sha256 (pinned)
ISOS=(
  "target/offline/iso|debian-13.8.0-amd64-netinst.iso|https://cdimage.debian.org/cdimage/archive/13.8.0/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/debian-13.8.0-amd64-netinst.iso|3770c7a54890f7574a68a8b402e553806a81d6bccfb379554caad3a9a857931e"
  "virtual-machines/offline/iso|kali-linux-2025.2-installer-amd64.iso|https://old.kali.org/kali-images/kali-2025.2/kali-linux-2025.2-installer-amd64.iso https://cdimage.kali.org/kali-2025.2/kali-linux-2025.2-installer-amd64.iso|5723d46414b45575aa8e199740bbfde49e5b2501715ea999f0573e94d61e39d3"
)

echo "==> [0/5] tools needed for fetching (this machine is online)"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends curl ca-certificates apt-utils python3 python3-pip

# Bundle the portal for the Debian 13 guest and the instructor's offline venv.
python3 -m pip download --only-binary=:all: --platform manylinux2014_x86_64 \
    --implementation cp --python-version 313 --abi cp313 \
    -d "$ROOT/target/offline/portal" -r "$ROOT/target/portal/requirements.txt"

echo "==> [1/5] ISOs"
for entry in "${ISOS[@]}"; do
    IFS='|' read -r dir name urls sum <<< "$entry"
    mkdir -p "$ROOT/$dir"
    file="$ROOT/$dir/$name"
    if [ -f "$file" ] && echo "$sum  $file" | sha256sum -c --status -; then
        echo "  $name already present"; continue
    fi
    for url in $urls; do
        echo "  downloading $url"
        curl -fL --retry 3 -o "$file.part" "$url" && break
    done
    echo "$sum  $file.part" | sha256sum -c --status - \
        || { echo "ERROR: checksum mismatch for $name"; exit 1; }
    mv "$file.part" "$file"
    echo "  $name OK (sha256 verified)"
done

echo "==> [2/5] VM packages present on their ISOs"
check_iso() {       # $1 = iso, rest = packages that must be in its pool/
    local iso=$1 mnt missing=""; shift
    mnt=$(mktemp -d)
    mount -o loop,ro "$iso" "$mnt"
    for p in "$@"; do
        find "$mnt/pool" -name "${p}_*.deb" | grep -q . || missing="$missing $p"
    done
    umount "$mnt"; rmdir "$mnt"
    [ -z "$missing" ] || { echo "ERROR: $(basename "$iso") lacks:$missing"; exit 1; }
    echo "  $(basename "$iso"): all of [$*] present"
}
check_iso "$ROOT/target/offline/iso/debian-13.8.0-amd64-netinst.iso" $TARGET_PKGS

echo "==> [3/5] host packages + all dependencies (Debian 13 repo)"
# Resolved against an EMPTY system, so nothing is assumed to be installed.
DEBS="$ROOT/offline/debs"
mkdir -p "$DEBS/partial"
TMP=$(mktemp -d)
mkdir -p "$TMP/lists/partial" "$TMP/cache"
touch "$TMP/status"
echo "deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] http://deb.debian.org/debian trixie main" > "$TMP/sources.list"
# Docker Engine + compose plugin from download.docker.com, bundled so the host
# installs them OFFLINE via setup-host.sh (no Docker install or pull at runtime).
curl -fsSL https://download.docker.com/linux/debian/gpg -o "$TMP/docker.asc"
echo "deb [arch=amd64 signed-by=$TMP/docker.asc] https://download.docker.com/linux/debian trixie stable" >> "$TMP/sources.list"
APT=(-o Dir::State="$TMP" -o Dir::State::status="$TMP/status"
     -o Dir::State::Lists="$TMP/lists" -o Dir::Cache="$TMP/cache"
     -o Dir::Cache::archives="$DEBS"
     -o Dir::Etc::sourcelist="$TMP/sources.list" -o Dir::Etc::sourceparts=-
     -o Dir::Etc::preferencesparts=- -o APT::Architecture=amd64
     -o APT::Architectures=amd64 -o Debug::NoLocking=1)
apt-get "${APT[@]}" update -q
apt-get "${APT[@]}" install -y -q --download-only --no-install-recommends \
    $HOST_PKGS docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null
rm -rf "$DEBS/partial" "$DEBS/lock" "$TMP"
( cd "$DEBS" && apt-ftparchive packages . > Packages )
echo "  $(ls "$DEBS"/*.deb | wc -l) .deb files in offline/debs/"

echo "==> [4/5] Packer $PACKER_VERSION"
BIN="$ROOT/offline/bin"
mkdir -p "$BIN"
if [ ! -x "$BIN/packer" ] || ! "$BIN/packer" version | grep -q "v$PACKER_VERSION"; then
    base="https://releases.hashicorp.com/packer/$PACKER_VERSION"
    zip="packer_${PACKER_VERSION}_linux_amd64.zip"
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/$zip" "$base/$zip"
    curl -fsSL -o "$tmp/SUMS" "$base/packer_${PACKER_VERSION}_SHA256SUMS"
    ( cd "$tmp" && grep " $zip\$" SUMS | sha256sum -c --status - ) \
        || { echo "ERROR: Packer checksum mismatch"; exit 1; }
    python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extract("packer", sys.argv[2])' "$tmp/$zip" "$BIN"
    chmod 0755 "$BIN/packer"
    rm -rf "$tmp"
fi
"$BIN/packer" version

echo "==> [5/5] Packer QEMU plugin"
export PACKER_PLUGIN_PATH="$ROOT/offline/packer-plugins" PACKER_CHECKPOINT_DISABLE=1
mkdir -p "$PACKER_PLUGIN_PATH"
"$BIN/packer" init target/rag.pkr.hcl
"$BIN/packer" init virtual-machines/kali.pkr.hcl

for d in . target virtual-machines; do
    ( cd "$ROOT/$d/offline" && find . -type f ! -name SHA256SUMS -print0 | sort -z \
        | xargs -0 sha256sum > SHA256SUMS )
    chown -R "$OWNER": "$ROOT/$d/offline"
done
echo
du -sh "$ROOT"/{offline,target/offline,virtual-machines/offline}
echo "Bundle ready. Copy the whole repo (with the offline/ folders) to the lab machine, then:"
echo "  sudo bash setup-host.sh && bash build-all.sh   (the target build needs internet)"
