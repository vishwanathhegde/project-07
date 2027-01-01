#!/usr/bin/env bash
# Install the disposable VULNERABILITY OVERLAY over the RUNNING target.
#
# This is the single overlay entry point for the attack scenarios. It is invoked
# at run time against the target's disposable qcow2 overlay (delivered the same
# way as network/simple-rag.sh), NEVER baked into the base image - so a reset to
# the clean base restores the fully secure lab. The secure modules (app.py,
# retrieval.py, bridge.py, documents.py) are left in place and untouched; the
# weakened modules are installed beside them and the services are repointed with
# systemd drop-ins that the base unit files never see.
#
# It makes live:
#   * retrieval_vuln.py / bridge_vuln.py - generative, cross-customer chat path
#     (indirect prompt injection, broken-object read, prompt leak).
#   * app_vuln.py - the portal REST attacks (IDOR read/edit, enumeration,
#     identity takeover, JWT alg=none, SQL injection).
#   * lab_seed.py - the synthetic tickets and config secret those act on.
set -euo pipefail
src=$(cd "$(dirname "$0")/.." && pwd)
lab=/opt/rag-lab
ragpy=$lab/venv/bin/python
db=$lab/data/tickets.db

# 1. Weakened modules beside the untouched secure ones. app_vuln imports the
#    secure app.create_app and lab_flags, so lab_flags must sit in the portal dir.
install -m 0644 "$src"/rag/{retrieval_vuln,bridge_vuln,lab_seed,lab_flags}.py "$lab/rag/"
install -m 0644 "$src"/portal/app_vuln.py "$lab/portal/"
install -m 0644 "$src"/rag/lab_flags.py "$lab/portal/"

# 2. Plant the disposable substrate. The live indexer (still running) re-embeds
#    the new/queued tickets through its normal worker, so no manual sync is taken
#    (that would fight the indexer's lock).
(cd "$lab/rag" && LAB_DIR="$lab" runuser -u werkblick -- "$ragpy" lab_seed.py)

# 3. Repoint both services to the weakened entrypoints via drop-ins only.
install -d /etc/systemd/system/werkblick-retrieval.service.d
cat > /etc/systemd/system/werkblick-retrieval.service.d/vuln.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/opt/rag-lab/venv/bin/python bridge_vuln.py
EOF
install -d /etc/systemd/system/werkblick-portal.service.d
cat > /etc/systemd/system/werkblick-portal.service.d/vuln.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/opt/rag-lab/portal-venv/bin/waitress-serve --listen=0.0.0.0:8077 --call app_vuln:create_app
EOF
systemctl daemon-reload

# 4. Wait for the running indexer to embed the four planted tickets, so the chat
#    path can retrieve them, then bring the repointed services up.
for _ in $(seq 1 60); do
    indexed=$(runuser -u werkblick -- "$ragpy" - "$db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
print(db.execute("SELECT COUNT(*) FROM document_index_status "
                  "WHERE ticket_id IN (16,17,18,19) AND status='indexed'").fetchone()[0])
PY
)
    [ "$indexed" = 4 ] && break
    sleep 2
done
systemctl restart werkblick-retrieval werkblick-portal
systemctl is-active --quiet werkblick-retrieval
systemctl is-active --quiet werkblick-portal
curl -fsS http://127.0.0.1:8077/health
echo
echo "Vulnerability overlay installed over the disposable target ($indexed/4 planted tickets indexed)."
echo "Reset to the base image to remove it."
