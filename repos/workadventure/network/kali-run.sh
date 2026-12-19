#!/usr/bin/env bash
# Run a command INSIDE the running Kali VM and show its output, from the host.
# Uses the QEMU guest agent through libvirt: no SSH, no viewer, no internet.
#
# Start the lab VMs first and keep them running:
#   KEEP=1 bash network/test-connectivity.sh
#
# Then, for example:
#   bash network/kali-run.sh ping -c 3 10.10.10.10     # Kali pings the target
#   bash network/kali-run.sh ip -br addr               # Kali's own IP
#   bash network/kali-run.sh nmap -sn 10.10.10.0/24    # Kali finds hosts on the lab network
#
# Exits with the command's own exit code.
set -euo pipefail

VIRSH="virsh -c qemu:///system"
DOM="${KALI_DOMAIN:-suas-test-kali}"
TIMEOUT="${TIMEOUT:-300}"   # seconds to wait for the command to finish

[ $# -gt 0 ] || { sed -n '2,13p' "$0"; exit 1; }
[ "$($VIRSH domstate "$DOM" 2>/dev/null)" = "running" ] \
    || { echo "Kali VM '$DOM' is not running. Start it with: KEEP=1 bash network/test-connectivity.sh"; exit 1; }
$VIRSH qemu-agent-command "$DOM" '{"execute":"guest-ping"}' >/dev/null 2>&1 \
    || { echo "Kali's guest agent is not answering yet (still booting?) - try again in a few seconds"; exit 1; }

# Run it through /bin/sh -c, so pipes and quotes work like on a normal shell.
req=$(python3 -c 'import json, sys; print(json.dumps({"execute": "guest-exec",
    "arguments": {"path": "/bin/sh", "arg": ["-c", sys.argv[1]], "capture-output": True}}))' "$*")
pid=$($VIRSH qemu-agent-command "$DOM" "$req" \
      | python3 -c 'import json, sys; print(json.load(sys.stdin)["return"]["pid"])')

echo "[kali] \$ $*"
for ((i = 0; i < TIMEOUT; i++)); do
    status=$($VIRSH qemu-agent-command "$DOM" \
             "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$pid}}")
    rc=0
    echo "$status" | python3 -c '
import base64, json, sys
r = json.load(sys.stdin)["return"]
if not r.get("exited"):
    sys.exit(200)
sys.stdout.write(base64.b64decode(r.get("out-data", "")).decode(errors="replace"))
sys.stderr.write(base64.b64decode(r.get("err-data", "")).decode(errors="replace"))
sys.exit(r.get("exitcode", 1))' || rc=$?
    [ "$rc" -eq 200 ] || exit "$rc"
    sleep 1
done
echo "timed out after ${TIMEOUT}s"; exit 1
