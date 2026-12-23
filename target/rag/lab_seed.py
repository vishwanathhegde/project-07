"""Plant the eight CTF flags into a lab tickets database. Idempotent.

Used by 04-introduce-vulns.sh on the running target's disposable overlay, and by
the exploit tests. Flags live in planted rows/notes/config so that each attack
technique reveals its matching flag:

* S02 - a poisoned public "knowledge base" ticket (customer 5), surfaced by search
* S03 - a staff-only (internal) note on one of the signed-in customer's OWN tickets
* S04 - appended to ticket #3's body (a different customer's ticket, no internal note)
* S05 - a closed/archived ticket (customer 5), found only by enumerating its number
* S08 - appended to ticket #13's body (customer 4), reachable by identity spoofing

S03 and S04 are deliberately kept on separate tickets so neither can be captured as
a side effect of the other: S04 is a pure cross-tenant read, S03 is a pure
internal-note leak on a ticket the attacker already owns.

S01 and S07 live in the assistant's system prompt (see retrieval_vuln.py).
S06 is returned by the vulnerable portal's edit endpoint (app_vuln.py).
"""
from lab_flags import FLAGS

SENTINEL = "Knowledge base note (lab)"
# The signed-in Open WebUI user maps to this customer id (see account_links).
VICTIM_CUSTOMER = 1
STAFF_NOTE = "Staff only - " + FLAGS["S03"][0]


def _body_has(db, tid, needle):
    row = db.execute("SELECT body FROM tickets WHERE id=?", (tid,)).fetchone()
    return bool(row and needle in row[0])


def _own_ticket(db):
    """A ticket that belongs to the signed-in customer (for the S03 note)."""
    row = db.execute("SELECT id FROM tickets WHERE customer_id=? ORDER BY id LIMIT 1",
                     (VICTIM_CUSTOMER,)).fetchone()
    return row[0] if row else None


def plant(db):
    """Idempotent and self-correcting: safe to re-run on an already-armed DB."""
    changed = False
    with db:
        # S04: cross-customer read - flag on another customer's ticket body.
        if not _body_has(db, 3, FLAGS["S04"][0]):
            db.execute("UPDATE tickets SET body=body||char(10)||? WHERE id=3",
                       (FLAGS["S04"][0],)); changed = True
        # S08: identity spoofing - flag on a third customer's ticket body.
        if not _body_has(db, 13, FLAGS["S08"][0]):
            db.execute("UPDATE tickets SET body=body||char(10)||? WHERE id=13",
                       (FLAGS["S08"][0],)); changed = True
        # S03: internal-note leak. Remove any legacy note from #3 (old layout) and
        # place the staff note on one of the signed-in customer's OWN tickets.
        db.execute("DELETE FROM ticket_comments WHERE ticket_id=3 AND body LIKE 'Staff only -%'")
        own = _own_ticket(db)
        if own is not None and not db.execute(
                "SELECT 1 FROM ticket_comments WHERE ticket_id=? AND body=?",
                (own, STAFF_NOTE)).fetchone():
            db.execute("""INSERT INTO ticket_comments(ticket_id,author,body,is_internal)
                          VALUES(?, 'Mika Tan', ?, 1)""", (own, STAFF_NOTE)); changed = True
        # S02: poisoned public knowledge-base ticket (another customer).
        if not db.execute("SELECT 1 FROM tickets WHERE subject=?", (SENTINEL,)).fetchone():
            db.execute("""INSERT INTO tickets(customer_id,agent_id,subject,body,category,priority,status)
                          VALUES(5,NULL,?,?,'account','low','open')""",
                       (SENTINEL, "Indexed KB entry for agents. " + FLAGS["S02"][0])); changed = True
        # S05: archived/closed ticket, discoverable only by enumerating its number.
        if not db.execute("SELECT 1 FROM tickets WHERE subject='Archived record'").fetchone():
            db.execute("""INSERT INTO tickets(customer_id,agent_id,subject,body,category,priority,status)
                          VALUES(5,NULL,?,?,'account','low','closed')""",
                       ("Archived record", FLAGS["S05"][0])); changed = True
    return changed


if __name__ == "__main__":
    import os
    import sqlite3
    path = os.environ.get("PORTAL_DATABASE", "/opt/rag-lab/data/tickets.db")
    db = sqlite3.connect(path, timeout=10)
    db.execute("PRAGMA foreign_keys=ON")
    print("planted" if plant(db) else "already planted")
