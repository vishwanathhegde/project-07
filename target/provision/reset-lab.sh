#!/usr/bin/env bash
# 06:00 lab reset: wipe the night's student damage and re-arm the vulnerable
# baseline. Installed on the target by introduce-vulns.sh and fired by
# werkblick-reset.timer. It restores the pristine vulnerable SQLite database
# captured at the first overlay install, rebuilds the ChromaDB collection from
# it (so vectors for student-added tickets cannot linger), and restarts the
# services, which the overlay drop-ins already point at the weakened
# entrypoints. The lab comes back FULLY VULNERABLE, not secure. Runs entirely
# offline and touches only the disposable lab state.
set -euo pipefail
lab=/opt/rag-lab
ragpy=$lab/venv/bin/python
db=$lab/data/tickets.db
pristine=$lab/data/tickets.pristine.db

[ -e "$pristine" ] || { echo "No pristine snapshot at $pristine; refusing to reset." >&2; exit 1; }

# 1. Quiesce every writer so the database swap and index rebuild are clean. The
#    indexer must stop too: the sync below needs its single-writer lock.
systemctl stop werkblick-portal werkblick-retrieval werkblick-indexer

# 2. Restore the pristine vulnerable database. This drops the night's edits,
#    deletions, poisoned stored answers, recovery changes and added tickets.
install -o werkblick -g werkblick -m 0644 "$pristine" "$db"
rm -f "$db-wal" "$db-shm"

# 3. Drop the derived vector store so vectors for student-added tickets (whose
#    source rows are gone after the restore) cannot survive; sync rebuilds it.
(cd "$lab/rag" && runuser -u werkblick -- "$ragpy" - <<'PY'
import chromadb
from chromadb.config import Settings
from documents import COLLECTION
client = chromadb.HttpClient(host="127.0.0.1", port=8000,
                             settings=Settings(anonymized_telemetry=False))
try:
    client.delete_collection(COLLECTION)
    print("Dropped collection", COLLECTION)
except Exception as exc:
    print("Collection not present:", exc)
PY
)

# 4. Rebuild the index from the restored database while the indexer service is
#    stopped (the same single-writer sync the build uses), then bring it back.
(cd "$lab/rag" && runuser -u werkblick -- "$ragpy" index_worker.py sync --seed-fixes)
systemctl start werkblick-indexer

# 5. Restart the overlay-repointed services and confirm the vulnerable portal.
systemctl start werkblick-retrieval werkblick-portal
systemctl is-active --quiet werkblick-retrieval
systemctl is-active --quiet werkblick-portal
curl -fsS http://127.0.0.1:8077/health
echo
echo "Lab reset complete: pristine vulnerable baseline restored and re-indexed."
