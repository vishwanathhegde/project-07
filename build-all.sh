#!/usr/bin/env bash
# bash build-all.sh        Build missing components once, then run in this terminal.
# bash build-all.sh build  Prepare images and dependencies only (internet allowed).
# bash build-all.sh run    Cached lab only. Never pull, install or rebuild.
# bash build-all.sh room   Cached WorkAdventure only, without KVM or a desk VM.
# REBUILD_TARGET=1 bash build-all.sh build  Refresh the target and reuse cached Kali.
# REBUILD_KALI=1 bash build-all.sh build    Refresh Kali and reuse the cached target.
set -euo pipefail
cd "$(dirname "$0")"
mode=${1:-auto}
case "$mode" in
    auto|build|run|room) ;;
    *) echo "Usage: bash build-all.sh [build|run|room]" >&2; exit 2 ;;
esac
g07=workadventure/maps/g07
play=http://play.workadventure.localhost
maps=http://maps.workadventure.localhost/g07
url="$play/_/global/maps.workadventure.localhost/g07/map.tmj"
die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "Missing $1. Check setup-host.sh."; }

# Prepare the host when needed. Only auto and build may install; run and
# room promise not to. setup-host.sh works offline from the local bundle.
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

# The Kali release the lab uses. It is pinned, not "latest", so every machine
# builds from the same installer. To change it, take the name and the sha256 of
# "installer-amd64.iso" from https://cdimage.kali.org/current/SHA256SUMS, update
# fetch-offline.sh and kali.pkr.hcl too, then run REBUILD_KALI=1 ... build.
KALI_RELEASE=2025.2
KALI_ISO_SHA256=5723d46414b45575aa8e199740bbfde49e5b2501715ea999f0573e94d61e39d3
KALI_ISO_NAME="kali-linux-$KALI_RELEASE-installer-amd64.iso"
# Kali moves old releases to old.kali.org, so try both (in order).
KALI_ISO_URLS="https://old.kali.org/kali-images/kali-$KALI_RELEASE/$KALI_ISO_NAME https://cdimage.kali.org/kali-$KALI_RELEASE/$KALI_ISO_NAME"

# Prints why a VM image is unusable, or nothing if it is fine. An interrupted
# install leaves a valid but blank qcow2 of about 200 KiB, so "the file exists"
# is not enough. Read-only. Same check as in network/test-connectivity.sh.
image_gap() {
    local img=$1 size boot
    [[ -s "$img" ]] || { echo "$img is missing"; return; }
    size=$(stat -c %s "$img")
    (( size >= 1024 ** 3 )) ||
        { echo "$img is blank or incomplete ($((size / 1024)) KiB; an installed system needs several GiB)"; return; }
    # A bootable disk ends its first sector (bytes 510 and 511) with 55 aa.
    boot=$(qemu-io -r -U -f qcow2 -c 'read -v 510 2' "$img" 2>&1) ||
        { echo "$img is not a readable qcow2 image"; return; }
    grep -qiE '^[0-9a-f]+: +55 aa' <<< "$boot" || echo "$img has no boot sector"
}

require_portal_bundle() {
    compgen -G 'offline/portal/*.whl' >/dev/null ||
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
    done < <(find lab.env target/rag.pkr.hcl exercises/attacks \
                  target/provision target/app target/flags -type f \
                  -not -path '*/__pycache__/*' 2>/dev/null)
    return 1
}

# Download the pinned Kali installer if the offline bundle does not have it yet.
# An interrupted download resumes; a file is used only if its checksum matches.
fetch_kali_iso() {
    local iso=$1 url
    [[ -f "$iso" ]] && return 0
    need curl
    mkdir -p "$(dirname "$iso")"
    for url in $KALI_ISO_URLS; do
        echo "==> Downloading Kali $KALI_RELEASE (about 4.6 GB): $url"
        curl -fL --retry 3 -C - -o "$iso.part" "$url" && break
    done
    [[ -f "$iso.part" ]] || die "Could not download $KALI_ISO_NAME. Check the internet connection."
    echo "$KALI_ISO_SHA256  $iso.part" | sha256sum -c --status - ||
        die "$iso.part is incomplete or has the wrong checksum. Run again to resume, or delete it to start over."
    mv "$iso.part" "$iso"
}

report_kali_progress() {
    local disk=$1 log=$2 usage message
    SECONDS=0
    while sleep 60; do
        if usage=$(du -h -- "$disk" 2>/dev/null); then
            message="${usage%%[[:space:]]*} allocated on the host"
        else
            message="staging disk unavailable"
        fi
        echo "==> Kali: $((SECONDS / 60)) min elapsed, $message"
        printf '%(%FT%T%z)T %s\n' -1 "$message" >> "$log"
    done
}

# Keep only known milestones. Never persist raw provisioning output or credentials.
record_kali_stages() {
    local line stage
    while IFS= read -r line || [[ -n $line ]]; do
        printf '%s\n' "$line"
        case "$line" in
            *"Typing the boot commands"*) stage="Sending installer boot options" ;;
            *"Waiting for SSH"*) stage="Waiting for SSH" ;;
            *"Connected to SSH!"*) stage="SSH connected" ;;
            *"Timeout waiting for SSH"*) stage="SSH timeout" ;;
            *"Provisioning with shell script"*) stage="Running provisioner" ;;
            *) continue ;;
        esac
        printf '%(%FT%T%z)T %s\n' -1 "$stage" >> "$1"
    done
}

build_vms() {
    local target_iso=offline/iso/debian-13.8.0-amd64-netinst.iso
    local kali_iso="$PWD/offline/iso/$KALI_ISO_NAME"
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
    if [[ -n "$target_gap" || ${REBUILD:-0} == 1 || ${REBUILD_TARGET:-0} == 1 ]]; then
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
    if [[ -n "$kali_gap" || ${REBUILD:-0} == 1 || ${REBUILD_KALI:-0} == 1 ]]; then
        fetch_kali_iso "$kali_iso"
        echo "==> Building Kali $KALI_RELEASE (internet required)"
        (cd virtual-machines/files/ca && { [[ -f suasploitable_ca.crt ]] || bash ca.sh; })
        # Packer creates the blank disk first and installs into it. Stage it, so
        # an interrupted build never leaves that blank disk as the cached image.
        local kali_dir kali_stage
        kali_dir=$(dirname "$KALI_IMG")
        mkdir -p "$kali_dir"
        for v in "$kali_dir"/.packer-*; do
            [[ -d "$v" ]] && echo "NOTE: $v is left over from an interrupted build. You can delete it."
        done
        kali_stage=$(mktemp -d "$kali_dir/.packer-XXXXXXXX")
        local progress_log="$kali_stage/progress.log"
        printf '%(%FT%T%z)T Kali %s build started\n' -1 "$KALI_RELEASE" > "$progress_log"
        echo "==> Kali build milestones: $progress_log"
        echo "==> SSH becomes available after installation and reboot. Disk usage is not a completion percentage."
        (
            report_kali_progress "$kali_stage/output/kali_base.qcow2" "$progress_log" 9>&- &
            progress_pid=$!
            trap 'kill "$progress_pid" 2>/dev/null || true' EXIT
            cd virtual-machines || exit 1
            PKR_VAR_iso_url="$kali_iso" PKR_VAR_iso_checksum="$KALI_ISO_SHA256" \
            PKR_VAR_ssh_password="$KALI_PASSWORD" PKR_VAR_output_directory="$kali_stage/output" \
            packer build kali.pkr.hcl 2>&1 | record_kali_stages "$progress_log"
        ) || die "The Kali build failed. See Packer output above and $progress_log."
        v=$(image_gap "$kali_stage/output/kali_base.qcow2")
        [[ -z "$v" ]] || die "Kali build: $v"
        mv -f "$kali_stage"/output/* "$kali_dir/"
        echo "$KALI_RELEASE" > "$kali_dir/release.txt"
        mv "$progress_log" "$kali_dir/last-success.log"
        rmdir "$kali_stage/output" "$kali_stage" || true
    fi
}

if [[ "$mode" != room ]]; then
    for cmd in virsh qemu-system-x86_64 qemu-img python3; do need "$cmd"; done
    [[ -e /dev/kvm ]] || die "/dev/kvm is missing. Run sudo bash setup-host.sh and check VT-x/AMD-V."
    [[ -w /dev/kvm ]] || die "No access to /dev/kvm. Run sudo bash setup-host.sh to join the kvm group."
    virsh -c qemu:///system uri >/dev/null || die "Cannot connect to libvirt."
    # Auto-rebuild a stale target so credential or build-script changes take
    # effect. Only auto and build may build; run and room must not.
    if [[ ( "$mode" == auto || "$mode" == build ) && ${REBUILD_TARGET:-0} != 1 ]] && target_stale; then
        echo "==> Target image is older than its build inputs; rebuilding the target."
        REBUILD_TARGET=1
    fi
    # Never start the lab on a missing or blank disk.
    target_gap=$(image_gap "$TARGET_IMG")
    kali_gap=$(image_gap "$KALI_IMG")
    if [[ "$mode" == run ]]; then
        [[ -z "$target_gap$kali_gap" ]] ||
            die "${target_gap:-$kali_gap}. Run bash build-all.sh build online."
    elif [[ -n "$target_gap$kali_gap" || ${REBUILD:-0} == 1 || ${REBUILD_TARGET:-0} == 1 || ${REBUILD_KALI:-0} == 1 ]]; then
        build_vms
    fi
    kali_built=$(cat "$(dirname "$KALI_IMG")/release.txt" 2>/dev/null) || kali_built="unknown release"
    echo "==> VM images present: target, Kali ($kali_built)"
    [[ "$kali_built" == "$KALI_RELEASE" ]] ||
        echo "NOTE: REBUILD_KALI=1 bash build-all.sh build would install Kali $KALI_RELEASE."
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
        # Stop the containers first. In a terminal the docker CLI does not pass
        # TERM on to its compose plugin, so waiting for it first can hang forever
        # and leave the room open without Kali. Compose exits with its containers.
        bash "$g07/local.sh" down || rc=1
        kill -TERM "$compose_pid" $(ps -o pid= --ppid "$compose_pid") 2>/dev/null
        wait "$compose_pid" 2>/dev/null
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

# Kali, the target and the desk viewer come first. WorkAdventure opens only after
# they work, so nobody can meet a desk without Kali.
desks_ready() {
    [[ $(virsh -c qemu:///system domstate suas-test-kali 2>/dev/null) == running* ]] &&
        kill -0 "$viewer_pid" 2>/dev/null &&
        fetch -o /dev/null http://127.0.0.1:6087/vnc.html
}
if [[ "$mode" != room ]]; then
    echo "==> Starting the VMs. Press Ctrl+C to stop the session."
    echo "    Starting with disposable overlays. Local VM images are linked when possible."
    bash network/setup-network.sh
    KEEP=1 bash network/test-connectivity.sh ||
        die "Kali or the target did not start, so WorkAdventure was not opened. See RESULT: FAIL above."
    lab_up=1
    bash network/portal-session.sh || echo "Warning: could not update cached portal session settings." >&2
    echo "==> Starting the ChromaDB ticket assistant"
    bash network/simple-rag.sh || die "Could not start the ticket assistant"
    echo "==> Applying the attack-scenario vulnerability overlay"
    bash network/apply-vulns.sh || die "Could not apply the vulnerability overlay"
    echo "==> Stripping Open WebUI to a chat-only box"
    bash target/provision/chat-only-ui.sh || echo "WARN: chat-only UI step failed; continuing"
    python3 -u "$g07/viewer.py" &
    viewer_pid=$!
    deadline=$((SECONDS + 20))
    until desks_ready; do
        kill -0 "$viewer_pid" 2>/dev/null || die "Desk viewer failed. Check port 6087."
        (( SECONDS < deadline )) || die "The Kali desk viewer did not start."
        sleep 1
    done
    echo "==> Kali, the target and the desk viewer are ready."
fi

# Enforce attack mode on every bring-up, the `room` re-open path included. The
# overlay is idempotent (introduce-vulns.sh is a no-op once ticket 16 exists), so
# re-opening a room can never leave students in the secure baseline. Skipped only
# when the lab was not started here (room mode assumes Kali/the target are up).
if [[ "$mode" == room ]]; then
    echo "==> Ensuring the attack-scenario vulnerability overlay is applied"
    bash network/apply-vulns.sh || die "Could not apply the vulnerability overlay (is the target running?)"
fi

echo "==> Starting WorkAdventure offline. Press Ctrl+C to stop the session."
bash "$g07/local.sh" serve &
compose_pid=$!
# Generous, because the VMs are already using most of the CPU and memory.
deadline=$((SECONDS + ${WA_TIMEOUT:-600}))
until ready; do
    kill -0 "$compose_pid" 2>/dev/null || die "WorkAdventure exited during startup. Check the logs above."
    (( SECONDS < deadline )) || die "G07 did not become ready. Check the Compose logs above."
    sleep 2
done
if [[ "$mode" != room ]]; then
    desks_ready || die "Kali stopped while WorkAdventure was starting. Check the messages above."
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
