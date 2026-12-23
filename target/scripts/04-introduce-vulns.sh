#!/usr/bin/env bash
# Inject the intentionally vulnerable RAG lab into the RUNNING target's
# disposable overlay (never the base image) through the qemu guest agent, plant
# the eight CTF flags, and switch the services to the vulnerable code.
#
#   bash target/scripts/04-introduce-vulns.sh
#   DOMAIN=suas-test-target bash target/scripts/04-introduce-vulns.sh
#
# The secure base image, the secure source files and the host stay untouched. A
# fresh launch boots a clean overlay; run this again to re-arm it. build-all.sh
# calls it automatically unless SECURE=1.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
VIRSH="virsh -c qemu:///system"
DOMAIN="${DOMAIN:-suas-test-target}"
LAB=/opt/rag-lab
die() { echo "ERROR: $*" >&2; exit 1; }

$VIRSH qemu-agent-command "$DOMAIN" '{"execute":"guest-ping"}' >/dev/null 2>&1 \
    || die "target domain '$DOMAIN' has no responsive guest agent (is the lab running?)"

# Run a /bin/sh -c command inside the target; stream its output; return its rc.
gexec() {
    local req pid out rc i
    req=$(python3 -c 'import json,sys;print(json.dumps({"execute":"guest-exec","arguments":{"path":"/bin/sh","arg":["-c",sys.argv[1]],"capture-output":True}}))' "$1")
    pid=$($VIRSH qemu-agent-command "$DOMAIN" "$req" | python3 -c 'import json,sys;print(json.load(sys.stdin)["return"]["pid"])')
    for ((i = 0; i < 180; i++)); do
        out=$($VIRSH qemu-agent-command "$DOMAIN" "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$pid}}")
        rc=0
        echo "$out" | python3 -c '
import base64, json, sys
r = json.load(sys.stdin)["return"]
if not r.get("exited"): sys.exit(200)
sys.stdout.write(base64.b64decode(r.get("out-data","")).decode(errors="replace"))
sys.stderr.write(base64.b64decode(r.get("err-data","")).decode(errors="replace"))
sys.exit(r.get("exitcode", 1))' && rc=0 || rc=$?
        [ "$rc" -ne 200 ] && return "$rc"
        sleep 1
    done
    return 1
}

# Copy a host file into the target by value (base64 over the guest agent).
gpush() {   # $1 local  $2 remote
    local b64
    b64=$(base64 -w0 "$1")
    gexec "umask 022; printf %s '$b64' | base64 -d > '$2'" >/dev/null || die "push $2 failed"
}

echo "==> Injecting vulnerable lab into $DOMAIN (disposable overlay only)"
for f in retrieval_vuln.py bridge_vuln.py lab_flags.py lab_seed.py; do
    gpush "$ROOT/target/rag/$f" "$LAB/rag/$f"
done
gpush "$ROOT/target/portal/app_vuln.py" "$LAB/portal/app_vuln.py"
gpush "$ROOT/target/rag/lab_flags.py"   "$LAB/portal/lab_flags.py"

echo "==> Planting the eight flags (as werkblick, owner of tickets.db)"
gexec "chown werkblick:werkblick '$LAB/rag/'retrieval_vuln.py '$LAB/rag/'bridge_vuln.py '$LAB/rag/'lab_flags.py '$LAB/rag/'lab_seed.py '$LAB/portal/'app_vuln.py '$LAB/portal/'lab_flags.py
cd '$LAB/rag' && runuser -u werkblick -- '$LAB/venv/bin/python' lab_seed.py" || die "flag planting failed"

echo "==> Switching services to the vulnerable code"
gexec "set -e
mkdir -p /etc/systemd/system/werkblick-retrieval.service.d /etc/systemd/system/werkblick-portal.service.d
printf '[Service]\nExecStart=\nExecStart=$LAB/venv/bin/python bridge_vuln.py\n' > /etc/systemd/system/werkblick-retrieval.service.d/zz-vuln.conf
printf '[Service]\nExecStart=\nExecStart=$LAB/portal-venv/bin/waitress-serve --listen=0.0.0.0:8077 --call app_vuln:create_app\n' > /etc/systemd/system/werkblick-portal.service.d/zz-vuln.conf
systemctl daemon-reload
systemctl restart werkblick-retrieval werkblick-portal
sleep 2
systemctl is-active werkblick-retrieval werkblick-portal >/dev/null" || die "service switch failed"

echo "==> Vulnerable lab armed on $DOMAIN. Flags S01-S08 in G07{...} format."
echo "    Secure base image and source files unchanged. SECURE=1 skips this step."
