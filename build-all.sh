#!/usr/bin/env bash
# Build and test the lab, in order:
#   1. isolated libvirt network
#   2. target VM image   (Debian 13 + RAG stack) -> target/output/target.qcow2
#   3. Kali VM image     (from virtual-machines/, built offline)
#   4. connectivity test (Kali pings target on the isolated network)
#   5. WorkAdventure     (serves the G07 room; walk to a desk to open the Kali VM)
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
         virtual-machines/offline/iso/kali-linux-2025.2-installer-amd64.iso; do
    [ -f "$f" ] || { echo "ERROR: $f missing - run 'sudo bash fetch-offline.sh' once on an online machine"; exit 1; }
done
[ -d "$PACKER_PLUGIN_PATH/github.com/hashicorp/qemu" ] \
    || { echo "ERROR: Packer QEMU plugin missing in offline/packer-plugins - run fetch-offline.sh"; exit 1; }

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
           https://pypi.org/simple/ http://http.kali.org/kali/; do
    curl -sS -o /dev/null --max-time 15 "$url" \
        || { echo "ERROR: cannot reach $url - the target + Kali builds need internet (see LAB-PLAN.md)"; exit 1; }
done

# Heavy qcow2 outputs honor $LAB_OUT if set (any output dir outside the repo); else repo-local.
TARGET_OUT="${LAB_OUT:+$LAB_OUT/target-output}"; TARGET_OUT="${TARGET_OUT:-$PWD/target/output}"
KALI_OUT="${LAB_OUT:+$LAB_OUT/build-kali}"; KALI_OUT="${KALI_OUT:-$PWD/virtual-machines/build-kali}"

echo "==> [1/5] isolated network"
bash network/setup-network.sh

# -force: rebuild even if <vm>/output/ already exists from an earlier build.
echo "==> [2/5] target VM (Debian 13 + RAG stack, 1 vCPU / 4 GB)"
if [ "${REBUILD:-0}" != 1 ] && [ -f "$TARGET_OUT/target.qcow2" ]; then
    echo "  reusing existing target.qcow2 (set REBUILD=1 to rebuild; ~15 min)"
else
    PKR_VAR_username="$TARGET_USER" PKR_VAR_password="$TARGET_PASSWORD" \
        PKR_VAR_output_directory="$TARGET_OUT" \
        packer build -force target/rag.pkr.hcl
fi

echo "==> [3/5] Kali VM (virtual-machines/, build-time internet; offline after)"
if [ "${REBUILD:-0}" != 1 ] && [ -f "$KALI_OUT/kali_base.qcow2" ]; then
    echo "  reusing existing kali_base.qcow2 (set REBUILD=1 to rebuild)"
else
    # Embed the SUASecLab CA cert (generated if absent, git-ignored).
    ( cd virtual-machines/files/ca && [ -f suasploitable_ca.crt ] || bash ca.sh )
    # Build from the LOCAL Kali ISO; mirror + extra tools download at build time.
    # Password from lab.env; the Kali user is "laboratory" (fixed by the scripts).
    ( cd virtual-machines \
        && PKR_VAR_iso_url="$PWD/offline/iso/kali-linux-2025.2-installer-amd64.iso" \
           PKR_VAR_ssh_password="$KALI_PASSWORD" \
           PKR_VAR_output_directory="$KALI_OUT" \
           packer build -force kali.pkr.hcl )
fi

echo "==> [4/5] connectivity test (leaves the lab running)"
ls -lh "$TARGET_OUT/target.qcow2" "$KALI_OUT/kali_base.qcow2"
# KEEP=1: after the test passes, leave Kali + target UP on the isolated network
# so you can use them straight away. Run with TEARDOWN=1 to power them off after.
export TARGET_IMG="$TARGET_OUT/target.qcow2" KALI_IMG="$KALI_OUT/kali_base.qcow2"
if [ "${TEARDOWN:-0}" = "1" ]; then
    bash network/test-connectivity.sh
else
    KEEP=1 bash network/test-connectivity.sh
    echo
    echo "============================================================"
    echo "  Lab is UP on suaseclab-isolated. Both VMs are running."
    echo "    open Kali's screen : virt-viewer -c qemu:///system suas-test-kali"
    echo "    Kali console (text): virsh -c qemu:///system console suas-test-kali"
    echo "    power the lab off  : virsh -c qemu:///system destroy suas-test-kali; virsh -c qemu:///system destroy suas-test-target"
    echo "============================================================"
fi

# WorkAdventure only makes sense while the lab is up (skip it when tearing down).
if [ "${TEARDOWN:-0}" != "1" ]; then
    echo "==> [5/5] WorkAdventure (G07 room + desk viewer onto Kali)"
    # Desk script (room/script.js) from the m4 template; the room art is
    # pre-generated and committed (build_map.py needs the Consolas font, Windows).
    ( cd workadventure/maps/g07 && [ -f room/script.js ] || python3 build_script.py )
    # Desk 'Use desk' viewer: noVNC onto the running Kali VM (needs repos/noVNC + python3-websockify).
    if [ -f repos/noVNC/vnc.html ]; then
        viewer_log="$HOME/.local/share/g07/viewer.log"; mkdir -p "$(dirname "$viewer_log")"
        pgrep -f "g07/viewer.py" >/dev/null \
            || setsid python3 workadventure/maps/g07/viewer.py >"$viewer_log" 2>&1 </dev/null &
        echo "  desk viewer: http://127.0.0.1:6087  (logs: $viewer_log)"
    else
        echo "  WARNING: repos/noVNC not vendored - the desk 'Use desk' viewer won't load. Add repos/noVNC (subtree)."
    fi
    # Start WorkAdventure (Docker) serving the G07 room, minimal stack (anonymous:
    # OIDC login + Synapse chat off) so it fits alongside both VMs on ~8 GB WSL.
    # Set FULL=1 to run the full stack (OIDC + chat) if you have the memory.
    FULL="${FULL:-0}" bash workadventure/maps/g07/local.sh up
    echo
    echo "============================================================"
    echo "  Enter the lab through WorkAdventure, walk to a desk, press SPACE for Kali:"
    echo "    http://play.workadventure.localhost/_/global/maps.workadventure.localhost/g07/map.tmj"
    echo "============================================================"
fi
