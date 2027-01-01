#!/usr/bin/env bash
# Prove the isolated network works:
#   1. start the target on suaseclab-isolated, wait for a DHCP IP in
#      10.10.10.0/24            (no IP -> FAIL: network broken)
#   2. start Kali on the same network
#   3. from inside Kali, ping the target's IP (reply -> PASS, none -> FAIL)
#
# The built images under output/ are never modified: they are copied into a
# libvirt storage pool once, and each run boots throw-away overlays on top.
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

# Copy a built image into the pool, only if it changed since the last copy.
upload_base() {     # $1 = volume name, $2 = local qcow2
    local path
    if path=$($VIRSH vol-path --pool "$POOL" "$1" 2>/dev/null) && [ "$path" -nt "$2" ]; then
        log "$1 already up to date in pool"
        return
    fi
    log "copying $2 into pool as $1 (once per new build)"
    $VIRSH vol-delete --pool "$POOL" "$1" >/dev/null 2>&1 || true
    $VIRSH vol-create-as "$POOL" "$1" "$(stat -c %s "$2")" --format qcow2 >/dev/null
    $VIRSH vol-upload --pool "$POOL" "$1" "$2"
}

# Throw-away copy-on-write disk on top of a base volume.
make_overlay() {    # $1 = overlay name, $2 = base volume name, $3 = local qcow2 (for its size)
    local size
    size=$(qemu-img info --output=json "$3" | python3 -c 'import json,sys; print(json.load(sys.stdin)["virtual-size"])')
    $VIRSH vol-create-as "$POOL" "$1" "$size" --format qcow2 \
        --backing-vol "$2" --backing-vol-format qcow2 >/dev/null
}

upload_base target-base.qcow2 "$TARGET_IMG"
upload_base kali-base.qcow2   "$KALI_IMG"
$VIRSH pool-refresh "$POOL" >/dev/null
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

# Each session starts with a fresh Kali overlay. Deliver only the Exercise 1
# candidate password list to the Kali desktop (no cracker script - the student
# writes the attack themselves), read from the repo and pushed over the guest
# agent (offline: nothing is downloaded). No Werkblick browser icon - the
# exercises work from the Kali terminal.
words_b64=$(base64 -w0 "$ROOT/exercises/attacks/candidate-passwords.txt")
kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -ec "
    mkdir -p /home/laboratory/Desktop/attacks
    cd /home/laboratory/Desktop/attacks
    printf %s '$words_b64' | base64 -d > candidate-passwords.txt
" || log 'Warning: could not deliver the Exercise 1 candidate list to Kali'

# Put the student exercise sheet (PDF) on the Kali desktop, if it is present in
# the repo. Written in base64 chunks to stay well within guest-exec arg limits.
ex1_pdf="$ROOT/exercises/Exercise-01-Student.pdf"
if [[ -r "$ex1_pdf" ]]; then
    kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -ec ': > /home/laboratory/Desktop/.ex1.b64' || true
    while IFS= read -r chunk || [[ -n "$chunk" ]]; do
        kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -ec \
            "printf %s '$chunk' >> /home/laboratory/Desktop/.ex1.b64"
    done < <(base64 -w0 "$ex1_pdf" | fold -w 40000)
    kali_exec /usr/sbin/runuser -u laboratory -- /bin/sh -ec '
        base64 -d /home/laboratory/Desktop/.ex1.b64 > /home/laboratory/Desktop/G07-Exercise-01-Student.pdf
        rm -f /home/laboratory/Desktop/.ex1.b64' \
        || log "Warning: could not deliver the exercise PDF to Kali"
fi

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
