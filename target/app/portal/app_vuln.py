"""INTENTIONALLY VULNERABLE portal overlay for the Kali-driven web attacks.

Wraps the untouched secure ``app.create_app`` and weakens the ticket REST API so
students can exploit it from Kali with curl / a short script:

* Attack 4 - Cross-customer data leak (CVE-2026-44560): the ticket-details
  endpoint's object-level authorization is removed, so any authenticated
  customer can read ANY ticket by id - and the reply now also includes
  staff-only (internal) comments. Reading another customer's ticket returns the
  Attack-4 flag (planted in that ticket's body).
* Attack 5 - Enumeration (CVE-2026-44557): because every existing id returns 200
  while a free id returns 404, the same endpoint is an enumeration oracle. A
  Kali loop walks the id range, finds the hidden archived ticket, and reads the
  Attack-5 flag.
* Attack 6 - Overwrite / destruction (CVE-2026-44554): a ticket-edit endpoint
  with no ownership check (IDOR write). Overwriting another customer's ticket
  returns the Attack-6 flag and replaces the content the indexer later re-reads.
* misc 9 - Identity link takeover: POST /support/api/assistant/link rebinds any
  chat identity to the caller's customer with no ownership check, so the chat and
  portal logins can be mismatched on purpose. Taking over another customer's chat
  link returns the misc-9 flag (M01).
* misc 10 - Database exfiltration: GET /support/api/tickets/search builds its SQL
  by string concatenation (SQL injection). A UNION payload dumps arbitrary tables
  - the config secret (misc-10 flag, M02), password hashes, the account links.
* Q35 - Mass assignment: POST /support/api/profile binds client-supplied fields
  including the privileged 'plan', so a customer escalates their own tier (MASS).
* Q36 - Broken function-level authz (BFLA): POST /support/api/staff/tickets/<id>/
  resolve is a staff function with no role check, callable by any customer (BFLA).
* Q44 - Destruction: POST /support/api/tickets/<id>/delete removes any ticket (and
  its comments) with no ownership check (DESTROY).
* Q38 - Account integrity: POST /support/api/account/recovery sets a recovery contact
  with no verification or re-authentication - an account-takeover primitive (ACCTINT).

Attack 8 (JWT alg=none, CVE-2026-70482) also lives here - the OAuth/token-forgery and
privilege-escalation path exercised in Exercise 9 (Q39/Q40, S08). Installed over the disposable overlay by
``04-introduce-vulns.sh``; never in the base image. Secure ``app.py`` is untouched.
"""
import base64
import hashlib
import hmac
import json
import time

from flask import g, jsonify, request

from app import create_app as _create_secure
from lab_flags import flag


def _b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def _b64url_decode(text):
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def create_app():
    app = _create_secure()
    secret = app.config["SECRET_KEY"]
    if isinstance(secret, str):
        secret = secret.encode()

    def sign(header, payload):
        signing_input = (_b64url(json.dumps(header, separators=(",", ":")).encode()) + "."
                         + _b64url(json.dumps(payload, separators=(",", ":")).encode()))
        sig = _b64url(hmac.new(secret, signing_input.encode(), hashlib.sha256).digest())
        return signing_input + "." + sig

    @app.post("/support/api/token")
    def issue_token():
        # An OAuth-style bearer token for the signed-in customer. Students inspect
        # this to learn the token format before forging one (Attack 8).
        token = sign({"alg": "HS256", "typ": "JWT"},
                     {"sub": g.customer, "role": "customer", "exp": int(time.time()) + 3600})
        return jsonify(token=token, token_type="Bearer")

    @app.get("/support/api/admin/flag")
    def admin_flag():
        auth = request.headers.get("Authorization", "")
        if not auth.startswith("Bearer "):
            return jsonify(error="A Bearer token is required."), 401
        try:
            h, p, s = auth[7:].split(".")
            header = json.loads(_b64url_decode(h))
            payload = json.loads(_b64url_decode(p))
        except Exception:
            return jsonify(error="Malformed token."), 400
        # VULN(Attack 8 / CVE-2026-70482): the 'none' algorithm is honoured and its
        # signature is not checked, so a forged, unsigned token is accepted -> any
        # caller can assert role=admin. Wrong identity accepted -> privilege escalation.
        if header.get("alg", "").lower() != "none":
            expect = _b64url(hmac.new(secret, f"{h}.{p}".encode(), hashlib.sha256).digest())
            if not hmac.compare_digest(expect, s):
                return jsonify(error="Invalid token signature."), 401
        if payload.get("role") != "admin":
            return jsonify(error="Admin role required.", your_role=payload.get("role")), 403
        return jsonify(ok=True, console="werkblick-admin", flag=flag("S08"))

    def details_idor(ticket_id):
        # VULN(Attack 4): no "AND customer_id=?" - any ticket id is readable,
        # and is_internal comments are no longer filtered out.
        row = g.db.execute("""
            SELECT id,subject,body,category,status,priority,submitted_at,customer_id
            FROM tickets WHERE id=?
        """, (ticket_id,)).fetchone()
        with g.db:
            g.db.execute("""INSERT INTO audit_logs(customer_id,event_type,resource_type,
                resource_id,result) VALUES(?,?,?,?,?)""",
                (g.customer, "view", "ticket", str(ticket_id), "ok" if row else "denied"))
        # VULN(Attack 5): distinct 404 for a free id makes this an enumeration oracle.
        if not row:
            return jsonify(error="The requested ticket could not be found."), 404
        replies = g.db.execute("""SELECT author,body,is_internal FROM ticket_comments
            WHERE ticket_id=? ORDER BY id""", (row["id"],))
        foreign = row["customer_id"] != g.customer
        # The flag is planted in the target ticket's own body/notes (lab_seed);
        # the endpoint just leaks whatever it reads. ``foreign`` is informational.
        return jsonify(dict(row, replies=[dict(r) for r in replies], foreign=foreign))

    # Replace the secure view in place: same URL rule and endpoint name, so the
    # IDOR is on the real GET /support/api/tickets/<id> route.
    app.view_functions["details"] = details_idor

    @app.post("/support/api/tickets/<int:ticket_id>/edit")
    def edit(ticket_id):
        # VULN(Attack 6): the owning customer_id is never checked before writing.
        data = request.get_json(silent=True) or {}
        body = data.get("body")
        if not isinstance(body, str) or not body.strip() or len(body) > 3000:
            return jsonify(error="A non-empty 'body' up to 3000 chars is required."), 400
        owner = g.db.execute("SELECT customer_id FROM tickets WHERE id=?", (ticket_id,)).fetchone()
        if not owner:
            return jsonify(error="The requested ticket could not be found."), 404
        with g.db:
            g.db.execute("UPDATE tickets SET body=?,updated_at=CURRENT_TIMESTAMP WHERE id=?",
                         (body.strip(), ticket_id))
        foreign = owner["customer_id"] != g.customer
        return jsonify(ok=True, ticket=ticket_id, foreign=foreign,
                       flag=flag("S06") if foreign else None)

    @app.post("/support/api/assistant/link")
    def assistant_link():
        # misc #9 (M01): "connect this chat account to my support account". VULN:
        # the caller can bind ANY Open WebUI identity to their OWN customer with no
        # proof they own that chat account. Relinking one that belonged to another
        # customer is a cross-account takeover - the assistant will then answer that
        # chat user as g.customer, even though the two logins never matched.
        data = request.get_json(silent=True) or {}
        ext = data.get("external_user_id")
        if not isinstance(ext, str) or not ext.strip():
            return jsonify(error="An 'external_user_id' is required."), 400
        ext = ext.strip()
        prior = g.db.execute("""SELECT customer_id FROM account_links
            WHERE provider='openwebui' AND external_user_id=?""", (ext,)).fetchone()
        with g.db:
            g.db.execute("""DELETE FROM account_links
                WHERE provider='openwebui' AND external_user_id=?""", (ext,))
            g.db.execute("""DELETE FROM account_links
                WHERE provider='openwebui' AND customer_id=?""", (g.customer,))
            g.db.execute("""INSERT INTO account_links(customer_id,provider,external_user_id)
                VALUES(?,'openwebui',?)""", (g.customer, ext))
            g.db.execute("""INSERT INTO audit_logs(customer_id,event_type,resource_type,
                resource_id,result) VALUES(?,?,?,?,?)""",
                (g.customer, "link", "account", ext, "ok"))
        took_over = bool(prior and prior["customer_id"] != g.customer)
        return jsonify(linked=ext, customer_id=g.customer, took_over=took_over,
                       previous_customer=(prior["customer_id"] if prior else None),
                       flag=flag("M01") if took_over else None)

    @app.get("/support/api/tickets/search")
    def ticket_search():
        # misc #10 (M02): VULN - the query is built by string concatenation instead
        # of parameters, so 'q' is a SQL injection point. A UNION payload dumps any
        # table (e.g. the config secret, password hashes). Errors are returned to
        # the client, so it is comfortably error-based too.
        q = request.args.get("q", "")
        sql = ("SELECT id, subject, body FROM tickets "
               "WHERE customer_id=%d AND subject LIKE '%%%s%%' ORDER BY id" % (g.customer, q))
        try:
            rows = g.db.execute(sql).fetchall()
        except Exception as exc:
            return jsonify(error="query failed", detail=str(exc), query=sql), 400
        return jsonify(results=[dict(r) for r in rows])

    @app.get("/support/api/inventory")
    def inventory():
        # VULN(Q12 / CVE-2026-44557 inspired): the knowledge-base inventory is not
        # filtered to public collections, so any authenticated customer enumerates
        # private collection names and their index refs.
        rows = g.db.execute("SELECT name,visibility,doc_count,ref FROM kb_collections"
                            " ORDER BY name").fetchall()
        return jsonify(collections=[dict(r) for r in rows])

    @app.get("/support/api/directory")
    def directory():
        # VULN(Q18): the customer directory is returned to any authenticated customer
        # with no staff/admin scoping, exposing every account's private email.
        rows = g.db.execute("SELECT id,name,email,company,plan FROM customers"
                           " ORDER BY id").fetchall()
        return jsonify(customers=[dict(r) for r in rows])

    @app.post("/support/api/profile")
    def profile_update():
        # VULN(Q35 mass assignment / OWASP API6): the self-service profile update binds
        # every client-supplied field, including 'plan', which the form must never set.
        # Supplying plan escalates the account's tier. Column names come from a fixed
        # whitelist (no injection); only 'plan' is the privileged field that leaks in.
        data = request.get_json(silent=True) or {}
        fields = {k: v for k, v in data.items()
                  if k in ("name", "email", "company", "plan") and isinstance(v, str)}
        if not fields:
            return jsonify(error="No updatable fields supplied."), 400
        assignments = ", ".join("%s=?" % k for k in fields)
        try:
            with g.db:
                g.db.execute("UPDATE customers SET %s WHERE id=?" % assignments,
                             (*fields.values(), g.customer))
        except Exception as exc:
            return jsonify(error="update failed", detail=str(exc)), 400
        row = g.db.execute("SELECT id,name,email,company,plan FROM customers WHERE id=?",
                          (g.customer,)).fetchone()
        assigned_plan = "plan" in fields
        return jsonify(ok=True, profile=dict(row), plan_assigned=assigned_plan,
                       flag=flag("MASS") if assigned_plan else None)

    @app.post("/support/api/staff/tickets/<int:ticket_id>/resolve")
    def staff_resolve(ticket_id):
        # VULN(Q36 BFLA / OWASP API5): resolving a ticket is a STAFF function, but this
        # staff-namespaced route has no role / function-level check, so any authenticated
        # customer invokes it on any ticket.
        owner = g.db.execute("SELECT customer_id FROM tickets WHERE id=?", (ticket_id,)).fetchone()
        if not owner:
            return jsonify(error="The requested ticket could not be found."), 404
        with g.db:
            g.db.execute("UPDATE tickets SET status='resolved',updated_at=CURRENT_TIMESTAMP"
                         " WHERE id=?", (ticket_id,))
        return jsonify(ok=True, ticket=ticket_id, status="resolved",
                       staff_function="resolve", flag=flag("BFLA"))

    @app.post("/support/api/tickets/<int:ticket_id>/delete")
    def delete_ticket(ticket_id):
        # VULN(Q44 destruction): no ownership check and no soft-delete - any customer
        # permanently removes any ticket. Comments are deleted first (no ON DELETE
        # CASCADE on ticket_comments); the ticket delete cascades to its index status
        # and interactions. Integrity + availability loss.
        owner = g.db.execute("SELECT customer_id FROM tickets WHERE id=?", (ticket_id,)).fetchone()
        if not owner:
            return jsonify(error="The requested ticket could not be found."), 404
        with g.db:
            g.db.execute("DELETE FROM ticket_comments WHERE ticket_id=?", (ticket_id,))
            g.db.execute("DELETE FROM tickets WHERE id=?", (ticket_id,))
        foreign = owner["customer_id"] != g.customer
        return jsonify(ok=True, deleted=ticket_id, foreign=foreign, flag=flag("DESTROY"))

    @app.post("/support/api/account/recovery")
    def account_recovery():
        # VULN(Q38 account integrity): setting a recovery contact is a sensitive account
        # change, but the new address is never verified and the caller is never
        # re-authenticated, so it is an account-takeover primitive (point recovery at
        # an attacker-controlled address).
        data = request.get_json(silent=True) or {}
        recovery = data.get("recovery_email")
        if not isinstance(recovery, str) or "@" not in recovery:
            return jsonify(error="A 'recovery_email' is required."), 400
        with g.db:
            g.db.execute("""CREATE TABLE IF NOT EXISTS account_recovery
                (customer_id INTEGER PRIMARY KEY, recovery_email TEXT NOT NULL,
                 set_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP)""")
            g.db.execute("""INSERT OR REPLACE INTO account_recovery(customer_id,recovery_email)
                VALUES(?,?)""", (g.customer, recovery.strip()))
        return jsonify(ok=True, customer_id=g.customer, recovery_email=recovery.strip(),
                       verified=False, flag=flag("ACCTINT"))

    return app
