#!/usr/bin/env bash
# Boot the built target + Kali images on the isolated network, wait for DHCP,
# then from inside Kali:
#   1. ping the target            -> must succeed
#   2. ping the internet (1.1.1.1) -> must FAIL (proves isolation)
# Prints PASS or FAIL.
#
# The built images under output/ are never modified: they are copied into a
# libvirt storage pool once, and each run boots throw-away overlays on top.
#
#   ./network/test-connectivity.sh          # run test, tear VMs down
#   KEEP=1 ./network/test-connectivity.sh   # leave both VMs running afterwards
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VIRSH="virsh -c qemu:///system"
NET="suaseclab-isolated"
POOL="suaseclab"
POOL_DIR="/var/lib/libvirt/images/suaseclab"
TIMEOUT=300   # seconds to wait for boot / DHCP / guest agent

TARGET_IMG="$ROOT/output/target/target.qcow2"
KALI_IMG="$ROOT/output/kali/kali.qcow2"
DOM_T="suas-test-target"
DOM_K="suas-test-kali"
# Fixed MACs -> fixed DHCP leases, see network/net-isolated.xml
MAC_T="52:54:00:5a:00:10"
MAC_K="52:54:00:5a:00:20"

log()  { echo "[test] $*"; }
fail() { echo; echo "RESULT: FAIL - $*"; exit 1; }

# ---------------------------------------------------------------- preflight
for cmd in virsh qemu-img python3; do
    command -v "$cmd" >/dev/null || fail "'$cmd' not found"
done
$VIRSH uri >/dev/null 2>&1 || fail "cannot reach qemu:///system (is your user in the 'libvirt' group?)"
[ -f "$TARGET_IMG" ] || fail "missing $TARGET_IMG - run ./build-all.sh first"
[ -f "$KALI_IMG" ]   || fail "missing $KALI_IMG - run ./build-all.sh first"
[ "$($VIRSH net-info "$NET" 2>/dev/null | awk '/^Active:/ {print $2}')" = "yes" ] \
    || fail "network $NET not running - run ./network/setup-network.sh"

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

teardown() {
    $VIRSH destroy "$DOM_T" >/dev/null 2>&1 || true
    $VIRSH destroy "$DOM_K" >/dev/null 2>&1 || true
    $VIRSH vol-delete --pool "$POOL" target-run.qcow2 >/dev/null 2>&1 || true
    $VIRSH vol-delete --pool "$POOL" kali-run.qcow2   >/dev/null 2>&1 || true
}
on_exit() {
    if [ "${KEEP:-0}" = "1" ]; then
        log "KEEP=1: VMs left running. Console: virsh -c qemu:///system console $DOM_K"
        log "Stop them with: virsh -c qemu:///system destroy $DOM_K; virsh -c qemu:///system destroy $DOM_T"
    else
        log "tearing down test VMs"
        teardown
    fi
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

# ---------------------------------------------------------------- boot VMs
# Transient domains (virsh create): they vanish when destroyed.
domain_xml() {      # $1 name, $2 vcpus, $3 MiB, $4 volume, $5 mac
    cat <<EOF
<domain type="kvm">
  <name>$1</name>
  <vcpu>$2</vcpu>
  <memory unit="MiB">$3</memory>
  <os><type arch="x86_64">hvm</type></os>
  <features><acpi/><apic/></features>
  <cpu mode="host-passthrough"/>
  <devices>
    <disk type="volume" device="disk">
      <driver name="qemu" type="qcow2"/>
      <source pool="$POOL" volume="$4"/>
      <target dev="vda" bus="virtio"/>
    </disk>
    <interface type="network">
      <source network="$NET"/>
      <mac address="$5"/>
      <model type="virtio"/>
    </interface>
    <channel type="unix">
      <target type="virtio" name="org.qemu.guest_agent.0"/>
    </channel>
    <serial type="pty"/>
    <console type="pty"/>
  </devices>
</domain>
EOF
}

TMP=$(mktemp -d)
domain_xml "$DOM_T" 1 4096 target-run.qcow2 "$MAC_T" > "$TMP/target.xml"   # target limit: 1 CPU / 4 GB
domain_xml "$DOM_K" 2 4096 kali-run.qcow2   "$MAC_K" > "$TMP/kali.xml"
log "starting $DOM_T and $DOM_K on $NET"
$VIRSH create "$TMP/target.xml" >/dev/null
$VIRSH create "$TMP/kali.xml"   >/dev/null
rm -rf "$TMP"

# ---------------------------------------------------------------- DHCP
wait_ip() {         # $1 = domain; prints the IPv4 address handed out by DHCP
    local ip i
    for ((i = 0; i < TIMEOUT; i += 5)); do
        ip=$($VIRSH domifaddr "$1" --source lease 2>/dev/null \
             | awk '/ipv4/ {sub(/\/.*/, "", $4); print $4; exit}')
        if [ -n "$ip" ]; then echo "$ip"; return 0; fi
        sleep 5
    done
    return 1
}

log "waiting for DHCP leases (up to ${TIMEOUT}s)..."
TARGET_IP=$(wait_ip "$DOM_T") || fail "target got no DHCP lease"
KALI_IP=$(wait_ip "$DOM_K")   || fail "kali got no DHCP lease"
log "target = $TARGET_IP   kali = $KALI_IP"

# ---------------------------------------------------------------- run inside Kali
# qemu-guest-agent lets us run a command inside Kali through libvirt, so the
# ping really goes Kali -> target and needs no SSH login from the host.
log "waiting for Kali guest agent..."
for ((i = 0; i < TIMEOUT; i += 5)); do
    $VIRSH qemu-agent-command "$DOM_K" '{"execute":"guest-ping"}' >/dev/null 2>&1 && break
    sleep 5
done
$VIRSH qemu-agent-command "$DOM_K" '{"execute":"guest-ping"}' >/dev/null 2>&1 \
    || fail "Kali guest agent not responding"

kali_exec() {       # $1 = program, rest = args. Prints output, returns its exit code.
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

echo
log "Kali -> target: ping -c 3 $TARGET_IP"
if kali_exec /bin/ping -c 3 -W 2 "$TARGET_IP"; then PING_OK=1; else PING_OK=0; fi

echo
log "Kali -> internet: ping -c 1 1.1.1.1 (expected to fail)"
if kali_exec /bin/ping -c 1 -W 3 1.1.1.1; then ISOLATED=0; else ISOLATED=1; fi

echo
echo "------------------------------------------------------------"
[ "$PING_OK"  = 1 ] && echo "  Kali -> target ($TARGET_IP) : reachable   OK" \
                    || echo "  Kali -> target ($TARGET_IP) : UNREACHABLE"
[ "$ISOLATED" = 1 ] && echo "  Kali -> internet             : blocked     OK" \
                    || echo "  Kali -> internet             : REACHABLE (network is not isolated!)"
echo "------------------------------------------------------------"
[ "$PING_OK" = 1 ] || fail "Kali cannot reach the target"
[ "$ISOLATED" = 1 ] || fail "isolated network leaks to the internet"
echo "RESULT: PASS"
