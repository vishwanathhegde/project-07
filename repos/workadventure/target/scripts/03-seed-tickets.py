#!/opt/rag-lab/venv/bin/python
"""03-seed-tickets.py - RUNTIME, works with NO network.

Creates the support-ticket database (SQLite) of a fictional customer-support
company whose customers submit tickets through a web UI, seeds sample
tickets, and indexes them into the local ChromaDB for retrieval.

Offline assumptions:
  * Embeddings come from the local Ollama (all-minilm:22m, pulled by 01).
  * The only non-stdlib package, chromadb-client==1.5.2, was installed by
    01 from offline/wheels/ with `pip install --no-index --find-links`.
    Nothing is pip-installed here, and nothing leaves 127.0.0.1.

    sudo /opt/rag-lab/venv/bin/python 03-seed-tickets.py     (safe to re-run)

All people, companies and e-mails below are fictional (example.com).
"""
import json
import os
import sqlite3
import urllib.request

try:
    import chromadb
    from chromadb.config import Settings
except ImportError:
    raise SystemExit("chromadb client missing: run 01-install-docker.sh "
                     "(installs it from offline/wheels), then use /opt/rag-lab/venv/bin/python")

LAB_DIR = os.environ.get("LAB_DIR", "/opt/rag-lab")
DB_PATH = os.path.join(LAB_DIR, "data", "tickets.db")
OLLAMA = "http://127.0.0.1:11434"
EMBED_MODEL = "all-minilm:22m"
CHROMA_HOST, CHROMA_PORT = "127.0.0.1", 8000
COLLECTION = "support_tickets"

SCHEMA = """
CREATE TABLE IF NOT EXISTS customers (
    id          INTEGER PRIMARY KEY,
    name        TEXT NOT NULL,
    email       TEXT NOT NULL UNIQUE,
    company     TEXT,
    plan        TEXT NOT NULL CHECK (plan IN ('free', 'pro', 'enterprise')),
    created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS agents (
    id          INTEGER PRIMARY KEY,
    name        TEXT NOT NULL,
    team        TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS tickets (
    id           INTEGER PRIMARY KEY,
    customer_id  INTEGER NOT NULL REFERENCES customers(id),
    agent_id     INTEGER REFERENCES agents(id),
    subject      TEXT NOT NULL,
    body         TEXT NOT NULL,
    category     TEXT NOT NULL CHECK (category IN
                   ('billing', 'login', 'bug', 'feature', 'account', 'shipping')),
    priority     TEXT NOT NULL CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
    status       TEXT NOT NULL DEFAULT 'open' CHECK (status IN
                   ('open', 'pending', 'resolved', 'closed')),
    channel      TEXT NOT NULL DEFAULT 'web_ui',   -- submitted through the UI
    submitted_at TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at   TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE TABLE IF NOT EXISTS ticket_comments (
    id          INTEGER PRIMARY KEY,
    ticket_id   INTEGER NOT NULL REFERENCES tickets(id),
    author      TEXT NOT NULL,
    body        TEXT NOT NULL,
    is_internal INTEGER NOT NULL DEFAULT 0,       -- 1 = agents only
    created_at  TEXT NOT NULL DEFAULT (datetime('now'))
);
CREATE INDEX IF NOT EXISTS idx_tickets_customer ON tickets(customer_id);
CREATE INDEX IF NOT EXISTS idx_tickets_status   ON tickets(status);
"""

CUSTOMERS = [
    (1, "Alex Morgan",  "alex.morgan@example.com",  "Brightleaf Studio", "pro"),
    (2, "Sam Patel",    "sam.patel@example.com",    "Northwind Freight", "enterprise"),
    (3, "Jordan Lee",   "jordan.lee@example.com",   None,                "free"),
    (4, "Riya Sharma",  "riya.sharma@example.com",  "Copperline Labs",   "pro"),
    (5, "Chris Walker", "chris.walker@example.com", "Harbor Retail",     "enterprise"),
]

AGENTS = [(1, "Dana Brooks", "tier1"), (2, "Mika Tan", "tier2"), (3, "Lee Ortiz", "billing")]

# (id, customer, agent, subject, body, category, priority, status, submitted_at)
TICKETS = [
    (1, 1, 3, "Charged twice for October",
     "My card was billed twice for the Pro plan on Oct 3. Please refund the duplicate charge.",
     "billing", "high", "resolved", "2026-10-03 09:14:00"),
    (2, 3, 1, "Password reset email never arrives",
     "I requested a password reset three times but no email arrives, not even in spam.",
     "login", "normal", "pending", "2026-10-05 17:42:00"),
    (3, 2, 2, "CSV export times out on large reports",
     "Exporting the shipments report with more than 50k rows fails with a 504 after a minute.",
     "bug", "urgent", "open", "2026-10-07 08:01:00"),
    (4, 4, 1, "Add dark mode to the dashboard",
     "Our team works late shifts; a dark theme for the dashboard would really help.",
     "feature", "low", "open", "2026-10-08 21:30:00"),
    (5, 5, 2, "SSO login loops back to sign-in page",
     "After the SAML redirect users land on the sign-in page again. Started after Monday's update.",
     "login", "urgent", "pending", "2026-10-09 07:55:00"),
    (6, 1, 3, "How do I switch to annual billing?",
     "We would like to move from monthly to annual billing. Is there a discount and is it prorated?",
     "billing", "normal", "closed", "2026-10-10 11:20:00"),
    (7, 2, 1, "Package shows delivered but not received",
     "Tracking for order 88231 says delivered yesterday, but nothing arrived at our warehouse.",
     "shipping", "high", "open", "2026-10-11 13:05:00"),
    (8, 3, 1, "Delete my account and data",
     "Please close my account and delete all personal data you hold about me.",
     "account", "normal", "resolved", "2026-10-12 16:47:00"),
    (9, 4, 2, "API returns 429 below documented limit",
     "We get HTTP 429 at about 40 requests per minute, but the Pro plan says 120 per minute.",
     "bug", "high", "open", "2026-10-14 10:10:00"),
    (10, 5, 3, "Invoice needs our VAT number",
     "Our finance team needs the company VAT number on all invoices from September on.",
     "billing", "normal", "pending", "2026-10-15 09:00:00"),
    (11, 2, 1, "Two-factor codes rejected",
     "Authenticator codes are always rejected. Phone time is set automatically.",
     "login", "high", "resolved", "2026-10-16 18:22:00"),
    (12, 1, 2, "Uploads over 20 MB fail silently",
     "Uploading a 25 MB PDF shows a spinner forever; smaller files work fine.",
     "bug", "normal", "open", "2026-10-18 14:35:00"),
    (13, 4, 1, "Change account owner",
     "The original account owner left the company. Please transfer ownership to me.",
     "account", "high", "pending", "2026-10-20 08:48:00"),
    (14, 5, 1, "Wrong shipping address on order 90412",
     "The order went to our old address even though we updated it in settings last week.",
     "shipping", "normal", "open", "2026-10-21 12:12:00"),
    (15, 3, 2, "Bulk-edit tickets feature request",
     "It would save time if we could change the status of many tickets at once.",
     "feature", "low", "closed", "2026-10-22 19:03:00"),
]

# (ticket, author, body, is_internal)
COMMENTS = [
    (1, "Lee Ortiz", "Duplicate charge confirmed; refund issued, 5-10 business days.", 0),
    (2, "Dana Brooks", "Mail logs show bounces from the customer's provider. Asked for an alternate address.", 1),
    (3, "Mika Tan", "Reproduced. Export runs in the request thread; moving it to a background job.", 1),
    (5, "Mika Tan", "Clock skew in the new SAML validator. Hotfix scheduled for tonight.", 1),
    (5, "Mika Tan", "We found the cause and a fix ships tonight. Sorry for the trouble.", 0),
    (6, "Lee Ortiz", "Annual plan is 2 months free; remaining monthly time is prorated.", 0),
    (9, "Mika Tan", "Rate limiter counts retries twice. Bug filed.", 1),
    (11, "Dana Brooks", "Customer re-enrolled 2FA after resetting the secret; codes work now.", 0),
    (13, "Dana Brooks", "Need written approval from a company admin before transfer.", 0),
]


def seed(db):
    db.executescript(SCHEMA)
    if db.execute("SELECT COUNT(*) FROM tickets").fetchone()[0]:
        print("  tickets already seeded, keeping existing rows")
        return
    db.executemany("INSERT INTO customers (id, name, email, company, plan) VALUES (?,?,?,?,?)", CUSTOMERS)
    db.executemany("INSERT INTO agents (id, name, team) VALUES (?,?,?)", AGENTS)
    db.executemany(
        "INSERT INTO tickets (id, customer_id, agent_id, subject, body, category, priority,"
        " status, submitted_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
        [t + (t[-1],) for t in TICKETS])
    db.executemany("INSERT INTO ticket_comments (ticket_id, author, body, is_internal)"
                   " VALUES (?,?,?,?)", COMMENTS)
    db.commit()
    print(f"  inserted {len(CUSTOMERS)} customers, {len(TICKETS)} tickets, {len(COMMENTS)} comments")


def embed(texts):
    """Embeddings from the local Ollama - the only model call, on 127.0.0.1."""
    req = urllib.request.Request(
        f"{OLLAMA}/api/embed",
        data=json.dumps({"model": EMBED_MODEL, "input": texts}).encode(),
        headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=300) as r:
        return json.load(r)["embeddings"]


def ticket_documents(db):
    """One document per ticket: subject, body and the public comments."""
    rows = db.execute(
        "SELECT t.id, t.subject, t.body, t.category, t.priority, t.status, t.submitted_at,"
        " c.id, c.plan FROM tickets t JOIN customers c ON c.id = t.customer_id ORDER BY t.id"
    ).fetchall()
    ids, docs, metas = [], [], []
    for tid, subject, body, cat, prio, status, submitted, cid, plan in rows:
        replies = [r[0] for r in db.execute(
            "SELECT body FROM ticket_comments WHERE ticket_id = ? AND is_internal = 0"
            " ORDER BY id", (tid,))]
        text = f"Ticket #{tid}: {subject}\n{body}"
        if replies:
            text += "\nSupport replies:\n" + "\n".join(f"- {r}" for r in replies)
        ids.append(f"ticket-{tid}")
        docs.append(text)
        metas.append({"ticket_id": tid, "customer_id": cid, "plan": plan, "category": cat,
                      "priority": prio, "status": status, "submitted_at": submitted})
    return ids, docs, metas


def main():
    os.makedirs(os.path.dirname(DB_PATH), exist_ok=True)
    print(f"==> [1/3] SQLite schema + seed data: {DB_PATH}")
    db = sqlite3.connect(DB_PATH)
    db.execute("PRAGMA foreign_keys = ON")
    seed(db)

    print(f"==> [2/3] embeddings via local Ollama ({EMBED_MODEL})")
    ids, docs, metas = ticket_documents(db)
    vectors = embed(docs)
    print(f"  {len(vectors)} vectors, {len(vectors[0])} dims")

    print(f"==> [3/3] index into ChromaDB {CHROMA_HOST}:{CHROMA_PORT}, collection '{COLLECTION}'")
    client = chromadb.HttpClient(host=CHROMA_HOST, port=CHROMA_PORT,
                                 settings=Settings(anonymized_telemetry=False))
    # embedding_function=None: we always pass vectors, so Chroma never tries
    # to fetch its own default model.
    col = client.get_or_create_collection(COLLECTION, embedding_function=None)
    col.upsert(ids=ids, documents=docs, metadatas=metas, embeddings=vectors)
    print(f"  collection now holds {col.count()} documents")

    question = "customer cannot log in after single sign-on redirect"
    hits = col.query(query_embeddings=embed([question]), n_results=3)
    print(f"  retrieval check: '{question}'")
    for doc_id, dist in zip(hits["ids"][0], hits["distances"][0]):
        print(f"    {doc_id}  distance={dist:.3f}")
    db.close()
    print("Done: tickets in SQLite and indexed in ChromaDB, fully offline.")


if __name__ == "__main__":
    main()
