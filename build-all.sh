#!/usr/bin/env bash
# bash build-all.sh        Build missing components once, then run in this terminal.
# bash build-all.sh build  Prepare images and dependencies only (internet allowed).
# bash build-all.sh run    Cached lab only. Never pull, install or rebuild.
# bash build-all.sh room   Cached WorkAdventure only, without KVM or a desk VM.
# bash build-all.sh evaluation  Provision a separate instructor session from clean images.
# REBUILD_TARGET=1 bash build-all.sh build  Refresh the target and reuse cached Kali.
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-auto}
case "$mode" in
    auto|build|run|room|evaluation) ;;
    *) echo "Usage: bash build-all.sh [build|run|room|evaluation]" >&2; exit 2 ;;
esac
g07=workadventure/maps/g07
play=http://play.workadventure.localhost
maps=http://maps.workadventure.localhost/g07
url="$play/_/global/maps.workadventure.localhost/g07/map.tmj"
die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "Missing $1. Check setup-host.sh."; }

# Prepare the host when needed. Only auto and build may install; run, room and
# evaluation promise not to. setup-host.sh works offline from the local bundle.
lab_user=$(id -un)
has_group() { [[ " $1 " == *" $2 "* ]]; }   # has_group "<group list>" <group>
host_gap() {
    local cmd
    for cmd in virsh qemu-system-x86_64 qemu-img python3 docker; do
        command -v "$cmd" >/dev/null || { echo "$cmd is not installed"; return; }
    done
    [[ -e /dev/kvm ]] || { echo "/dev/kvm is missing"; return; }
    [[ -w /dev/kvm ]] || has_group "$(id -nG "$lab_user")" kvm ||
        echo "$lab_user is not in the kvm group"
}
if [[ "$mode" == auto || "$mode" == build ]]; then
    gap=$(host_gap)
    if [[ -n "$gap" ]]; then
        echo "==> Host not ready ($gap). Running setup-host.sh; sudo may ask for your password."
        sudo bash setup-host.sh || die "Host setup failed. See the message above."
    fi
fi

# A login keeps the groups it started with, so groups added by setup-host.sh are
# missing until the next login. Restart once through sudo as the same user, which
# reloads every group and needs no password. G07_REGROUPED prevents a loop.
if (( EUID != 0 )) && [[ -z ${G07_REGROUPED:-} ]]; then
    for g in kvm libvirt docker; do
        if has_group "$(id -nG "$lab_user")" "$g" && ! has_group "$(id -nG)" "$g"; then
            echo "==> Applying your new groups to this session"
            exec sudo -E -u "$lab_user" -- env G07_REGROUPED=1 "PATH=$PATH" bash "$PWD/build-all.sh" "$@"
        fi
    done
fi
unset G07_REGROUPED

# Only one session may own the shared Compose project and transient domains.
mkdir -p "$HOME/.local/share/g07"
exec 9>"$HOME/.local/share/g07/lab.lock"
flock -n 9 || die "Another lab session is active. Stop it with Ctrl+C first."

if [[ -n ${LAB_OUT:-} ]]; then
    LAB_OUT=$(realpath -m "$LAB_OUT")
    TARGET_IMG="$LAB_OUT/target-output/target.qcow2"
    KALI_IMG="$LAB_OUT/build-kali/kali_base.qcow2"
else
    TARGET_IMG="$PWD/target/output/target.qcow2"
    KALI_IMG="$PWD/virtual-machines/build-kali/kali_base.qcow2"
fi
export TARGET_IMG KALI_IMG

require_portal_bundle() {
    compgen -G 'target/offline/portal/*.whl' >/dev/null ||
        die "Missing portal wheels. Refresh the bundle with sudo bash fetch-offline.sh."
}

# True when the built target image is older than an input that shapes it
# (credentials or the target build files), so a changed lab.env or a fixed build
# script is picked up instead of silently reusing a stale image. Generic
# freshness check only; it never inspects accounts, flags or exercise state.
target_stale() {
    [[ -s "$TARGET_IMG" ]] || return 1   # nothing built yet: the normal gate handles it
    local f
    while IFS= read -r f; do
        [[ "$f" -nt "$TARGET_IMG" ]] && return 0
    done < <(find lab.env target/rag.pkr.hcl target/attacks \
                  target/scripts target/portal -type f \
                  -not -path '*/__pycache__/*' 2>/dev/null)
    return 1
}

build_vms() {
    local target_iso=target/offline/iso/debian-13.8.0-amd64-netinst.iso
    local kali_iso=virtual-machines/offline/iso/kali-linux-2025.2-installer-amd64.iso
    local v
    need packer
    export PACKER_PLUGIN_PATH="$PWD/offline/packer-plugins" PACKER_CHECKPOINT_DISABLE=1
    [[ -d "$PACKER_PLUGIN_PATH/github.com/hashicorp/qemu" ]] || die "Missing Packer plugin. Run fetch-offline.sh."
    [[ -f lab.env ]] || die "Copy lab.env.example to lab.env and set the VM credentials."
    # shellcheck source=lab.env.example
    . ./lab.env
    for v in KALI_USER KALI_PASSWORD TARGET_USER TARGET_PASSWORD; do
        [[ -n ${!v:-} && ${!v} != change-me ]] || die "Set $v in lab.env."
    done
    if [[ ! -s "$TARGET_IMG" || ${REBUILD:-0} == 1 || ${REBUILD_TARGET:-0} == 1 ]]; then
        require_portal_bundle
        [[ -f "$target_iso" ]] || die "Missing $target_iso. Run fetch-offline.sh."
        echo "==> Building target (internet required)"
        # Stage separately so a failed build cannot erase the cached image.
        local target_dir stage
        target_dir=$(dirname "$TARGET_IMG")
        mkdir -p "$target_dir"
        stage=$(mktemp -d "$target_dir/.packer-XXXXXXXX")
        export PKR_VAR_portal_passwords
        PKR_VAR_username="$TARGET_USER" PKR_VAR_password="$TARGET_PASSWORD" \
            PKR_VAR_output_directory="$stage/output" packer build target/rag.pkr.hcl
        [[ -s "$stage/output/target.qcow2" ]] || die "Packer produced no target image."
        if [[ -e "$TARGET_IMG" ]]; then
            cp --reflink=auto --sparse=always "$TARGET_IMG" "$stage/previous.qcow2"
            echo "Previous target saved at $stage/previous.qcow2"
        fi
        mv "$stage/output/target.qcow2" "$TARGET_IMG"
    fi
    if [[ ! -s "$KALI_IMG" || ${REBUILD:-0} == 1 ]]; then
        [[ -f "$kali_iso" ]] || die "Missing $kali_iso. Run fetch-offline.sh."
        echo "==> Building Kali (internet required)"
        (cd virtual-machines/files/ca && { [[ -f suasploitable_ca.crt ]] || bash ca.sh; })
        kali_iso="$PWD/$kali_iso"
        (cd virtual-machines && PKR_VAR_iso_url="$kali_iso" \
            PKR_VAR_ssh_password="$KALI_PASSWORD" PKR_VAR_output_directory="$(dirname "$KALI_IMG")" \
            packer build -force kali.pkr.hcl)
    fi
}

if [[ "$mode" != room ]]; then
    for cmd in virsh qemu-system-x86_64 qemu-img python3; do need "$cmd"; done
    [[ -e /dev/kvm ]] || die "/dev/kvm is missing. Run sudo bash setup-host.sh and check VT-x/AMD-V."
    [[ -w /dev/kvm ]] || die "No access to /dev/kvm. Run sudo bash setup-host.sh to join the kvm group."
    virsh -c qemu:///system uri >/dev/null || die "Cannot connect to libvirt."
    # Auto-rebuild a stale target so credential or build-script changes take
    # effect. Only auto and build may build; run, room and evaluation must not.
    if [[ ( "$mode" == auto || "$mode" == build ) && ${REBUILD_TARGET:-0} != 1 ]] && target_stale; then
        echo "==> Target image is older than its build inputs; rebuilding the target."
        REBUILD_TARGET=1
    fi
    if [[ "$mode" == evaluation ]]; then
        [[ -s "$TARGET_IMG" && -s "$KALI_IMG" ]] || die "Build clean images first with bash build-all.sh build."
        require_portal_bundle
        bash network/setup-network.sh
        bash target/scripts/04-prepare-evaluation.sh preflight
        bash target/scripts/04-prepare-evaluation.sh provision
        echo "Evaluation pair running. Stop it with python3 -m evaluation stop before starting WorkAdventure."
        exit 0
    elif [[ "$mode" == run ]]; then
        [[ -s "$TARGET_IMG" && -s "$KALI_IMG" ]] || die "Missing VM images. Run bash build-all.sh build online."
    elif [[ ! -s "$TARGET_IMG" || ! -s "$KALI_IMG" || ${REBUILD:-0} == 1 || ${REBUILD_TARGET:-0} == 1 ]]; then
        build_vms
    fi
    if [[ ${TEARDOWN:-0} == 1 && "$mode" != build ]]; then
        bash network/setup-network.sh
        KEEP=0 bash network/test-connectivity.sh
        exit
    fi
    [[ -f repos/noVNC/vnc.html ]] || die "Missing repos/noVNC/vnc.html for the Kali desk."
    python3 -c 'import websockify.websocketproxy' || die "Install python3-websockify with setup-host.sh."
fi

need docker
need curl
case "$mode" in
    build) bash "$g07/local.sh" build; echo "Build complete. Start offline with bash build-all.sh run"; exit 0 ;;
    auto) bash "$g07/local.sh" prepare ;;
    run|room) bash "$g07/local.sh" run ;;
esac

compose_pid=
viewer_pid=
lab_up=0
cleanup() {
    local rc=$?
    trap - EXIT
    trap '' INT TERM HUP
    set +e
    echo
    echo "==> Stopping G07"
    if [[ -n "$viewer_pid" ]]; then
        kill "$viewer_pid" 2>/dev/null
        wait "$viewer_pid" 2>/dev/null
    fi
    if [[ -n "$compose_pid" ]]; then
        kill -TERM "$compose_pid" 2>/dev/null
        wait "$compose_pid" 2>/dev/null
        bash "$g07/local.sh" down || rc=1
    fi
    if (( lab_up )); then
        bash network/test-connectivity.sh stop || rc=1
    fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# Never send local requests through a host proxy or ask public DNS about G07.
fetch() {
    curl -q --noproxy '*' --resolve '*:80:127.0.0.1' \
        --max-time 4 -fs "$@"
}
ready() {
    [[ $(fetch "$play/ping-backs") == pong ]] &&
        fetch "$url" | grep -i '<!DOCTYPE html>' >/dev/null &&
        fetch -o /dev/null "$maps/map.tmj" &&
        fetch -o /dev/null "$maps/script.js" &&
        fetch -o /dev/null "$maps/g07.png"
}
open_room() {
    [[ ${OPEN_BROWSER:-1} == 1 ]] || return 0
    if command -v powershell.exe >/dev/null && [[ -n ${WSL_DISTRO_NAME:-} ]]; then
        powershell.exe -NoProfile -NonInteractive -Command "Start-Process '$url'" 9>&-
    elif command -v xdg-open >/dev/null && [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]]; then
        xdg-open "$url" 9>&- >/dev/null 2>&1 &
    fi
}

echo "==> Starting WorkAdventure offline. Press Ctrl+C to stop the session."
bash "$g07/local.sh" serve &
compose_pid=$!
deadline=$((SECONDS + ${WA_TIMEOUT:-240}))
until ready; do
    kill -0 "$compose_pid" 2>/dev/null || die "WorkAdventure exited during startup. Check the logs above."
    (( SECONDS < deadline )) || die "G07 did not become ready. Check the Compose logs above."
    sleep 2
done
if [[ "$mode" != room ]]; then
    # The link appears only at the end, so nobody meets a desk without Kali.
    echo "==> WorkAdventure is up. Starting the VMs; the link opens when the desks are ready."
    echo "    The first start after a build also copies both VM images. This takes a while."
    bash network/setup-network.sh
    KEEP=1 bash network/test-connectivity.sh
    bash network/portal-session.sh || echo "Warning: could not update cached portal session settings." >&2
    lab_up=1
    echo "==> Starting the ChromaDB ticket assistant"
    bash network/simple-rag.sh || die "Could not start the ticket assistant"
    echo "==> Stripping Open WebUI to a chat-only box"
    bash target/scripts/05-chat-only-ui.sh || echo "WARN: chat-only UI step failed; continuing"
    python3 -u "$g07/viewer.py" &
    viewer_pid=$!
    deadline=$((SECONDS + 20))
    until fetch -o /dev/null http://127.0.0.1:6087/vnc.html; do
        kill -0 "$viewer_pid" 2>/dev/null || die "Desk viewer failed. Check port 6087."
        (( SECONDS < deadline )) || die "Desk viewer did not start."
        sleep 1
    done
    ready || die "WorkAdventure stopped responding while the VMs started. Check the logs above."
fi
echo
if [[ "$mode" == room ]]; then
    echo "  WorkAdventure is ready."
else
    echo "  Desks ready. Walk to a desk and press SPACE to open Kali."
fi
echo "  $url"
echo "  Press Ctrl+C here to stop."
echo
open_room || echo "Open the link above in your browser."
wait -n "$compose_pid" ${viewer_pid:+"$viewer_pid"}
