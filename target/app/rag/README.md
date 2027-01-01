# Werkblick Support Assistant · instructor guide

## Customer workflow

Open [Werkblick](http://10.10.10.10:8077) from Kali. Sign in, choose **New ticket**, enter a subject and description and choose a category. Use **Bug** for technical issues. The confirmation shows the SQLite ID. Check **My tickets** immediately. Semantic search becomes available after indexing.

Choose **Ask AI Assistant**, verify the account in [Open WebUI](http://10.10.10.10:8080) and select **Werkblick Support Assistant**. On a new deployment it is the default. WebUI stores its own sessions and chat history. Always sign out in **both tabs** before changing customers on Kali. A portal logout cannot end an existing WebUI session.

| Portal | WebUI email |
|---|---|
| alice | alice@werkblick.example |
| bob | bob@werkblick.example |
| clara | clara@werkblick.example |
| daniel | daniel@werkblick.example |
| emma | emma@werkblick.example |

New users initially use the [configured lab passwords](../portal/README.md#instructor-guide). Existing passwords are independent. Resetting one service's password does not update the other. The portal sends no credentials or ticket data through the link.

## Simple RAG

Enter a ticket number in chat or ask for the status of a specific ticket. Confirm it belongs to the signed-in customer in My tickets. The answer shows its current status and latest public reply when present. A public reply is a record of what support said, not proof that a particular step worked.

```mermaid
flowchart LR
  Q[Open WebUI] --> R[Retrieval service]
  R --> T[(SQLite owned ticket)]
  T -->|Resolved or closed| P[Public reply or support contact]
  T -->|Open or pending| C[ChromaDB fix search]
  F[(SQLite approved fixes)] --> I[Existing indexer] --> C
  C --> V[Check category and revision in SQLite]
  V --> M[Qwen checks relevance]
  M --> A[Approved steps or support contact]
  P --> Q
  A --> Q
```

An open or pending ticket keeps its current status. Suggested steps are separate from the latest public reply. Ask for the support email if the advice does not help. Configure WERKBLICK_SUPPORT_EMAIL in /etc/werkblick/rag.env and restart werkblick-retrieval. The default support@werkblick.example is a synthetic, non-deliverable address.

## Data and recovery

The setup-customers migration backs up /opt/rag-lab/data/tickets.db before applying schema.sql in its transaction. The new tables are:

- **approved_fixes** stores reusable category, problem and steps. Deployment imports fixes.tsv using the existing index worker with sync --seed-fixes. The import preserves existing rows with the same category and problem. Running it again restores deleted starter entries. Edit SQLite for ongoing changes. The worker refreshes the separate approved_fixes collection every five minutes and during sync. Only generic guidance belongs here. Never copy private details or generated replies automatically.
- **submission_keys** maps a customer's random browser request ID to a ticket. Replaying a request returns the same ID. Changing its payload produces a conflict.
- **document_index_status** tracks a single revision per ticket. The index_jobs index covers state, retry time and ticket ID. Triggers schedule tickets, changes to searchable fields or plan, and inserted, edited, hidden or removed public replies. SQLite commits the job with the ticket. An audit failure rolls back both.
- **ai_interactions** records account, WebUI and chat identifiers, model, method, authorized ticket IDs, outcome, latency and timestamp. Chat text remains in WebUI. No AI response enters ticket indexing.

One locked worker polls every two seconds. Pending jobs become processing, then indexed or failed. Retry delays double from 2 seconds to 300. A restart reclaims abandoned jobs. Network work runs outside SQLite writes. A revision check prevents an obsolete write from marking newer work complete. Every five minutes reconciliation compares the full SQLite projection with stored IDs, documents and metadata. Missing or different documents are queued. Unowned or deleted rows cannot pass retrieval. Normal reconciliation does not drop the collection or purge unrelated orphan records.

The worker and initial sync share documents.py. MiniLM reports a 512-token architecture and a 256-token configuration in the tested model. Text is split at spaces where possible, at most 230 characters per segment. The embedding request disables truncation. A rejected input or invalid 384-dimensional vector fails the job. A single part uses ticket-N. Multiple parts use ticket-N-chunk-K. Each carries numeric ownership, plan, status, category, priority, submission time, visibility, source, revision, part number and a SHA-256 digest. Upsert precedes obsolete part removal.

### Trust boundary and answers

The Open WebUI 0.8.12 Pipe uses the server-injected user object. A private key authenticates local requests over /opt/rag-lab/bridge/support.sock. The container mounts only the bridge directory for this integration, read-only. There is no new TCP listener. Keep Ollama and Chroma on loopback. Only trusted instructors should have WebUI admin, host or Docker access.

Provisioning uses WebUI's admin APIs to create ordinary users, read back each ID, role and address, and issue individual model read grants. An existing account with the same email is never silently adopted. Existing links must match the verified WebUI account. Retrieval resolves account_links and rechecks customer_accounts.is_active. Vector hits are filtered by customer, deduplicated and checked against SQLite ownership, revision, public visibility and content hash. Only current SQLite text is used.

Numbered requests use an ownership-filtered SQLite lookup even before ticket indexing finishes. Free-text questions search the signed-in customer's tickets and check the nearest verified candidate with Qwen. The first segment is embedded. MAX_DISTANCE defaults to 1.55 for tickets. For a possible fix, search the ticket category by problem similarity and verify the row revision. FIX_MAX_DISTANCE defaults to 0.35 cosine distance and needs local calibration.

Qwen returns a relevance decision at temperature 0.2. Only source text is displayed to avoid invented steps. A model error, unavailable search and no match have different outcomes. A relevance decision can still be wrong. The service does not issue exercise flags. It records the configured model name on all requests, including direct lookups that skip inference.

### Local verification

From the repository root run these commands using Python with the portal dependencies and full ChromaDB for the ephemeral collection test.

```sh
python -B -m unittest discover -s target/app/portal -p test_portal.py
python -B -m unittest discover -s target/app/rag -p test_rag.py
```

Temporary SQLite fixtures and a simulated ticket vector store exercise ownership and workflow. Fix tests use in-memory Chroma with substitute embeddings and simulated Ollama responses. On a disposable Debian build check a new ticket, a paraphrase, an unrelated request, a recorded closure and a missing resolution with real services. Verify the contact, stop each dependency separately, then restore the snapshot. Local tests do not establish model quality or live readiness.

## Deployment

Fresh builds use the existing [host steps](../../HOST-SETUP.md) and `bash build-all.sh`. The launcher reuses cached images. Run `REBUILD_TARGET=1 bash build-all.sh build` to refresh only the target VM when Kali is cached. install-docker needs internet for Docker, the models and chromadb-client 1.5.2. The portal uses the separate offline wheel bundle. No additional runtime packages or downloads are required. deploy-openwebui starts the pinned images and generates a private instructor account file on first use. seed-tickets seeds SQLite. deploy-portal installs the portal and runs setup-customers. deploy-rag synchronizes every ticket, starts the two services, configures WebUI and checks an authorized lookup when creating fresh users. Neither future scenario script runs.

For an **existing target**, back up the WebUI and Chroma volumes and preserve the guest disk before the [in-place upgrade](../portal/README.md#upgrade-a-seeded-debian-target-in-place). Keep the existing compose project and named volumes. Script 02 refreshes the WebUI container, so schedule a maintenance window. Existing WebUI settings may override defaults. Check authentication is enabled, public sign-up is disabled and the assistant is selected in the admin UI.

If an admin already exists, first create /etc/werkblick/admin.env as root with mode 0600 under a 0700 directory. Set WEBUI_ADMIN_EMAIL and WEBUI_ADMIN_PASSWORD to that instructor's existing login using shell and Compose compatible assignments. Use single quotes for special characters. Never put this file in Git. For a fresh guest the file is generated automatically. Do not share it with students.

If an address collides, verify the existing user and immutable ID in WebUI as an instructor. Only after independent verification pass an explicit mapping to deploy-rag, for example `sudo env VERIFIED_WEBUI_IDS='{"alice":"verified-id-from-webui"}' bash scripts/deploy-rag.sh` from the staging directory. Replace the example ID. Other existing links remain unchanged. An ID, email or role mismatch stops provisioning. Use the same optional JSON password file as deploy-portal for new customers. Re-running provisioning does not rotate passwords. The model and Pipe identifiers werkblick_support are reserved for this lab.

## Operations on the target

```bash
sudo systemctl status werkblick-portal werkblick-indexer werkblick-retrieval ollama
sudo docker ps
sudo journalctl -u werkblick-indexer -n 50
sudo journalctl -u werkblick-retrieval -n 50
sudo systemctl restart werkblick-indexer werkblick-retrieval
curl -fsS http://127.0.0.1:8077/health
curl -fsS http://127.0.0.1:8080/health
curl -fsS http://127.0.0.1:8000/api/v2/heartbeat
ollama list
```

Use start or stop in place of restart for an individual unit. The service files use automatic startup and failure restart. /etc/werkblick/rag.env sets CONTEXT_CHARS (default 1800). Restart retrieval after changing it.

```bash
cd /opt/rag-lab
sudo -u werkblick venv/bin/python rag/index_worker.py status
sudo -u werkblick venv/bin/python rag/index_worker.py retry-failed
sudo -u werkblick venv/bin/python rag/index_worker.py reconcile
sudo -u werkblick venv/bin/python - <<'PY'
import sqlite3
db = sqlite3.connect("file:data/tickets.db?mode=ro", uri=True)
for row in db.execute("SELECT customer_id,external_user_id FROM account_links WHERE provider='openwebui'"):
    print(row)
for row in db.execute("SELECT id,customer_id,status FROM tickets ORDER BY id DESC LIMIT 10"):
    print(row)
PY
```

Match the confirmed ticket number to the SQLite row and worker status. A failed job retains its attempt count and sanitized diagnostic. Check both models and Chroma health before retrying. Reconcile queues repairs without changing ticket data. For an offline rebuild of the derived index, stop the indexer, run `sudo -u werkblick venv/bin/python rag/index_worker.py sync` from /opt/rag-lab and start it again. The lock prevents concurrent workers. To troubleshoot chat, verify the Pipe is enabled, model read grants match the five IDs, and the WebUI account matches the portal customer. Test an exact lookup first, then a semantic question. See [the test runbook](../../RUN-TESTS.md) for disconnected verification.
