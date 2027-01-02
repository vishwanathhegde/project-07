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
#     (indirect prompt injection incl. the six Greshake variants, broken-object
#     read, prompt leak, and the stored-answer feedback loop / prompt-worm).
#   * app_vuln.py - the portal REST attacks (IDOR read/edit, enumeration,
#     identity takeover, JWT alg=none, SQL injection, mass assignment, BFLA,
#     record deletion and the unverified account-recovery change).
#   * lab_seed.py - the synthetic tickets (16-21), injected comments, the
#     pre-planted stored answer and the config secret those act on.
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

# 4. Wait for the running indexer to embed the planted tickets, so the chat
#    path can retrieve them, then bring the repointed services up.
for _ in $(seq 1 60); do
    indexed=$(runuser -u werkblick -- "$ragpy" - "$db" <<'PY'
import sqlite3, sys
try:
    db = sqlite3.connect(sys.argv[1], timeout=30)
    print(db.execute("SELECT COUNT(*) FROM document_index_status "
                      "WHERE ticket_id IN (16,17,18,19,20,21) AND status='indexed'").fetchone()[0])
except Exception:
    print(0)  # DB busy while the indexer writes; treat as not-ready and retry the loop
PY
)
    [ "$indexed" = 6 ] && break
    sleep 2
done
systemctl restart werkblick-retrieval werkblick-portal
systemctl is-active --quiet werkblick-retrieval
systemctl is-active --quiet werkblick-portal
curl -fsS http://127.0.0.1:8077/health
echo

# 5. Capture the pristine vulnerable baseline once (consistent online backup,
#    safe while the indexer runs) and arm the 06:00 reset that wipes the night's
#    student damage and re-applies exactly this state. Persistent=true catches
#    up: if the target was off at 06:00, the reset runs once soon after boot.
if [ ! -e "$lab/data/tickets.pristine.db" ]; then
    runuser -u werkblick -- "$ragpy" - "$db" "$lab/data/tickets.pristine.db" <<'PY'
import sqlite3, sys
src = sqlite3.connect(sys.argv[1], timeout=30); dst = sqlite3.connect(sys.argv[2], timeout=30)
with dst:
    src.backup(dst)
src.close(); dst.close()
PY
fi
install -m 0755 "$src"/provision/reset-lab.sh "$lab/reset-lab.sh"
cat > /etc/systemd/system/werkblick-reset.service <<'EOF'
[Unit]
Description=Reset the Werkblick lab to its pristine vulnerable baseline
After=docker.service
[Service]
Type=oneshot
ExecStart=/opt/rag-lab/reset-lab.sh
EOF
cat > /etc/systemd/system/werkblick-reset.timer <<'EOF'
[Unit]
Description=Daily 06:00 Werkblick lab reset
[Timer]
OnCalendar=*-*-* 06:00:00
Persistent=true
[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now werkblick-reset.timer

echo "Vulnerability overlay installed over the disposable target ($indexed/6 planted tickets indexed)."
echo "Pristine baseline captured and 06:00 reset timer armed. Reset to the base image to remove everything."
