#!/usr/bin/env bash
# Prove the isolated network works:
#   1. start the target on suaseclab-isolated, wait for a DHCP IP in
#      10.10.10.0/24            (no IP -> FAIL: network broken)
#   2. start Kali on the same network
#   3. from inside Kali, ping the target's IP (reply -> PASS, none -> FAIL)
#
# Guests write only to disposable overlays. On a local Linux filesystem
# their read-only backing files are hard links to the original images.
#
#   bash network/test-connectivity.sh          # run test, tear VMs down
#   KEEP=1 bash network/test-connectivity.sh   # leave both VMs running
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VIRSH="virsh -c qemu:///system"
NET="suaseclab-isolated"
SUBNET_PREFIX="10.10.10."
POOL="suaseclab"
POOL_DIR="/var/lib/libvirt/images/suaseclab"
LINK_DIR="/var/tmp/g07-images-$UID"
TIMEOUT="${TIMEOUT:-600}"   # seconds to wait for boot / DHCP / guest agent (Kali+XFCE boots slowly under nested WSL)
LEASE_SECONDS=3600   # DHCP lease time, see <lease> in net-isolated.xml

TARGET_IMG="${TARGET_IMG:-$ROOT/target/output/target.qcow2}"
# Kali image from the virtual-machines/ build; override with KALI_IMG for E:.
KALI_IMG="${KALI_IMG:-$ROOT/virtual-machines/build-kali/kali_base.qcow2}"
DOM_T="suas-test-target"
DOM_K="suas-test-kali"
# Fixed MACs -> fixed DHCP leases, see network/net-isolated.xml
MAC_T="52:54:00:5a:00:10"
MAC_K="52:54:00:5a:00:20"

log()  { echo "[test] $*"; }
fail() { echo; echo "RESULT: FAIL - $*"; exit 1; }

# Prints why a VM image is unusable, or nothing if it is fine. An interrupted
# install leaves a valid but blank qcow2 of about 200 KiB, so "the file exists"
# is not enough. Read-only. Same check as in build-all.sh.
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

teardown() {
    local domain volume
    for domain in "$DOM_K" "$DOM_T"; do
        if $VIRSH dominfo "$domain" >/dev/null 2>&1; then
            $VIRSH destroy "$domain" >/dev/null
        fi
    done
    for volume in kali-run.qcow2 target-run.qcow2; do
        if $VIRSH vol-info --pool "$POOL" "$volume" >/dev/null 2>&1; then
            $VIRSH vol-delete --pool "$POOL" "$volume" >/dev/null
        fi
    done
    if [[ -d "$LINK_DIR" && -O "$LINK_DIR" && ! -L "$LINK_DIR" ]]; then
        rm -f -- "$LINK_DIR/target-base.qcow2" "$LINK_DIR/kali-base.qcow2"
        rmdir "$LINK_DIR" 2>/dev/null || true
    fi
}
if [[ ${1:-} == stop ]]; then
    log "stopping test VMs and removing temporary overlays"
    $VIRSH uri >/dev/null
    teardown
    exit 0
fi

# ---------------------------------------------------------------- preflight
for cmd in virsh qemu-img python3; do
    command -v "$cmd" >/dev/null || fail "'$cmd' not found"
done
$VIRSH uri >/dev/null 2>&1 || fail "cannot reach qemu:///system (is your user in the 'libvirt' group?)"
for img in "$TARGET_IMG" "$KALI_IMG"; do
    why=$(image_gap "$img")
    [ -z "$why" ] || fail "$why - run build-all.sh build first"
done
[ "$($VIRSH net-info "$NET" 2>/dev/null | awk '/^Active:/ {print $2}')" = "yes" ] \
    || fail "network $NET not running - run network/setup-network.sh"
# Verify isolation before boot, without sending a probe to the internet.
network_xml=$($VIRSH net-dumpxml "$NET")
[[ "$network_xml" != *"<forward"* ]] || fail "$NET has forwarding enabled"

# Evaluation guests and the desktop pair share fixed DHCP reservations.
domains=$($VIRSH list --name)
for domain in $domains; do
    [[ "$domain" == "$DOM_T" || "$domain" == "$DOM_K" ]] && continue
    interfaces=$($VIRSH domiflist "$domain")
    if grep -qw "$NET" <<< "$interfaces"; then
        fail "isolated network in use by $domain"
    fi
done

# ---------------------------------------------------------------- storage
# A libvirt-owned pool avoids permission problems: qemu (running as
# libvirt-qemu) usually cannot read images inside a user's home directory.
if ! $VIRSH pool-info "$POOL" >/dev/null 2>&1; then
    log "creating storage pool $POOL at $POOL_DIR"
    $VIRSH pool-define-as "$POOL" dir --target "$POOL_DIR" >/dev/null
    $VIRSH pool-build "$POOL" >/dev/null
    $VIRSH pool-autostart "$POOL" >/dev/null
fi
[ "$($VIRSH pool-info "$POOL" | awk '/^State:/ {print $2}')" = "running" ] || $VIRSH pool-start "$POOL" >/dev/null

on_exit() {
    local rc=$?     # keep the test's exit code (FAIL must stay non-zero)
    if [[ "${KEEP:-0}" == 1 && "$rc" == 0 ]]; then
        log "Both VMs are up on $NET"
    else
        log "tearing down test VMs"
        teardown
    fi
    exit "$rc"
}
teardown            # leftovers from an aborted earlier run
trap on_exit EXIT

# Compatibility path for filesystems without hard links. A timestamp alone
# cannot distinguish a completed upload from an interrupted one.
upload_base() {     # $1 = volume name, $2 = local qcow2
    local path stamp="$HOME/.local/share/g07/$1.upload" signature
    mkdir -p "$HOME/.local/share/g07"
    signature=$(stat -Lc '%d:%i:%s:%y' "$2")
    if path=$($VIRSH vol-path --pool "$POOL" "$1" 2>/dev/null) &&
       [[ -f "$stamp" && $(<"$stamp") == "$signature $(stat -c '%d:%i:%s:%y' "$path")" ]]; then
        log "$1 already up to date in pool"
        return
    fi
    log "copying $2 into pool as $1 (once per new build)"
    rm -f -- "$stamp"
    $VIRSH vol-delete --pool "$POOL" "$1" >/dev/null 2>&1 || true
    $VIRSH vol-create-as "$POOL" "$1" "$(stat -c %s "$2")" --format qcow2 >/dev/null
    $VIRSH vol-upload --pool "$POOL" "$1" "$2"
    path=$($VIRSH vol-path --pool "$POOL" "$1")
    echo "$signature $(stat -c '%d:%i:%s:%y' "$path")" > "$stamp"
}

# The service account cannot traverse a private home. Give the KVM group
# search (not listing) access to a directory containing only the two links.
prepare_links() {
    [[ ${G07_COPY_IMAGES:-0} != 1 ]] || return 1
    id -nG libvirt-qemu 2>/dev/null | grep -qw kvm || return 1
    mkdir -m 700 "$LINK_DIR" || return 1
    chgrp kvm "$LINK_DIR" && chmod 710 "$LINK_DIR"
}

# libvirt can leave the backing inode owned by libvirt-qemu. A readable
# image is enough for QEMU, but Linux protected_hardlinks also checks write
# access for a non-owner. Elevate only ln, never the launcher or QEMU.
link_base() {
    local image link="$2" owner
    image=$(realpath -e -- "$1") || return 1
    [[ -f "$image" && -r "$image" && ! -e "$link" && ! -L "$link" ]] || return 1
    [[ $(stat -c %d -- "$image") == "$(stat -c %d -- "$LINK_DIR")" ]] || return 1
    if [[ -O "$image" || -w "$image" ]]; then
        ln -T -- "$image" "$link" || return 1
    else
        owner=$(stat -c %u -- "$image") || return 1
        [[ "$owner" == "$(id -u libvirt-qemu)" ]] || return 1
        command -v sudo >/dev/null || return 1
        log "libvirt-qemu owns the image. Requesting permission to link it without copying."
        if [[ -t 0 ]]; then
            sudo -- /usr/bin/ln -T -- "$image" "$link" || return 1
        else
            sudo -n -- /usr/bin/ln -T -- "$image" "$link" || return 1
        fi
    fi
    [[ "$image" -ef "$link" ]]
}

make_overlay() {    # $1 = overlay name, $2 = base volume name, $3 = local qcow2 (for its size)
    local size xml base="$LINK_DIR/$2"
    size=$(qemu-img info --output=json "$3" | python3 -c 'import json,sys; print(json.load(sys.stdin)["virtual-size"])')
    if [[ $use_links == 1 ]] && (( 8#$(stat -Lc %a "$3") & 4 )) &&
       link_base "$3" "$base"; then
        log "using $3 directly as the read-only backing disk for $1"
        xml=$(mktemp)
        cat > "$xml" <<EOF
<volume>
  <name>$1</name>
  <capacity unit="bytes">$size</capacity>
  <target><format type="qcow2"/></target>
  <backingStore><path>$base</path><format type="qcow2"/></backingStore>
</volume>
EOF
        if $VIRSH vol-create "$POOL" "$xml" >/dev/null; then
            rm -f "$xml"
            return
        fi
        rm -f "$xml"
        fail "cannot create $1; retry with G07_COPY_IMAGES=1 for the storage pool copy path"
    fi
    log "direct backing unavailable for $3; using the storage pool copy"
    upload_base "$2" "$3"
    $VIRSH vol-create-as "$POOL" "$1" "$size" --format qcow2 \
        --backing-vol "$2" --backing-vol-format qcow2 >/dev/null
}

use_links=0
if prepare_links; then use_links=1; fi
make_overlay target-run.qcow2 target-base.qcow2 "$TARGET_IMG"
make_overlay kali-run.qcow2   kali-base.qcow2   "$KALI_IMG"

# ---------------------------------------------------------------- helpers
# Transient domain (virsh create): it vanishes when destroyed.
start_vm() {        # $1 name, $2 vcpus, $3 MiB, $4 volume, $5 mac
    local xml
    xml=$(mktemp)
    python3 - "$ROOT/network/guest.xml" "$1" "$2" "$3" "$4" "$5" "$POOL" "$NET" > "$xml" <<'PY'
import sys, uuid
_, path, name, cpus, memory, volume, mac, pool, net = sys.argv
with open(path) as template:
    print(template.read().format(name=name, uuid=uuid.uuid4(), cpus=cpus, memory=memory,
                                 volume=volume, mac=mac, pool=pool, net=net))
PY
    $VIRSH create "$xml" >/dev/null
    rm -f "$xml"
}

# Wait for a DHCP lease for this MAC that was handed out AFTER the VM started.
# dnsmasq remembers leases for LEASE_SECONDS, so a lease from an earlier test
# run would otherwise look like success before the new VM has even booted.
# A lease granted at or after $2 expires at or after $2 + LEASE_SECONDS.
wait_ip() {         # $1 = mac, $2 = epoch when the VM was started; prints the IPv4
    local i day time addr expiry
    for ((i = 0; i < TIMEOUT; i += 5)); do
        read -r day time addr < <($VIRSH net-dhcp-leases "$NET" --mac "$1" 2>/dev/null \
                                  | awk '/ipv4/ {print $1, $2, $5; exit}') || true
        if [ -n "${addr:-}" ]; then
            expiry=$(date -d "$day $time" +%s)
            if [ "$expiry" -ge $(( $2 + LEASE_SECONDS - 5 )) ]; then
                echo "${addr%/*}"; return 0
            fi
        fi
        sleep 5
    done
    return 1
}

# Run a program inside Kali via qemu-guest-agent (through libvirt, no SSH).
# Prints its output and returns its exit code.
kali_exec() {       # $1 = program, rest = args
    local req pid status out rc i
    req=$(python3 -c 'import json,sys; print(json.dumps({"execute": "guest-exec",
        "arguments": {"path": sys.argv[1], "arg": sys.argv[2:], "capture-output": True}}))' "$@")
    pid=$($VIRSH qemu-agent-command "$DOM_K" "$req" \
          | python3 -c 'import json,sys; print(json.load(sys.stdin)["return"]["pid"])')
    for ((i = 0; i < 60; i++)); do
        status=$($VIRSH qemu-agent-command "$DOM_K" \
                 "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$pid}}")
        out=$(echo "$status" | python3 -c '
import base64, json, sys
r = json.load(sys.stdin)["return"]
if not r.get("exited"):
    sys.exit(200)
for key in ("out-data", "err-data"):
    sys.stdout.write(base64.b64decode(r.get(key, "")).decode(errors="replace"))
sys.exit(r.get("exitcode", 1))') && rc=0 || rc=$?
        if [ "$rc" -ne 200 ]; then echo "$out"; return "$rc"; fi
        sleep 1
    done
    echo "timed out"; return 1
}

# ---------------------------------------------------------------- step 1: target
log "step 1: starting target (1 vCPU / 4 GB) on $NET"
T0=$(date +%s)
start_vm "$DOM_T" 1 4096 target-run.qcow2 "$MAC_T"
log "waiting for target DHCP lease (up to ${TIMEOUT}s)..."
TARGET_IP=$(wait_ip "$MAC_T" "$T0") || fail "target got no DHCP IP (network broken)"
case "$TARGET_IP" in
    "$SUBNET_PREFIX"*) ;;
    *) fail "target IP $TARGET_IP is not in ${SUBNET_PREFIX}0/24 (network broken)" ;;
esac
log "target IP = $TARGET_IP"

# ---------------------------------------------------------------- step 2: Kali
log "step 2: starting Kali on $NET"
T0=$(date +%s)
start_vm "$DOM_K" 1 4096 kali-run.qcow2 "$MAC_K"
log "waiting for Kali DHCP lease (up to ${TIMEOUT}s)..."
KALI_IP=$(wait_ip "$MAC_K" "$T0") || fail "Kali got no DHCP IP (network broken)"
log "kali IP   = $KALI_IP"

log "waiting for Kali guest agent..."
for ((i = 0; i < TIMEOUT; i += 5)); do
    $VIRSH qemu-agent-command "$DOM_K" '{"execute":"guest-ping"}' >/dev/null 2>&1 && break
    sleep 5
done
$VIRSH qemu-agent-command "$DOM_K" '{"execute":"guest-ping"}' >/dev/null 2>&1 \
    || fail "Kali guest agent not responding (cannot run ping inside Kali)"

# Each session starts with a fresh Kali overlay, so put the exercise files on the
# Kali desktop (~/Desktop/attacks) every time: all student sheets, the
# Exercise 1 candidate password list and the Exercise 9 capstone measurement
# script (measure-injection.py). They come from the repo over the guest
# agent, so nothing is downloaded. The Solution sheets and the reference attack
# scripts stay on the host: students reach this desktop and write the attacks
# themselves.
deliver_exercises() {
    local sheets data sum i
    sheets=("$ROOT"/exercises/Exercise-*-Student.pdf)
    [[ -r "${sheets[0]}" ]] || { log "no student sheets in $ROOT/exercises"; return 1; }
    data=$(tar -cz --owner=0 --group=0 --mode=644 \
               -C "$ROOT/exercises" "${sheets[@]##*/}" \
               -C "$ROOT/exercises/attacks" candidate-passwords.txt measure-injection.py | base64 -w0) || return 1
    sum=$(printf %s "$data" | sha256sum | cut -d' ' -f1)
    kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -c ': > /tmp/g07-exercises.b64' >/dev/null || return 1
    # Linux limits one argument to 128 KiB, so send the archive in pieces.
    for ((i = 0; i < ${#data}; i += 80000)); do
        kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -c \
            "printf %s '${data:i:80000}' >> /tmp/g07-exercises.b64" >/dev/null || return 1
    done
    # Unpack only if everything arrived intact.
    kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -ec "
        cd /tmp
        echo '$sum  g07-exercises.b64' | sha256sum -c --quiet -
        base64 -d g07-exercises.b64 > g07-exercises.tgz
        mkdir -p /home/laboratory/Desktop/attacks
        tar -xzf g07-exercises.tgz -C /home/laboratory/Desktop/attacks
        rm -f g07-exercises.b64 g07-exercises.tgz" || return 1
    log "${#sheets[@]} student sheets, the candidate list and measure-injection.py are in ~/Desktop/attacks on Kali"
}
log "copying the exercise files to the Kali desktop..."
deliver_exercises || log "Warning: could not deliver the exercise files to Kali"

# DHCP has answered, but Kali's DHCP client first probes the address for a few
# seconds before putting it on eth0. Wait until Kali really has it.
log "waiting for Kali to configure $KALI_IP on eth0..."
for ((i = 0; i < 60; i++)); do
    kali_exec /bin/sh -c "ip -4 -o addr show dev eth0" | grep -q "inet $KALI_IP/" && break
    sleep 1
done

# ---------------------------------------------------------------- step 3: ping
echo
log "step 3: Kali ($KALI_IP) -> ping -c 3 $TARGET_IP"
# Up to 5 attempts, so one lost packet right after boot is not a FAIL.
PING_OK=0
for attempt in 1 2 3 4 5; do
    if kali_exec /bin/ping -c 3 -W 2 "$TARGET_IP"; then PING_OK=1; break; fi
    log "attempt $attempt/5 got no reply, retrying in 5s"
    sleep 5
done

echo
echo "------------------------------------------------------------"
echo "  target IP : $TARGET_IP"
echo "  kali   IP : $KALI_IP"
echo "  network   : $NET (no forwarding)"
echo "------------------------------------------------------------"
[ "$PING_OK" = 1 ] || fail "no reply from target $TARGET_IP"
echo "RESULT: PASS - Kali ($KALI_IP) reached target ($TARGET_IP)"
